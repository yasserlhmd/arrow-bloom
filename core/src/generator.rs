//! Removal-order generator.
//!
//! 1. Give every playable cell a removal time: outside-in (the fewest cells
//!    between it and an edge) plus a little noise.
//! 2. Point each cell in a direction where every cell on its ray leaves
//!    earlier. That makes the "blocked by" graph acyclic, so the board is
//!    solvable by construction.
//! 3. Merge neighbouring cells into bent snakes, keeping only merges that the
//!    greedy solver can still clear.
//! 4. Turn a few arrows into special pieces (chain, coin).

use crate::difficulty;
use crate::rng::Rng;
use crate::solver::arrangement_solvable;
use crate::{Arrow, Dir, Kind, Level};

#[derive(Clone, Debug)]
pub struct GenParams {
    pub mask: Vec<String>,
    pub seed: u64,
    /// 0 = strict outside-in layers, higher = more random order.
    pub noise: f32,
    /// 0..1, how strongly to prefer directions that cross many cells.
    pub blocker_bias: f32,
    pub min_len: usize,
    pub max_len: usize,
    pub chains: usize,
    pub coins: usize,
    pub two_way: usize,
    pub locks: usize,
    /// Share of snakes that aim for a long body (60..100% of max_len); the
    /// rest stay short (min_len..max_len/3). 0 keeps the old uniform pick.
    pub long_share: f32,
    /// 0..1: how strongly a growing snake keeps turning the same way, which
    /// coils long bodies into hooks and spirals.
    pub curl: f32,
    /// 0..1: how strongly a growing snake keeps going straight (endless
    /// "straight" recipe). 0 = off, which leaves older levels unchanged.
    pub straight: f32,
    /// Arrows this short (or shorter) get merged into a neighbour's tail
    /// when the board stays solvable. 0 = off (older levels unchanged).
    pub absorb: usize,
}

impl Default for GenParams {
    fn default() -> Self {
        GenParams {
            mask: crate::shapes::rect(6, 6),
            seed: 1,
            noise: 0.6,
            blocker_bias: 0.5,
            min_len: 2,
            max_len: 5,
            chains: 0,
            coins: 0,
            two_way: 0,
            locks: 0,
            long_share: 0.0,
            curl: 0.0,
            straight: 0.0,
            absorb: 0,
        }
    }
}

fn parse_mask(mask: &[String]) -> (i32, i32, Vec<bool>) {
    let h = mask.len() as i32;
    let w = mask.iter().map(|r| r.chars().count()).max().unwrap_or(0) as i32;
    let mut cells = vec![false; (w * h) as usize];
    for (y, r) in mask.iter().enumerate() {
        for (x, c) in r.chars().enumerate() {
            cells[y * w as usize + x] = c == '#';
        }
    }
    (w, h, cells)
}

pub fn generate(p: &GenParams) -> Level {
    let mut level = generate_unscored(p);
    score_with_bots(&mut level, p.seed);
    level
}

/// Simulated casual players plus the difficulty score. Split out so the
/// endless engine can run it only on the candidate it keeps.
pub fn score_with_bots(level: &mut Level, seed: u64) {
    let bot = crate::bots::simulate(level, 0.5, 30, seed);
    level.stats.bot_hearts = bot.hearts;
    level.stats.bot_fail = bot.fail_rate;
    level.difficulty = difficulty::score(&level.stats);
}

/// The board and its structural stats, without the (slower) bot runs.
pub fn generate_unscored(p: &GenParams) -> Level {
    let mut rng = Rng::new(p.seed);
    let (w, h, active) = parse_mask(&p.mask);
    let idx = |x: i32, y: i32| (y * w + x) as usize;
    let inb = |x: i32, y: i32| x >= 0 && y >= 0 && x < w && y < h;

    // Ray lengths (active cells strictly along each direction).
    let ray_cells = |x: i32, y: i32, d: Dir| -> Vec<(i32, i32)> {
        let (dx, dy) = d.delta();
        let (mut cx, mut cy) = (x + dx, y + dy);
        let mut v = Vec::new();
        while inb(cx, cy) {
            if active[idx(cx, cy)] {
                v.push((cx, cy));
            }
            cx += dx;
            cy += dy;
        }
        v
    };

    // 1. Removal times.
    let mut t = vec![f32::INFINITY; (w * h) as usize];
    for y in 0..h {
        for x in 0..w {
            if active[idx(x, y)] {
                let m = Dir::ALL
                    .iter()
                    .map(|&d| ray_cells(x, y, d).len())
                    .min()
                    .unwrap();
                t[idx(x, y)] = m as f32 + rng.f32() * p.noise;
            }
        }
    }

    // 2. Directions.
    let mut dir: Vec<Option<Dir>> = vec![None; (w * h) as usize];
    for y in 0..h {
        for x in 0..w {
            if !active[idx(x, y)] {
                continue;
            }
            let tc = t[idx(x, y)];
            let mut options: Vec<(Dir, usize)> = Vec::new();
            for d in Dir::ALL {
                let ray = ray_cells(x, y, d);
                if ray.iter().all(|&(rx, ry)| t[idx(rx, ry)] < tc) {
                    options.push((d, ray.len()));
                }
            }
            if options.is_empty() {
                continue;
            }
            // Weighted pick: bias toward long rays (more blockers to read).
            let weights: Vec<f32> = options
                .iter()
                .map(|&(_, n)| 1.0 + p.blocker_bias * 3.0 * n as f32)
                .collect();
            let total: f32 = weights.iter().sum();
            let mut r = rng.f32() * total;
            let mut pick = options[0].0;
            for (k, wt) in weights.iter().enumerate() {
                if r < *wt {
                    pick = options[k].0;
                    break;
                }
                r -= wt;
            }
            dir[idx(x, y)] = Some(pick);
        }
    }

    // 3. Snakes. Start with one single-cell arrow per filled cell, then grow.
    let mut owner: Vec<i32> = vec![-1; (w * h) as usize];
    let mut arrows: Vec<Arrow> = Vec::new();
    for y in 0..h {
        for x in 0..w {
            if let Some(d) = dir[idx(x, y)] {
                owner[idx(x, y)] = arrows.len() as i32;
                arrows.push(Arrow { cells: vec![[x, y]], dir: d, kind: Kind::Normal, two_way: false, key: None });
            }
        }
    }

    let mut heads: Vec<usize> = (0..arrows.len()).collect();
    rng.shuffle(&mut heads);
    let mut dead = vec![false; arrows.len()];
    // Length goal per snake. Long ones grow first so they find room.
    let lo = p.min_len.max(1);
    let hi_len = p.max_len.max(1);
    let mut targets: Vec<usize> = vec![1; arrows.len()];
    for &k in &heads {
        targets[k] = if p.long_share <= 0.0 {
            rng.range(lo, hi_len)
        } else if rng.f32() < p.long_share {
            rng.range(((hi_len as f32 * 0.6) as usize).max(lo), hi_len)
        } else {
            rng.range(lo, (hi_len / 3).max(lo))
        };
    }
    if p.long_share > 0.0 {
        heads.sort_by_key(|&k| std::cmp::Reverse(targets[k]));
    }
    let mut spin: Vec<i32> = vec![1; arrows.len()];
    for v in spin.iter_mut() {
        *v = if rng.f32() < 0.5 { 1 } else { -1 };
    }

    for &hi in &heads {
        if dead[hi] || arrows[hi].cells.len() > 1 {
            continue;
        }
        let target = targets[hi];
        let d = arrows[hi].dir;
        let (dx, dy) = d.delta();
        let head = arrows[hi].head();
        // Cells on the head's forward ray may not join the body.
        let forward: Vec<(i32, i32)> = {
            let mut v = Vec::new();
            let (mut cx, mut cy) = (head[0] + dx, head[1] + dy);
            while inb(cx, cy) {
                v.push((cx, cy));
                cx += dx;
                cy += dy;
            }
            v
        };
        while arrows[hi].cells.len() < target {
            let tail = arrows[hi].cells[0];
            let cands: Vec<(i32, i32)> = if arrows[hi].cells.len() == 1 {
                // Neck sits straight behind the head, so the head reads clearly.
                vec![(head[0] - dx, head[1] - dy)]
            } else if p.straight > 0.0 && rng.f32() < p.straight {
                // Keep going the same way, else bend: long straight bars.
                let prev = arrows[hi].cells[1];
                let (ddx, ddy) = (tail[0] - prev[0], tail[1] - prev[1]);
                let mut side = vec![(tail[0] - ddy, tail[1] + ddx), (tail[0] + ddy, tail[1] - ddx)];
                rng.shuffle(&mut side);
                let mut c = vec![(tail[0] + ddx, tail[1] + ddy)];
                c.extend(side);
                c
            } else if p.curl > 0.0 && rng.f32() < p.curl {
                // Keep turning the snake's own way, else go straight, else
                // the other way: long bodies coil into hooks and spirals.
                let prev = arrows[hi].cells[1];
                let (ddx, ddy) = (tail[0] - prev[0], tail[1] - prev[1]);
                let s = spin[hi];
                let (tx, ty) = (-ddy * s, ddx * s);
                vec![
                    (tail[0] + tx, tail[1] + ty),
                    (tail[0] + ddx, tail[1] + ddy),
                    (tail[0] - tx, tail[1] - ty),
                ]
            } else {
                let mut c = vec![
                    (tail[0], tail[1] - 1),
                    (tail[0] + 1, tail[1]),
                    (tail[0], tail[1] + 1),
                    (tail[0] - 1, tail[1]),
                ];
                rng.shuffle(&mut c);
                c
            };
            let mut grown = false;
            for (cx, cy) in cands {
                if !inb(cx, cy) || forward.contains(&(cx, cy)) {
                    continue;
                }
                let o = owner[idx(cx, cy)];
                if o < 0 || o as usize == hi || dead[o as usize] || arrows[o as usize].cells.len() != 1 {
                    continue;
                }
                let o = o as usize;
                // Tentative merge: drop arrow o, prepend its cell to hi.
                let mut trial: Vec<Arrow> = Vec::with_capacity(arrows.len());
                for (k, a) in arrows.iter().enumerate() {
                    if dead[k] || k == o {
                        continue;
                    }
                    if k == hi {
                        let mut na = a.clone();
                        na.cells.insert(0, [cx, cy]);
                        trial.push(na);
                    } else {
                        trial.push(a.clone());
                    }
                }
                if arrangement_solvable(w, h, &trial) {
                    arrows[hi].cells.insert(0, [cx, cy]);
                    dead[o] = true;
                    owner[idx(cx, cy)] = hi as i32;
                    grown = true;
                    break;
                }
            }
            if !grown {
                break;
            }
        }
    }

    let mut arrows: Vec<Arrow> = arrows
        .into_iter()
        .enumerate()
        .filter(|(k, _)| !dead[*k])
        .map(|(_, a)| a)
        .collect();

    // 3b. Absorb short leftovers into a neighbour's tail, so boards read as
    // long winding snakes instead of many stubs (endless "length" control).
    if p.absorb > 0 {
        absorb_short(&mut arrows, w, h, p, &mut rng);
    }

    // 4. Special pieces: prefer longer arrows for chains, any for coins.
    let mut order: Vec<usize> = (0..arrows.len()).collect();
    rng.shuffle(&mut order);
    order.sort_by_key(|&i| std::cmp::Reverse(arrows[i].cells.len()));
    let mut placed = 0;
    for &i in order.iter() {
        if placed >= p.chains {
            break;
        }
        arrows[i].kind = Kind::Chain;
        placed += 1;
    }
    let mut placed = 0;
    let mut order2: Vec<usize> = (0..arrows.len()).collect();
    rng.shuffle(&mut order2);
    for &i in order2.iter() {
        if placed >= p.coins {
            break;
        }
        if arrows[i].kind == Kind::Normal {
            arrows[i].kind = Kind::Coin;
            placed += 1;
        }
    }

    // Two-way arrows: any arrow of 2+ cells (an extra exit only makes it easier
    // to free, so the board stays solvable).
    let mut order3: Vec<usize> = (0..arrows.len()).filter(|&i| arrows[i].cells.len() >= 2).collect();
    rng.shuffle(&mut order3);
    for &i in order3.iter().take(p.two_way) {
        if arrows[i].kind == Kind::Normal {
            arrows[i].two_way = true;
        }
    }

    // Locks: a locked arrow's key must leave in an earlier wave, so a valid
    // order still exists (every dependency points to an earlier wave).
    if p.locks > 0 {
        if let Some(wave) = crate::solver::waves(&crate::Level {
            id: 0, name: String::new(), shape: String::new(), seed: 0, width: w, height: h,
            mask: Vec::new(), arrows: arrows.clone(), difficulty: 0.0, stats: Default::default(), tags: Vec::new(),
        }) {
            let mut cands: Vec<usize> = (0..arrows.len())
                .filter(|&i| wave[i] >= 1 && arrows[i].kind == Kind::Normal && !arrows[i].two_way)
                .collect();
            rng.shuffle(&mut cands);
            let mut used_keys: Vec<usize> = Vec::new();
            let mut placed = 0;
            for &l in &cands {
                if placed >= p.locks {
                    break;
                }
                let keys: Vec<usize> = (0..arrows.len())
                    .filter(|&k| k != l && wave[k] < wave[l] && arrows[k].key.is_none() && !used_keys.contains(&k))
                    .collect();
                if keys.is_empty() {
                    continue;
                }
                // Prefer a far-away key so the player has to look around.
                let lh = arrows[l].head();
                let k = *keys
                    .iter()
                    .max_by_key(|&&k| {
                        let kh = arrows[k].head();
                        (kh[0] - lh[0]).abs() + (kh[1] - lh[1]).abs() + (rng.f32() * 3.0) as i32
                    })
                    .unwrap();
                arrows[l].key = Some(k);
                used_keys.push(k);
                placed += 1;
            }
        }
    }

    let mut level = Level {
        id: 0,
        name: String::new(),
        shape: String::new(),
        seed: p.seed,
        width: w,
        height: h,
        mask: p.mask.clone(),
        arrows,
        difficulty: 0.0,
        stats: Default::default(), tags: Vec::new(),
    };
    let active_count = active.iter().filter(|&&a| a).count();
    level.stats = difficulty::stats(&level, active_count);
    level
}

/// Merge arrows of `p.absorb` cells or fewer onto the tail of a touching
/// arrow. The merged body must not cross the host's own head ray, stays
/// under 1.5x max_len, and the whole board must stay solvable.
fn absorb_short(arrows: &mut Vec<Arrow>, w: i32, h: i32, p: &GenParams, rng: &mut Rng) {
    let cap = (p.max_len as f32 * 1.5) as usize;
    for _pass in 0..3 {
        let mut owner = vec![-1i32; (w * h) as usize];
        for (i, a) in arrows.iter().enumerate() {
            for c in &a.cells {
                owner[(c[1] * w + c[0]) as usize] = i as i32;
            }
        }
        let mut dead = vec![false; arrows.len()];
        let mut shorts: Vec<usize> = (0..arrows.len()).filter(|&i| arrows[i].cells.len() <= p.absorb).collect();
        rng.shuffle(&mut shorts);
        let mut changed = false;
        for s in shorts {
            if dead[s] {
                continue;
            }
            let ends = [*arrows[s].cells.last().unwrap(), arrows[s].cells[0]];
            let mut hosts: Vec<(usize, u8)> = Vec::new();
            for (e, end) in ends.iter().enumerate() {
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                    let (x, y) = (end[0] + dx, end[1] + dy);
                    if x < 0 || y < 0 || x >= w || y >= h {
                        continue;
                    }
                    let o = owner[(y * w + x) as usize];
                    if o < 0 || o as usize == s || dead[o as usize] {
                        continue;
                    }
                    let k = o as usize;
                    if arrows[k].cells.len() + arrows[s].cells.len() > cap {
                        continue;
                    }
                    // Host's tail touches either end of the stub: the stub
                    // becomes the host's new tail.
                    if arrows[k].cells[0] == [x, y] {
                        hosts.push((k, if e == 1 { 1 } else { 0 }));
                    }
                    // Stub's tail touches the host's head: the host becomes
                    // the stub's body and the stub keeps its head.
                    if e == 1 && arrows[k].head() == [x, y] {
                        hosts.push((k, 2));
                    }
                }
            }
            rng.shuffle(&mut hosts);
            for (k, mode) in hosts {
                let merged = if mode == 2 {
                    // Host body must stay off the stub's forward ray.
                    let hd = arrows[s].head();
                    let (dx, dy) = arrows[s].dir.delta();
                    let on_ray = arrows[k].cells.iter().any(|c| {
                        let (rx, ry) = (c[0] - hd[0], c[1] - hd[1]);
                        (dx != 0 && ry == 0 && rx.signum() == dx) || (dy != 0 && rx == 0 && ry.signum() == dy)
                    });
                    if on_ray {
                        continue;
                    }
                    let mut m = arrows[s].clone();
                    let mut cells = arrows[k].cells.clone();
                    cells.extend(m.cells.iter().copied());
                    m.cells = cells;
                    m
                } else {
                    let mut body: Vec<[i32; 2]> = arrows[s].cells.clone();
                    if mode == 1 {
                        body.reverse();
                    }
                    // Not on the host's forward ray, or it would block itself.
                    let hd = arrows[k].head();
                    let (dx, dy) = arrows[k].dir.delta();
                    let on_ray = body.iter().any(|c| {
                        let (rx, ry) = (c[0] - hd[0], c[1] - hd[1]);
                        (dx != 0 && ry == 0 && rx.signum() == dx) || (dy != 0 && rx == 0 && ry.signum() == dy)
                    });
                    if on_ray {
                        continue;
                    }
                    let mut m = arrows[k].clone();
                    body.extend(m.cells.iter().copied());
                    m.cells = body;
                    m
                };
                let trial: Vec<Arrow> = arrows
                    .iter()
                    .enumerate()
                    .filter(|(i, _)| *i != s && !dead[*i])
                    .map(|(i, a)| if i == k { merged.clone() } else { a.clone() })
                    .collect();
                if arrangement_solvable(w, h, &trial) {
                    for c in &arrows[s].cells {
                        owner[(c[1] * w + c[0]) as usize] = k as i32;
                    }
                    arrows[k] = merged;
                    dead[s] = true;
                    changed = true;
                    break;
                }
            }
        }
        let keep: Vec<Arrow> = arrows.drain(..).enumerate().filter(|(i, _)| !dead[*i]).map(|(_, a)| a).collect();
        *arrows = keep;
        if !changed {
            break;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::shapes;
    use crate::solver::{solve, Board, TapResult};

    #[test]
    fn every_generated_level_is_solvable() {
        for seed in 0..200u64 {
            for shape in shapes::SHAPES.iter().take(4) {
                let p = GenParams {
                    mask: shape.rows.iter().map(|s| s.to_string()).collect(),
                    seed,
                    noise: (seed % 5) as f32 * 0.5,
                    chains: 1,
                    coins: 1,
                    two_way: 3,
                    locks: 2,
                    ..Default::default()
                };
                let l = generate(&p);
                assert!(solve(&l).is_some(), "seed {seed} shape {}", shape.name);
                assert!(!l.arrows.is_empty());
            }
        }
    }

    #[test]
    fn same_seed_same_level() {
        let p = GenParams { seed: 42, ..Default::default() };
        assert_eq!(generate(&p), generate(&p));
    }

    #[test]
    fn rect_fills_fully() {
        let p = GenParams { mask: shapes::rect(8, 8), noise: 0.3, ..Default::default() };
        let l = generate(&p);
        let cells: usize = l.arrows.iter().map(|a| a.cells.len()).sum();
        assert!(cells as f32 / 64.0 > 0.9, "fill {}", cells);
    }

    #[test]
    fn greedy_taps_clear_board_and_blocked_taps_do_nothing() {
        let p = GenParams { mask: shapes::rect(7, 7), seed: 9, chains: 2, ..Default::default() };
        let l = generate(&p);
        let mut b = Board::new(&l);
        let mut guard = 0;
        while b.remaining > 0 {
            // Tap a blocked arrow first: must not change the board.
            if let Some(blocked) = (0..l.arrows.len()).find(|&i| !b.removed[i] && !b.is_free(i)) {
                let before = b.remaining;
                assert!(matches!(b.tap(blocked), TapResult::Blocked { .. }));
                assert_eq!(before, b.remaining);
            }
            let hint = b.best_hint().expect("monotone board always has a free arrow");
            assert!(matches!(b.tap(hint), TapResult::Escaped(_)));
            guard += 1;
            assert!(guard < 1000);
        }
    }
}
