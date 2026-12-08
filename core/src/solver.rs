//! Board state, move rules, greedy solver and cycle check.

use crate::{Arrow, Kind, Level};

/// Result of tapping an arrow.
#[derive(Clone, Debug, PartialEq)]
pub enum TapResult {
    /// The arrow left the board. Contains every arrow removed (the tapped one
    /// first, then any arrows cleared by a chain).
    Escaped(Vec<usize>),
    /// The arrow hit `blocker` after travelling `distance` free cells.
    Blocked { blocker: usize, distance: i32 },
    /// The arrow was already gone.
    Gone,
    /// The arrow is locked until its key arrow leaves.
    Locked,
}

/// Mutable play state over an immutable level.
#[derive(Clone, Debug)]
pub struct Board<'a> {
    pub level: &'a Level,
    occ: Vec<i32>,
    pub removed: Vec<bool>,
    pub remaining: usize,
    /// Where each arrow is now (tail first). Starts as the level's cells; the
    /// Slide booster moves an arrow part of the way along its path.
    pub cells: Vec<Vec<[i32; 2]>>,
    /// Head direction of each arrow now (a tail-first slide can turn it).
    pub dirs: Vec<crate::Dir>,
}

impl<'a> Board<'a> {
    pub fn new(level: &'a Level) -> Self {
        let mut occ = vec![-1; (level.width * level.height) as usize];
        for (i, a) in level.arrows.iter().enumerate() {
            for c in &a.cells {
                occ[(c[1] * level.width + c[0]) as usize] = i as i32;
            }
        }
        Board {
            level,
            occ,
            removed: vec![false; level.arrows.len()],
            remaining: level.arrows.len(),
            cells: level.arrows.iter().map(|a| a.cells.clone()).collect(),
            dirs: level.arrows.iter().map(|a| a.dir).collect(),
        }
    }

    pub fn occupant(&self, x: i32, y: i32) -> Option<usize> {
        if !self.level.in_bounds(x, y) {
            return None;
        }
        let v = self.occ[(y * self.level.width + x) as usize];
        (v >= 0).then_some(v as usize)
    }

    /// First arrow on `i`'s head ray, with the number of free cells before it.
    pub fn blocker(&self, i: usize) -> Option<(usize, i32)> {
        let head = *self.cells[i].last().expect("arrow has at least one cell");
        self.ray_blocker(head, self.dirs[i])
    }

    /// Direction the tail end travels (two-way arrows), from where it is now.
    pub fn tail_dir(&self, i: usize) -> Option<crate::Dir> {
        let c = &self.cells[i];
        if c.len() < 2 {
            return None;
        }
        let d = (c[0][0] - c[1][0], c[0][1] - c[1][1]);
        crate::Dir::ALL.into_iter().find(|x| x.delta() == d)
    }

    /// First arrow on the tail ray of a two-way arrow.
    pub fn tail_blocker(&self, i: usize) -> Option<(usize, i32)> {
        match self.tail_dir(i) {
            Some(d) => self.ray_blocker(self.cells[i][0], d),
            None => Some((i, 0)),
        }
    }

    pub fn is_locked(&self, i: usize) -> bool {
        matches!(self.level.arrows[i].key, Some(k) if !self.removed[k])
    }

    fn ray_blocker(&self, from: [i32; 2], d: crate::Dir) -> Option<(usize, i32)> {
        let (dx, dy) = d.delta();
        let [mut x, mut y] = from;
        let mut dist = 0;
        loop {
            x += dx;
            y += dy;
            if !self.level.in_bounds(x, y) {
                return None;
            }
            if let Some(o) = self.occupant(x, y) {
                return Some((o, dist));
            }
            dist += 1;
        }
    }

    pub fn is_free(&self, i: usize) -> bool {
        if self.removed[i] || self.is_locked(i) {
            return false;
        }
        self.blocker(i).is_none() || (self.level.arrows[i].two_way && self.tail_blocker(i).is_none())
    }

    pub fn free_arrows(&self) -> Vec<usize> {
        (0..self.level.arrows.len()).filter(|&i| self.is_free(i)).collect()
    }

    /// Take an arrow off the board without the move rules (undo, replays).
    pub fn remove(&mut self, i: usize) {
        if self.removed[i] {
            return;
        }
        self.removed[i] = true;
        self.remaining -= 1;
        for c in &self.cells[i] {
            self.occ[(c[1] * self.level.width + c[0]) as usize] = -1;
        }
    }

    /// Arrows touching any cell of arrow `i` (4-neighbourhood).
    pub fn neighbours(&self, i: usize) -> Vec<usize> {
        let mut out = Vec::new();
        for c in &self.cells[i] {
            for (dx, dy) in [(0, -1), (1, 0), (0, 1), (-1, 0)] {
                if let Some(o) = self.occupant(c[0] + dx, c[1] + dy) {
                    if o != i && !out.contains(&o) {
                        out.push(o);
                    }
                }
            }
        }
        out
    }

    pub fn tap(&mut self, i: usize) -> TapResult {
        if self.removed[i] {
            return TapResult::Gone;
        }
        if self.is_locked(i) {
            return TapResult::Locked;
        }
        if !self.is_free(i) {
            let (blocker, distance) = self.blocker(i).unwrap();
            return TapResult::Blocked { blocker, distance };
        }
        let mut gone = vec![i];
        if self.level.arrows[i].kind == Kind::Chain {
            gone.extend(self.neighbours(i));
        }
        for &g in &gone {
            self.remove(g);
        }
        TapResult::Escaped(gone)
    }

    /// Slide booster: how many free cells arrow `i` would travel from its head
    /// (or, for a two-way arrow, its tail) before touching the arrow in its
    /// way. 0 when it can't slide: gone, locked, free to leave (it would just
    /// leave), blocked by its own body, or already touching its blocker.
    pub fn slide_distance(&self, i: usize, tail: bool) -> i32 {
        if self.removed[i] || self.is_locked(i) || self.is_free(i) {
            return 0;
        }
        if tail && !self.level.arrows[i].two_way {
            return 0;
        }
        let b = if tail { self.tail_blocker(i) } else { self.blocker(i) };
        match b {
            Some((o, d)) if o != i => d,
            _ => 0,
        }
    }

    /// The cells arrow `i` would hold after sliding `dist` cells: the head (or
    /// tail) moves straight on and the body follows its own path, like a snake.
    pub fn slid_cells(&self, i: usize, tail: bool, dist: i32) -> Vec<[i32; 2]> {
        let mut path = self.cells[i].clone();
        let d = if tail { self.tail_dir(i) } else { Some(self.dirs[i]) };
        let Some(d) = d else { return path };
        if tail {
            path.reverse();
        }
        let n = path.len();
        let (dx, dy) = d.delta();
        let mut c = *path.last().unwrap();
        for _ in 0..dist {
            c = [c[0] + dx, c[1] + dy];
            path.push(c);
        }
        let mut out = path.split_off(path.len() - n);
        if tail {
            out.reverse();
        }
        out
    }

    /// Moves arrow `i` forward until it touches its blocker, without crossing
    /// anything or leaving the board. Returns the cells travelled (0 = no move).
    pub fn slide(&mut self, i: usize, tail: bool) -> i32 {
        let dist = self.slide_distance(i, tail);
        if dist <= 0 {
            return 0;
        }
        let new_cells = self.slid_cells(i, tail, dist);
        let w = self.level.width;
        for c in &self.cells[i] {
            self.occ[(c[1] * w + c[0]) as usize] = -1;
        }
        for c in &new_cells {
            self.occ[(c[1] * w + c[0]) as usize] = i as i32;
        }
        if tail && new_cells.len() >= 2 {
            let (a, b) = (new_cells[new_cells.len() - 1], new_cells[new_cells.len() - 2]);
            if let Some(d) = crate::Dir::ALL.into_iter().find(|x| x.delta() == (a[0] - b[0], a[1] - b[1])) {
                self.dirs[i] = d;
            }
        }
        self.cells[i] = new_cells;
        dist
    }

    /// True if every arrow still on the board can be cleared from here.
    pub fn solvable(&self) -> bool {
        let mut b = self.clone();
        while b.remaining > 0 {
            let free = b.free_arrows();
            if free.is_empty() {
                return false;
            }
            for f in free {
                b.remove(f);
            }
        }
        true
    }

    /// Every (arrow, tail) the Slide booster may offer: it moves at least one
    /// cell and the board stays solvable afterwards.
    pub fn slide_options(&self) -> Vec<(usize, bool)> {
        let mut out = Vec::new();
        for i in 0..self.level.arrows.len() {
            for tail in [false, true] {
                if self.slide_distance(i, tail) > 0 {
                    let mut b = self.clone();
                    b.slide(i, tail);
                    if b.solvable() {
                        out.push((i, tail));
                    }
                }
            }
        }
        out
    }

    /// The free arrow whose removal unblocks the most other arrows.
    pub fn best_hint(&self) -> Option<usize> {
        let free = self.free_arrows();
        free.iter()
            .copied()
            .max_by_key(|&f| {
                let mut b = self.clone();
                let before = b.free_arrows().len();
                b.remove(f);
                b.free_arrows().len() as i64 - before as i64
            })
    }
}

/// Greedy solve: repeatedly remove any free arrow. Chain effects are ignored
/// (they only help). Returns the removal order, or None if stuck.
pub fn solve(level: &Level) -> Option<Vec<usize>> {
    let mut b = Board::new(level);
    let mut order = Vec::with_capacity(level.arrows.len());
    while b.remaining > 0 {
        let free = b.free_arrows();
        if free.is_empty() {
            return None;
        }
        for f in free {
            b.remove(f);
            order.push(f);
        }
    }
    Some(order)
}

/// Wave index (0-based) of each arrow when all free arrows leave together.
/// None if the level is stuck.
pub fn waves(level: &Level) -> Option<Vec<usize>> {
    let mut b = Board::new(level);
    let mut wave = vec![usize::MAX; level.arrows.len()];
    let mut w = 0;
    while b.remaining > 0 {
        let free = b.free_arrows();
        if free.is_empty() {
            return None;
        }
        for f in free {
            b.remove(f);
            wave[f] = w;
        }
        w += 1;
    }
    Some(wave)
}

/// Fast solvability check for an arrangement that isn't a full Level yet.
pub fn arrangement_solvable(width: i32, height: i32, arrows: &[Arrow]) -> bool {
    let tmp = Level {
        id: 0,
        name: String::new(),
        shape: String::new(),
        seed: 0,
        width,
        height,
        mask: Vec::new(),
        arrows: arrows.to_vec(),
        difficulty: 0.0,
        stats: Default::default(), tags: Vec::new(),
    };
    solve(&tmp).is_some()
}

#[cfg(test)]
mod slide_tests {
    use super::*;
    use crate::{Dir, Kind};

    fn arrow(cells: &[[i32; 2]], dir: Dir) -> Arrow {
        Arrow { cells: cells.to_vec(), dir, kind: Kind::Normal, two_way: false, key: None }
    }

    fn level(w: i32, h: i32, arrows: Vec<Arrow>) -> Level {
        Level {
            id: 0, name: String::new(), shape: "rect".into(), seed: 0, width: w, height: h,
            mask: Vec::new(), arrows, difficulty: 0.0, stats: Default::default(), tags: Vec::new(),
        }
    }

    #[test]
    fn slide_stops_at_the_blocker_and_body_follows() {
        let l = level(6, 3, vec![arrow(&[[0, 1], [0, 0], [1, 0]], Dir::Right), arrow(&[[4, 0]], Dir::Up)]);
        let mut b = Board::new(&l);
        assert!(!b.is_free(0));
        assert_eq!(b.slide_distance(0, false), 2);
        assert_eq!(b.slide_distance(1, false), 0, "a free arrow can't slide");
        assert_eq!(b.slide(0, false), 2);
        assert_eq!(b.cells[0], vec![[1, 0], [2, 0], [3, 0]]);
        assert_eq!(b.occupant(0, 1), None);
        assert_eq!(b.occupant(3, 0), Some(0));
        assert_eq!(b.blocker(0), Some((1, 0)), "now touching its blocker");
        assert_eq!(b.slide(0, false), 0, "a second slide has nowhere to go");
        assert_eq!(b.remaining, 2, "nothing left the board");
        b.remove(1);
        assert!(b.is_free(0));
        assert!(b.solvable());
    }

    #[test]
    fn self_blocked_and_free_arrows_are_not_offered() {
        // Head (3,0) points down into its own body: blocked by itself.
        let l = level(6, 4, vec![arrow(&[[2, 1], [3, 1], [3, 0]], Dir::Down)]);
        let b = Board::new(&l);
        assert_eq!(b.slide_distance(0, false), 0, "blocked by its own body");
        let mut two = l.clone();
        two.arrows[0].two_way = true;
        let b2 = Board::new(&two);
        assert!(b2.is_free(0), "its tail end can leave");
        assert_eq!(b2.slide_distance(0, true), 0, "a free arrow can't slide");
    }

    #[test]
    fn tail_first_slide_turns_the_head_end() {
        // L-shaped two-way snake, both ends blocked; the tail slides up and the
        // old head end follows, now pointing the way the body moved.
        let mut s = arrow(&[[1, 2], [1, 3], [2, 3]], Dir::Right);
        s.two_way = true;
        let l = level(5, 5, vec![s, arrow(&[[4, 3]], Dir::Down), arrow(&[[1, 0]], Dir::Left)]);
        let mut b = Board::new(&l);
        assert_eq!(b.slide_distance(0, true), 1);
        assert_eq!(b.slide(0, true), 1);
        assert_eq!(b.cells[0], vec![[1, 1], [1, 2], [1, 3]]);
        assert_eq!(b.dirs[0], Dir::Down);
        assert!(b.solvable());
    }

    #[test]
    fn tail_first_slide_moves_backwards_along_the_body() {
        // Two-way snake whose both ends are blocked.
        let mut s = arrow(&[[1, 1], [2, 1], [3, 1]], Dir::Right);
        s.two_way = true;
        let l = level(7, 3, vec![s, arrow(&[[5, 1]], Dir::Up), arrow(&[[0, 1]], Dir::Down)]);
        let mut b = Board::new(&l);
        assert_eq!(b.slide_distance(0, false), 1);
        assert_eq!(b.slide_distance(0, true), 0, "tail already touches arrow 2");
        assert_eq!(b.slide(0, false), 1);
        assert_eq!(b.cells[0], vec![[2, 1], [3, 1], [4, 1]]);
        assert_eq!(b.dirs[0], Dir::Right);
        assert_eq!(b.slide_distance(0, true), 1);
        assert_eq!(b.slide(0, true), 1);
        assert_eq!(b.cells[0], vec![[1, 1], [2, 1], [3, 1]]);
    }

    #[test]
    fn slide_options_skip_moves_that_would_trap_the_board() {
        // X slides right to (2,2) and would block W, which Z waits on, while X
        // waits on Z: a deadlock. Sliding Z one cell down is safe.
        let l = level(5, 5, vec![
            arrow(&[[0, 2]], Dir::Right),          // 0: X
            arrow(&[[3, 2]], Dir::Down),           // 1: Z
            arrow(&[[3, 4], [2, 4]], Dir::Up),     // 2: W
        ]);
        let b = Board::new(&l);
        assert!(b.solvable());
        assert_eq!(b.slide_distance(0, false), 2);
        let mut t = b.clone();
        t.slide(0, false);
        assert!(!t.solvable(), "the test board really deadlocks");
        let opts = b.slide_options();
        assert!(!opts.contains(&(0, false)), "unsafe slide is not offered");
        assert!(opts.contains(&(1, false)), "safe slide is offered");
        assert!(opts.iter().all(|&(i, _)| !b.is_free(i)), "free arrows are never offered");
    }

    #[test]
    fn slides_keep_generated_levels_solvable() {
        for n in [5u32, 20, 45, 80] {
            let l = crate::pack::make_level(n);
            let mut b = Board::new(&l);
            // Alternate: slide an offered arrow, then clear a free one.
            let mut guard = 0;
            while b.remaining > 0 && guard < 2000 {
                guard += 1;
                if let Some(&(i, tail)) = b.slide_options().first() {
                    assert!(b.slide(i, tail) > 0);
                    assert!(b.solvable(), "level {n} unsolvable after a slide");
                }
                let free = b.free_arrows();
                assert!(!free.is_empty(), "level {n} stuck");
                b.remove(free[0]);
            }
            assert_eq!(b.remaining, 0);
        }
    }
}
