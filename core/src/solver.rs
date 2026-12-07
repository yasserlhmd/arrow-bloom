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
        let a = &self.level.arrows[i];
        self.ray_blocker(a.head(), a.dir)
    }

    /// First arrow on the tail ray of a two-way arrow.
    pub fn tail_blocker(&self, i: usize) -> Option<(usize, i32)> {
        let a = &self.level.arrows[i];
        match a.tail_dir() {
            Some(d) => self.ray_blocker(a.cells[0], d),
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
        for c in &self.level.arrows[i].cells {
            self.occ[(c[1] * self.level.width + c[0]) as usize] = -1;
        }
    }

    /// Arrows touching any cell of arrow `i` (4-neighbourhood).
    pub fn neighbours(&self, i: usize) -> Vec<usize> {
        let mut out = Vec::new();
        for c in &self.level.arrows[i].cells {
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
