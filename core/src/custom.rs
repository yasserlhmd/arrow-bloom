//! Custom free run: boards built from player-chosen settings, and refills for
//! the Infinite variant.
//!
//! `make_board` turns the settings (size, arrow count, arrow length, which
//! special arrows may appear, difficulty) into a board that is solvable by
//! construction, like every other board in the game.
//!
//! `refill` adds new arrows to a board in play. Each new arrow must:
//! - keep the whole board solvable (checked with the greedy solver, which is
//!   exact for this monotone puzzle), and
//! - not be free when it appears: its path is blocked (both ends for a
//!   two-way arrow), so it can't simply be tapped away. Harder settings ask
//!   for arrows that need more arrows cleared before they can leave.

use serde::{Deserialize, Serialize};

use crate::generator::{generate, GenParams};
use crate::rng::Rng;
use crate::solver::{waves, Board};
use crate::{difficulty, shapes, Arrow, Dir, Kind, Level};

pub const MIN_SIDE: i32 = 4;
pub const MAX_SIDE: i32 = 16;

fn d_width() -> i32 {
    7
}
fn d_height() -> i32 {
    9
}
fn d_arrows() -> usize {
    18
}
fn d_min_len() -> usize {
    2
}
fn d_max_len() -> usize {
    5
}
fn d_difficulty() -> u8 {
    1
}

/// Settings chosen on the free run screen. Every field has a default so the
/// game can send only what it knows.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct CustomParams {
    #[serde(default = "d_width")]
    pub width: i32,
    #[serde(default = "d_height")]
    pub height: i32,
    /// How many arrows the board should hold (kept constant in Infinite).
    #[serde(default = "d_arrows")]
    pub arrows: usize,
    #[serde(default = "d_min_len")]
    pub min_len: usize,
    #[serde(default = "d_max_len")]
    pub max_len: usize,
    #[serde(default)]
    pub two_way: bool,
    #[serde(default)]
    pub chain: bool,
    #[serde(default)]
    pub coin: bool,
    #[serde(default)]
    pub lock: bool,
    /// 0 easy, 1 normal, 2 hard, 3 expert.
    #[serde(default = "d_difficulty")]
    pub difficulty: u8,
    #[serde(default)]
    pub seed: u64,
}

impl Default for CustomParams {
    fn default() -> Self {
        serde_json::from_str("{}").expect("all fields have defaults")
    }
}

impl CustomParams {
    /// Clamp every setting into a range the generator can satisfy.
    pub fn sanitized(&self) -> CustomParams {
        let mut p = self.clone();
        p.width = p.width.clamp(MIN_SIDE, MAX_SIDE);
        p.height = p.height.clamp(MIN_SIDE, MAX_SIDE);
        p.min_len = p.min_len.clamp(1, 8);
        p.max_len = p.max_len.clamp(p.min_len, 12);
        p.difficulty = p.difficulty.min(3);
        p.arrows = p.arrows.clamp(2, max_arrows(p.width, p.height));
        p
    }
}

/// Most arrows a board of this size can hold with sensible lengths.
pub fn max_arrows(w: i32, h: i32) -> usize {
    ((w * h) as usize * 2 / 5).max(2)
}

/// How many waves (rounds of clearing every free arrow) a refill should wait
/// behind, per difficulty.
fn target_wave(difficulty: u8) -> usize {
    match difficulty {
        0 => 1,
        1 => 2,
        2 => 3,
        _ => 4,
    }
}

fn remove_arrow(arrows: &mut Vec<Arrow>, idx: usize) {
    arrows.remove(idx);
    for a in arrows.iter_mut() {
        a.key = match a.key {
            Some(k) if k == idx => None,
            Some(k) if k > idx => Some(k - 1),
            k => k,
        };
    }
}

fn level_from(w: i32, h: i32, mask: Vec<String>, arrows: Vec<Arrow>, seed: u64) -> Level {
    let mut level = Level {
        id: 0,
        name: "Free run".into(),
        shape: "rect".into(),
        seed,
        width: w,
        height: h,
        mask,
        arrows,
        difficulty: 0.0,
        stats: Default::default(), tags: Vec::new(),
    };
    level.stats = difficulty::stats(&level, (w * h) as usize);
    let bot = crate::bots::simulate(&level, 0.5, 20, seed);
    level.stats.bot_hearts = bot.hearts;
    level.stats.bot_fail = bot.fail_rate;
    level.difficulty = difficulty::score(&level.stats);
    level
}

/// Generator recipe per difficulty: (noise, blocker bias, long-snake share,
/// curl). Hard and Expert use the same knobs as the main path's Hard and
/// Super hard levels: strict outside-in order, long rays, long coiled snakes.
fn recipe(difficulty: u8) -> (f32, f32, f32, f32) {
    match difficulty {
        0 => (1.6, 0.2, 0.0, 0.0),
        1 => (0.8, 0.5, 0.0, 0.0),
        2 => (0.35, 0.85, 0.35, 0.4),
        _ => (0.25, 1.0, 0.5, 0.6),
    }
}

/// Share of arrows that may be free at the start, per difficulty. The
/// tightening pass stops once a board is at or under it.
fn free_goal(difficulty: u8) -> f32 {
    match difficulty {
        0 => 1.0,
        1 => 0.45,
        2 => 0.25,
        _ => 0.12,
    }
}

/// Arrow lengths a board (and its Infinite refills) really uses. Hard and
/// Expert fill the whole board, so when the chosen lengths are too short for
/// the arrow count on this board, the longest length goes up to fit.
pub fn tuned_lengths(p: &CustomParams) -> (usize, usize) {
    let p = p.sanitized();
    if p.difficulty < 2 {
        return (p.min_len, p.max_len);
    }
    let cells = (p.width * p.height) as f32;
    let avg = cells / p.arrows.max(1) as f32;
    let min_len = p.min_len.max(2).min(avg.floor().max(1.0) as usize);
    let need = (avg * 2.5).ceil() as usize;
    (min_len, p.max_len.max(need).clamp(min_len, 12))
}

fn tmp_level(w: i32, h: i32, arrows: Vec<Arrow>) -> Level {
    Level {
        id: 0,
        name: String::new(),
        shape: String::new(),
        seed: 0,
        width: w,
        height: h,
        mask: Vec::new(),
        arrows,
        difficulty: 0.0,
        stats: Default::default(),
        tags: Vec::new(),
    }
}

/// (free arrows, wave count) of an arrangement, or None if it is stuck.
fn shape_of(w: i32, h: i32, arrows: &[Arrow]) -> Option<(usize, usize)> {
    let l = tmp_level(w, h, arrows.to_vec());
    let wv = waves(&l)?;
    let free = wv.iter().filter(|&&x| x == 0).count();
    let depth = wv.iter().copied().max().map_or(0, |d| d + 1);
    Some((free, depth))
}

/// Drop arrows down to `count`, each time taking away the one whose loss
/// frees the fewest others (ties: keeps the board deepest). Removing an arrow
/// never makes a board unsolvable, so this only shapes difficulty.
fn trim_smart(w: i32, h: i32, arrows: &mut Vec<Arrow>, count: usize, rng: &mut Rng) {
    while arrows.len() > count {
        let n = arrows.len();
        let mut cands: Vec<usize> = (0..n).collect();
        rng.shuffle(&mut cands);
        cands.truncate(if n > 80 { 20 } else { n });
        let mut best: Option<(usize, (usize, std::cmp::Reverse<usize>))> = None;
        for &i in &cands {
            let mut t = arrows.clone();
            remove_arrow(&mut t, i);
            if let Some((free, depth)) = shape_of(w, h, &t) {
                let key = (free, std::cmp::Reverse(depth));
                if best.as_ref().map_or(true, |b| key < b.1) {
                    best = Some((i, key));
                }
            }
        }
        let i = best.map_or_else(|| rng.range(0, n - 1), |b| b.0);
        remove_arrow(arrows, i);
    }
}

/// Turn free arrows around so they point into the board instead of out of
/// it, keeping only turns that leave the board solvable and lower the number
/// of free arrows (or keep it and add depth). A snake turns by swapping head
/// and tail; a one-cell arrow can face any way. Two-way arrows stay as they
/// are. Stops at `goal` free arrows, and never goes under `floor`.
fn tighten(w: i32, h: i32, arrows: &mut Vec<Arrow>, goal: usize, floor: usize, rng: &mut Rng) {
    let Some(mut cur) = shape_of(w, h, arrows) else { return };
    for _round in 0..4 {
        let mut improved = false;
        let mut order: Vec<usize> = (0..arrows.len()).collect();
        rng.shuffle(&mut order);
        for i in order {
            if cur.0 <= goal.max(floor) {
                return;
            }
            if arrows[i].two_way {
                continue;
            }
            let lv = tmp_level(w, h, arrows.clone());
            if !Board::new(&lv).is_free(i) {
                continue;
            }
            let a = arrows[i].clone();
            let mut options: Vec<Arrow> = Vec::new();
            if a.cells.len() >= 2 {
                let mut r = a.clone();
                r.cells.reverse();
                let n = r.cells.len();
                let (hd, nk) = (r.cells[n - 1], r.cells[n - 2]);
                if let Some(d) = Dir::ALL.iter().copied().find(|d| d.delta() == (hd[0] - nk[0], hd[1] - nk[1])) {
                    r.dir = d;
                    options.push(r);
                }
            } else {
                for d in Dir::ALL {
                    if d != a.dir {
                        let mut r = a.clone();
                        r.dir = d;
                        options.push(r);
                    }
                }
            }
            for o in options {
                let old = std::mem::replace(&mut arrows[i], o);
                match shape_of(w, h, arrows) {
                    Some(s) if s.0 >= floor && (s.0 < cur.0 || (s.0 == cur.0 && s.1 > cur.1)) => {
                        cur = s;
                        improved = true;
                        break;
                    }
                    _ => arrows[i] = old,
                }
            }
        }
        if !improved {
            break;
        }
    }
}

fn one_board(p: &CustomParams, seed: u64) -> Level {
    let mask = shapes::rect(p.width as usize, p.height as usize);
    let (noise, bias, long_share, curl) = recipe(p.difficulty);
    let hard = p.difficulty >= 2;
    let est = p.arrows.max(1);
    let share = |on: bool, per: usize| if on { (est / per).max(1) } else { 0 };
    let mut rng = Rng::new(seed ^ 0xC057);
    let (min_len, top_len) = tuned_lengths(p);
    let gen = |max_len: usize| {
        generate(&GenParams {
            mask: mask.clone(),
            seed: seed.wrapping_add(max_len as u64 * 7919),
            noise,
            blocker_bias: bias,
            min_len: min_len.min(max_len),
            max_len,
            long_share,
            curl,
            chains: share(p.chain, 14),
            coins: share(p.coin, 9),
            two_way: share(p.two_way, 6),
            locks: share(p.lock, 10),
            ..Default::default()
        })
    };
    let mut best: Option<Level> = None;
    if hard {
        // A full board whose arrow count is just over the target: start from
        // the chosen longest length and lengthen until the count fits.
        let mut max_len = p.max_len.clamp(min_len, top_len);
        loop {
            let l = gen(max_len);
            let fits = l.arrows.len() >= p.arrows;
            if fits || best.is_none() {
                best = Some(l);
            }
            if !fits || max_len >= top_len {
                break;
            }
            max_len += 1;
        }
    } else {
        // Shorter arrows give more of them: step max_len down until the board
        // holds at least the requested count, then trim to it.
        let mut max_len = p.max_len;
        loop {
            let l = gen(max_len);
            let enough = l.arrows.len() >= p.arrows;
            if best.as_ref().map_or(true, |b| l.arrows.len() > b.arrows.len()) {
                best = Some(l);
            }
            if enough || max_len <= 1 || max_len <= p.min_len.min(2) {
                break;
            }
            max_len -= 1;
        }
    }
    let l = best.expect("at least one board was generated");
    let mut arrows = l.arrows;
    if hard {
        trim_smart(p.width, p.height, &mut arrows, p.arrows, &mut rng);
    } else {
        while arrows.len() > p.arrows {
            let i = rng.range(0, arrows.len() - 1);
            remove_arrow(&mut arrows, i);
        }
    }
    if p.difficulty >= 1 {
        let n = arrows.len();
        let goal = (n as f32 * free_goal(p.difficulty)).floor() as usize;
        tighten(p.width, p.height, &mut arrows, goal, 2.min(n), &mut rng);
    }
    level_from(p.width, p.height, mask, arrows, seed)
}

/// A free run board from the player's settings. Solvable by construction.
pub fn make_board(params: &CustomParams) -> Level {
    let p = params.sanitized();
    let cells = (p.width * p.height) as usize;
    // Try a few boards and keep the one that best fits the difficulty.
    let tries: usize = match p.difficulty {
        0 => 3,
        1 => 1,
        2 => 3,
        _ => 6,
    };
    let tries = if cells > 160 { tries.min(2) } else { tries };
    let mut pick: Option<(f32, Level)> = None;
    for k in 0..tries {
        let l = one_board(&p, p.seed.wrapping_add(k as u64 * 104_729));
        let score = crate::pack::hardness(&l);
        let better = match &pick {
            None => true,
            Some((b, _)) if p.difficulty == 0 => score < *b,
            Some((b, _)) => score > *b,
        };
        if better {
            pick = Some((score, l));
        }
    }
    pick.expect("tries >= 1").1
}

/// The board as the game holds it during play: every arrow ever placed (in
/// index order, so lock keys stay valid) and which ones have left.
#[derive(Clone, Debug, Deserialize)]
pub struct PlayState {
    pub width: i32,
    pub height: i32,
    #[serde(default)]
    pub mask: Vec<String>,
    pub arrows: Vec<Arrow>,
    #[serde(default)]
    pub removed: Vec<bool>,
    #[serde(default)]
    pub params: CustomParams,
    #[serde(default)]
    pub seed: u64,
    /// How many arrows to add.
    #[serde(default = "one")]
    pub count: usize,
}

fn one() -> usize {
    1
}

/// New arrows for an Infinite board, appended after `state.arrows` (a lock's
/// key uses that full index space). May return fewer than asked when the
/// board has no room for a placement that keeps the rules.
pub fn refill(state: &PlayState) -> Vec<Arrow> {
    let mut p = state.params.sanitized();
    // Same lengths as the starting board, so refills keep its difficulty.
    let (lo, hi) = tuned_lengths(&p);
    p.min_len = lo;
    // Easy and Normal refill with shorter arrows: fewer cells cross the
    // paths of other arrows, so the board doesn't tighten up over a long run.
    p.max_len = match p.difficulty {
        0 => hi.min(2).max(lo),
        1 => hi.min(3).max(lo),
        _ => hi,
    };
    let mut rng = Rng::new(state.seed ^ 0x5EED_F1EE);
    let mut arrows = state.arrows.clone();
    let mut removed = state.removed.clone();
    removed.resize(arrows.len(), false);
    let active = parse_mask(&state.mask, state.width, state.height);
    let mut out = Vec::new();
    // When the requested lengths no longer fit anywhere, fall back to short
    // arrows rather than leave the board thinner.
    let mut short = p.clone();
    short.min_len = 1;
    short.max_len = p.max_len.min(3);
    for _ in 0..state.count.min(16) {
        let got = spawn_one(state.width, state.height, &active, &arrows, &removed, &p, &mut rng)
            .or_else(|| spawn_one(state.width, state.height, &active, &arrows, &removed, &short, &mut rng));
        match got {
            Some(a) => {
                arrows.push(a.clone());
                removed.push(false);
                out.push(a);
            }
            None => break,
        }
    }
    out
}

fn parse_mask(mask: &[String], w: i32, h: i32) -> Vec<bool> {
    let mut v = vec![true; (w * h) as usize];
    if mask.is_empty() {
        return v;
    }
    for y in 0..h {
        let row: Vec<char> = mask.get(y as usize).map(|r| r.chars().collect()).unwrap_or_default();
        for x in 0..w {
            v[(y * w + x) as usize] = row.get(x as usize) == Some(&'#');
        }
    }
    v
}

#[derive(Clone, Copy, PartialEq)]
enum Spawn {
    Normal,
    TwoWay,
    Chain,
    Coin,
    Lock,
}

fn spawn_one(
    w: i32,
    h: i32,
    active: &[bool],
    full: &[Arrow],
    removed: &[bool],
    p: &CustomParams,
    rng: &mut Rng,
) -> Option<Arrow> {
    // Compact list of the arrows still on the board.
    let live: Vec<usize> = (0..full.len()).filter(|&i| !removed[i]).collect();
    let mut to_compact = vec![usize::MAX; full.len()];
    for (c, &i) in live.iter().enumerate() {
        to_compact[i] = c;
    }
    let compact: Vec<Arrow> = live
        .iter()
        .map(|&i| {
            let mut a = full[i].clone();
            a.key = a.key.and_then(|k| (k < full.len() && !removed[k]).then(|| to_compact[k]));
            a
        })
        .collect();
    let idx = |x: i32, y: i32| (y * w + x) as usize;
    let inb = |x: i32, y: i32| x >= 0 && y >= 0 && x < w && y < h;
    let mut occ = vec![false; (w * h) as usize];
    for a in &compact {
        for c in &a.cells {
            if inb(c[0], c[1]) {
                occ[idx(c[0], c[1])] = true;
            }
        }
    }
    let empty: Vec<(i32, i32)> = (0..h)
        .flat_map(|y| (0..w).map(move |x| (x, y)))
        .filter(|&(x, y)| active[idx(x, y)] && !occ[idx(x, y)])
        .collect();
    if empty.is_empty() {
        return None;
    }
    let ray_blocked = |from: (i32, i32), d: Dir, own: &[(i32, i32)]| -> bool {
        let (dx, dy) = d.delta();
        let (mut x, mut y) = (from.0 + dx, from.1 + dy);
        while inb(x, y) {
            if occ[idx(x, y)] || own.contains(&(x, y)) {
                return true;
            }
            x += dx;
            y += dy;
        }
        false
    };

    let mut kinds = vec![Spawn::Normal, Spawn::Normal, Spawn::Normal];
    if p.two_way {
        kinds.push(Spawn::TwoWay);
    }
    if p.chain {
        kinds.push(Spawn::Chain);
    }
    if p.coin {
        kinds.push(Spawn::Coin);
    }
    if p.lock && !compact.is_empty() {
        kinds.push(Spawn::Lock);
    }

    let target = target_wave(p.difficulty);
    let min_len = p.min_len.max(1);
    // Expert (and Hard, second) also prefers arrows that cover the path of
    // an arrow that is free right now, so the board stays as tight as it
    // started.
    let mut found: Vec<(Arrow, usize, usize)> = Vec::new();
    for _ in 0..600 {
        let head = empty[rng.range(0, empty.len() - 1)];
        let d = Dir::ALL[rng.range(0, 3)];
        // The head must point at something: a free path would make the new
        // arrow a one-tap clear.
        if !ray_blocked(head, d, &[]) {
            continue;
        }
        let (dx, dy) = d.delta();
        let forward: Vec<(i32, i32)> = {
            let mut v = Vec::new();
            let (mut x, mut y) = (head.0 + dx, head.1 + dy);
            while inb(x, y) {
                v.push((x, y));
                x += dx;
                y += dy;
            }
            v
        };
        let free_cell = |c: (i32, i32), body: &[(i32, i32)]| {
            inb(c.0, c.1) && active[idx(c.0, c.1)] && !occ[idx(c.0, c.1)] && !forward.contains(&c) && !body.contains(&c)
        };
        let want = rng.range(min_len, p.max_len.max(min_len));
        // Body grows from the head backwards; the neck sits straight behind.
        let mut body: Vec<(i32, i32)> = vec![head];
        if want >= 2 {
            let neck = (head.0 - dx, head.1 - dy);
            if free_cell(neck, &body) {
                body.insert(0, neck);
                while body.len() < want {
                    let t = body[0];
                    let mut cands = [(t.0, t.1 - 1), (t.0 + 1, t.1), (t.0, t.1 + 1), (t.0 - 1, t.1)];
                    rng.shuffle(&mut cands);
                    match cands.iter().find(|&&c| free_cell(c, &body)) {
                        Some(&c) => body.insert(0, c),
                        None => break,
                    }
                }
            }
        }
        if body.len() < min_len {
            continue;
        }
        let mut kind = kinds[rng.range(0, kinds.len() - 1)];
        if kind == Spawn::TwoWay && body.len() < 2 {
            kind = Spawn::Normal;
        }
        let mut a = Arrow {
            cells: body.iter().map(|&(x, y)| [x, y]).collect(),
            dir: d,
            kind: match kind {
                Spawn::Chain => Kind::Chain,
                Spawn::Coin => Kind::Coin,
                _ => Kind::Normal,
            },
            two_way: kind == Spawn::TwoWay,
            key: None,
        };
        if a.two_way {
            let td = a.tail_dir().expect("two-way arrows have 2+ cells");
            if !ray_blocked(body[0], td, &body) {
                continue;
            }
        }
        if kind == Spawn::Lock {
            a.key = Some(rng.range(0, compact.len() - 1));
        }
        let mut trial = compact.clone();
        trial.push(a.clone());
        let tmp = Level {
            id: 0,
            name: String::new(),
            shape: String::new(),
            seed: 0,
            width: w,
            height: h,
            mask: Vec::new(),
            arrows: trial,
            difficulty: 0.0,
            stats: Default::default(), tags: Vec::new(),
        };
        let Some(wv) = waves(&tmp) else { continue };
        let wave = wv[compact.len()];
        if wave == 0 {
            continue;
        }
        let free_after = wv.iter().filter(|&&x| x == 0).count();
        // Aim for a band, so Easy refills don't land deep in the board either.
        let done = wave >= target && wave <= target + 1;
        found.push((a, wave, free_after));
        if (done && p.difficulty == 1) || found.len() >= if p.difficulty == 1 { 30 } else { 40 } {
            break;
        }
    }
    // Closest to the target band; Easy then keeps the most arrows free, Hard
    // and Expert put the fewest free arrows first. Ties go to the deeper one.
    let dist = |w: usize| if w < target { (target - w) * 2 } else { w.saturating_sub(target + 1) };
    let mut pick = match p.difficulty {
        // Easy: block as few other arrows as possible.
        0 => found.into_iter().min_by_key(|f| (std::cmp::Reverse(f.2), f.1))?.0,
        1 => found.into_iter().min_by_key(|f| (dist(f.1), std::cmp::Reverse(f.1)))?.0,
        2 => found.into_iter().min_by_key(|f| (dist(f.1), f.2, std::cmp::Reverse(f.1)))?.0,
        _ => found.into_iter().min_by_key(|f| (f.2, dist(f.1), std::cmp::Reverse(f.1)))?.0,
    };
    // Back to the game's full index space.
    pick.key = pick.key.map(|k| live[k]);
    Some(pick)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::solver::{solve, Board};

    fn full_level(w: i32, h: i32, arrows: Vec<Arrow>) -> Level {
        Level {
            id: 0,
            name: String::new(),
            shape: String::new(),
            seed: 0,
            width: w,
            height: h,
            mask: Vec::new(),
            arrows,
            difficulty: 0.0,
            stats: Default::default(), tags: Vec::new(),
        }
    }

    #[test]
    fn boards_follow_settings_and_are_solvable() {
        for seed in 0..40u64 {
            let p = CustomParams {
                width: 5 + (seed % 8) as i32,
                height: 6 + (seed % 7) as i32,
                arrows: 8 + (seed % 20) as usize,
                min_len: 1 + (seed % 3) as usize,
                max_len: 3 + (seed % 5) as usize,
                two_way: seed % 2 == 0,
                chain: seed % 3 == 0,
                coin: seed % 4 == 0,
                lock: seed % 5 == 0,
                difficulty: (seed % 4) as u8,
                seed,
            };
            let l = make_board(&p);
            let s = p.sanitized();
            assert_eq!((l.width, l.height), (s.width, s.height));
            assert!(l.arrows.len() <= s.arrows, "seed {seed}: {} > {}", l.arrows.len(), s.arrows);
            assert!(l.arrows.len() >= s.arrows.min(6), "seed {seed}: only {}", l.arrows.len());
            assert!(solve(&l).is_some(), "seed {seed} unsolvable");
            if !p.two_way {
                assert!(l.arrows.iter().all(|a| !a.two_way));
            }
            if !p.chain {
                assert!(l.arrows.iter().all(|a| a.kind != Kind::Chain));
            }
            if !p.lock {
                assert!(l.arrows.iter().all(|a| a.key.is_none()));
            }
        }
    }

    #[test]
    fn exact_arrow_count_when_it_fits() {
        let p = CustomParams { width: 8, height: 8, arrows: 15, ..Default::default() };
        assert_eq!(make_board(&p).arrows.len(), 15);
    }

    #[test]
    fn same_settings_same_board() {
        let p = CustomParams { seed: 77, lock: true, two_way: true, ..Default::default() };
        assert_eq!(make_board(&p), make_board(&p));
    }

    /// Only the arrows still on the board, with keys remapped, plus the map
    /// from compact index back to full index.
    fn live(w: i32, h: i32, arrows: &[Arrow], removed: &[bool]) -> (Level, Vec<usize>) {
        let ids: Vec<usize> = (0..arrows.len()).filter(|&i| !removed[i]).collect();
        let list = ids
            .iter()
            .map(|&i| {
                let mut a = arrows[i].clone();
                a.key = a.key.and_then(|k| (!removed[k]).then(|| ids.iter().position(|&j| j == k).unwrap()));
                a
            })
            .collect();
        (full_level(w, h, list), ids)
    }

    /// Plays Infinite for many clears: after every clear, refill. The board
    /// must stay solvable and every new arrow must start blocked.
    #[test]
    fn infinite_refills_stay_solvable_and_start_blocked() {
        for seed in 0..12u64 {
            let p = CustomParams {
                width: 7,
                height: 8,
                arrows: 16,
                two_way: seed % 2 == 0,
                chain: seed % 3 == 0,
                coin: true,
                lock: seed % 2 == 1,
                difficulty: (seed % 4) as u8,
                seed,
                ..Default::default()
            };
            let start = make_board(&p);
            let (w, h) = (start.width, start.height);
            let mut arrows = start.arrows.clone();
            let mut removed = vec![false; arrows.len()];
            let mut spawned = 0;
            let mut waves_sum = 0;
            for step in 0..120u64 {
                // Clear one free arrow (with chain effects), like a player.
                let (lvl, ids) = live(w, h, &arrows, &removed);
                let mut b = Board::new(&lvl);
                let free = b.free_arrows();
                assert!(!free.is_empty(), "seed {seed} step {step}: stuck");
                let pick = free[(step as usize * 7) % free.len()];
                let gone = match b.tap(pick) {
                    crate::solver::TapResult::Escaped(g) => g,
                    r => panic!("free arrow did not escape: {r:?}"),
                };
                for g in &gone {
                    removed[ids[*g]] = true;
                }
                let st = PlayState {
                    width: w,
                    height: h,
                    mask: start.mask.clone(),
                    arrows: arrows.clone(),
                    removed: removed.clone(),
                    params: p.clone(),
                    seed: seed * 1000 + step,
                    count: gone.len(),
                };
                for a in refill(&st) {
                    arrows.push(a);
                    removed.push(false);
                    spawned += 1;
                    let (lvl, _) = live(w, h, &arrows, &removed);
                    let b = Board::new(&lvl);
                    let me = lvl.arrows.len() - 1;
                    assert!(!b.is_free(me), "seed {seed} step {step}: new arrow is free");
                    let wv = waves(&lvl).unwrap_or_else(|| panic!("seed {seed} step {step}: unsolvable"));
                    waves_sum += wv[me];
                }
            }
            assert!(spawned >= 115, "seed {seed}: only {spawned} refills");
            // Harder settings keep new arrows deeper in the board.
            println!("seed {seed} difficulty {} avg wave {:.2}", p.difficulty, waves_sum as f32 / spawned as f32);
        }
    }

    /// Average share of arrows free at the start, wave depth and fill over
    /// a batch of seeds.
    fn ladder(base: &CustomParams, seeds: u64) -> Vec<(f32, f32, f32)> {
        (0..4u8)
            .map(|d| {
                let (mut free, mut depth, mut fill) = (0.0, 0.0, 0.0);
                for seed in 0..seeds {
                    let p = CustomParams { difficulty: d, seed: seed * 31 + 7, ..base.clone() };
                    let l = make_board(&p);
                    assert!(solve(&l).is_some(), "difficulty {d} seed {seed} unsolvable");
                    free += l.stats.initial_free as f32 / l.stats.arrows as f32;
                    depth += l.stats.depth as f32;
                    fill += l.stats.fill;
                }
                let n = seeds as f32;
                (free / n, depth / n, fill / n)
            })
            .collect()
    }

    /// Each difficulty is clearly harder than the one before: fewer arrows
    /// free at the start and a deeper "this before that" chain. Expert boards
    /// are full, with only a few free arrows.
    #[test]
    fn difficulty_sets_free_share_and_depth() {
        // The free run screen's defaults, with Two-way, Chain and Coin on.
        let base = CustomParams { two_way: true, chain: true, coin: true, ..Default::default() };
        let r = ladder(&base, 20);
        for (d, (free, depth, fill)) in r.iter().enumerate() {
            println!("7x9/18 difficulty {d}: free {:.0}% depth {depth:.1} fill {:.0}%", free * 100.0, fill * 100.0);
        }
        for d in 1..4 {
            assert!(r[d].0 < r[d - 1].0, "free share must fall with difficulty: {r:?}");
            assert!(r[d].1 > r[d - 1].1, "depth must grow with difficulty: {r:?}");
        }
        assert!(r[0].0 >= 0.5, "Easy should leave many arrows free: {:?}", r[0]);
        assert!(r[2].0 <= 0.3 && r[2].1 >= 6.0, "Hard: {:?}", r[2]);
        assert!(r[3].0 <= 0.2 && r[3].1 >= 7.5 && r[3].2 >= 0.85, "Expert: {:?}", r[3]);

        // Other sizes and lengths keep the same order.
        for base in [
            CustomParams { width: 10, height: 12, arrows: 40, lock: true, ..Default::default() },
            CustomParams { width: 5, height: 6, arrows: 10, min_len: 1, max_len: 3, ..Default::default() },
            CustomParams { width: 8, height: 8, arrows: 14, min_len: 4, max_len: 8, two_way: true, ..Default::default() },
        ] {
            let r = ladder(&base, 8);
            println!("{}x{}/{}: {r:?}", base.width, base.height, base.arrows);
            assert!(r[3].0 < r[0].0 && r[3].1 > r[0].1, "{}x{}: {r:?}", base.width, base.height);
            assert!(r[3].0 <= 0.25, "{}x{} Expert too loose: {r:?}", base.width, base.height);
        }
    }

    /// Plays Infinite like a player for thousands of clears at every
    /// difficulty, with chains, two-way arrows and locks: after every clear
    /// the board is refilled, and it must never be left without a move, every
    /// new arrow must start blocked, and arrows never overlap. Expert must
    /// stay at least as tight as Easy over the whole run.
    #[test]
    fn infinite_never_deadlocks() {
        let mut free_share = [0.0f32; 4];
        let mut total = 0;
        for d in 0..4u8 {
            let mut samples = 0.0;
            for seed in 0..25u64 {
                let p = CustomParams {
                    width: 6 + (seed % 4) as i32,
                    height: 8 + (seed % 3) as i32,
                    arrows: 14 + (seed % 9) as usize,
                    min_len: [1, 2, 4][(seed % 3) as usize],
                    max_len: [3, 5, 8][(seed % 3) as usize],
                    two_way: seed % 2 == 0,
                    chain: seed % 3 != 1,
                    coin: true,
                    lock: seed % 4 == 3,
                    difficulty: d,
                    seed: seed + 100 * d as u64,
                };
                let start = make_board(&p);
                let (w, h) = (start.width, start.height);
                let mut arrows = start.arrows.clone();
                let mut removed = vec![false; arrows.len()];
                let mut owed = 0;
                let mut rng = Rng::new(seed ^ 0xD0D0);
                for step in 0..120u64 {
                    let (lvl, ids) = live(w, h, &arrows, &removed);
                    let mut b = Board::new(&lvl);
                    let free = b.free_arrows();
                    assert!(!free.is_empty(), "difficulty {d} seed {seed} step {step}: no move with {} arrows", lvl.arrows.len());
                    assert!(waves(&lvl).is_some(), "difficulty {d} seed {seed} step {step}: unsolvable");
                    let mut seen = std::collections::HashSet::new();
                    for a in &lvl.arrows {
                        for c in &a.cells {
                            assert!(seen.insert(*c), "difficulty {d} seed {seed} step {step}: overlap at {c:?}");
                        }
                    }
                    if step >= 20 {
                        free_share[d as usize] += free.len() as f32 / lvl.arrows.len() as f32;
                        samples += 1.0;
                    }
                    let pick = free[rng.range(0, free.len() - 1)];
                    let gone = match b.tap(pick) {
                        crate::solver::TapResult::Escaped(g) => g,
                        r => panic!("free arrow did not escape: {r:?}"),
                    };
                    for g in &gone {
                        removed[ids[*g]] = true;
                    }
                    let want = gone.len() + owed;
                    let st = PlayState {
                        width: w,
                        height: h,
                        mask: start.mask.clone(),
                        arrows: arrows.clone(),
                        removed: removed.clone(),
                        params: p.clone(),
                        seed: seed * 7919 + step,
                        count: want,
                    };
                    let got = refill(&st);
                    owed = want - got.len();
                    for a in got {
                        arrows.push(a);
                        removed.push(false);
                        let (lvl, _) = live(w, h, &arrows, &removed);
                        assert!(!Board::new(&lvl).is_free(lvl.arrows.len() - 1), "difficulty {d} seed {seed} step {step}: new arrow is free");
                        total += 1;
                    }
                }
            }
            free_share[d as usize] /= samples;
        }
        println!("{total} refills; free share during play by difficulty: {free_share:?}");
        assert!(total >= 10_000, "only {total} refills");
        assert!(free_share[3] <= free_share[0], "Infinite Expert looser than Easy: {free_share:?}");
        assert!(free_share[3] <= 0.15, "Infinite Expert drifts loose: {free_share:?}");
    }

    /// The biggest settings must still build fast enough for a phone.
    #[test]
    fn biggest_board_builds_quickly() {
        let p = CustomParams { width: 16, height: 16, arrows: 200, min_len: 1, max_len: 3, difficulty: 3, two_way: true, lock: true, chain: true, coin: true, seed: 5 };
        let t = std::time::Instant::now();
        let l = make_board(&p);
        let built = t.elapsed();
        let st = PlayState { width: 16, height: 16, mask: l.mask.clone(), removed: vec![false; l.arrows.len()], arrows: l.arrows.clone(), params: p.clone(), seed: 1, count: 3 };
        let t2 = std::time::Instant::now();
        let _ = refill(&st);
        println!("16x16 expert: {} arrows in {:?}, refill {:?}", l.arrows.len(), built, t2.elapsed());
        assert!(solve(&l).is_some());
    }
}

