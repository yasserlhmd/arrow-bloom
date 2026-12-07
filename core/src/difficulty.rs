//! Difficulty features and score.
//!
//! The classic puzzle is about spotting a free arrow, so difficulty comes from
//! how many arrows there are, how few are free at any moment, and how long the
//! longest "must leave first" chain is.

use crate::solver::Board;
use crate::{Level, Stats};

pub fn stats(level: &Level, active_cells: usize) -> Stats {
    let n = level.arrows.len();
    let cells: usize = level.arrows.iter().map(|a| a.cells.len()).sum();
    let mut b = Board::new(level);
    let initial_free = b.free_arrows().len();

    // Waves: remove all free arrows at once; the number of waves is the depth.
    // Track the share of waves where 2 or fewer arrows were free.
    let mut depth = 0;
    let mut tight = 0;
    let mut total_free = 0usize;
    while b.remaining > 0 {
        let free = b.free_arrows();
        if free.is_empty() {
            break;
        }
        depth += 1;
        total_free += free.len();
        if free.len() <= 2 {
            tight += 1;
        }
        for f in free {
            b.tap(f);
        }
    }
    let _ = total_free;
    Stats {
        arrows: n,
        cells,
        fill: if active_cells > 0 { cells as f32 / active_cells as f32 } else { 0.0 },
        initial_free,
        depth,
        tight_steps: if depth > 0 { tight as f32 / depth as f32 } else { 0.0 },
        avg_len: if n > 0 { cells as f32 / n as f32 } else { 0.0 },
        bot_hearts: 0.0,
        bot_fail: 0.0,
    }
}

/// A single 0..100-ish score. Weights are a first guess, to be tuned from
/// player data (win rate, hearts lost, time per level).
pub fn score(s: &Stats) -> f32 {
    if s.arrows == 0 {
        return 0.0;
    }
    let free_ratio = s.initial_free as f32 / s.arrows as f32;
    let size = (s.arrows as f32).sqrt() * 4.0;
    let depth = s.depth as f32 * 2.2;
    let scarcity = (1.0 - free_ratio) * 12.0;
    let tight = s.tight_steps * 10.0;
    // Simulated casual players: how many hearts they lose, how often they fail.
    let bots = s.bot_hearts * 6.0 + s.bot_fail * 15.0;
    size + depth + scarcity + tight + bots
}


/// Number of direction changes along a snake's body.
pub fn turns(cells: &[[i32; 2]]) -> usize {
    let mut t = 0;
    for i in 2..cells.len() {
        let a = (cells[i - 1][0] - cells[i - 2][0], cells[i - 1][1] - cells[i - 2][1]);
        let b = (cells[i][0] - cells[i - 1][0], cells[i][1] - cells[i - 1][1]);
        if a != b {
            t += 1;
        }
    }
    t
}

/// Longest run of turns in the same rotation (a coil when 3 or more).
fn coil(cells: &[[i32; 2]]) -> usize {
    let (mut best, mut run, mut last) = (0usize, 0usize, 0i32);
    for i in 2..cells.len() {
        let a = (cells[i - 1][0] - cells[i - 2][0], cells[i - 1][1] - cells[i - 2][1]);
        let b = (cells[i][0] - cells[i - 1][0], cells[i][1] - cells[i - 1][1]);
        if a == b {
            continue;
        }
        let cross = a.0 * b.1 - a.1 * b.0;
        run = if cross == last { run + 1 } else { 1 };
        last = cross;
        best = best.max(run);
    }
    best
}

/// Patterns found on a board (see Level::tags). Each tag is a measured
/// property, so a lesson unlocked by it matches what is on screen.
pub fn tags(level: &Level) -> Vec<String> {
    let mut out: Vec<String> = Vec::new();
    let arrows = &level.arrows;
    let n = arrows.len();
    if n == 0 {
        return out;
    }
    if level.shape != "rect" && !level.shape.is_empty() {
        out.push("picture".into());
    }
    if arrows.iter().any(|a| a.cells.len() >= 8 && coil(&a.cells) >= 3) {
        out.push("spiral".into());
    }
    let b = Board::new(level);
    // Who blocks whom at the start.
    let mut blocked_by: Vec<Option<usize>> = vec![None; n];
    for i in 0..n {
        blocked_by[i] = b.blocker(i).map(|(k, _)| k);
    }
    let side = level.width.max(level.height) as usize;
    let long_blocker = (0..n).any(|k| {
        arrows[k].cells.len() >= side.max(10) && blocked_by.iter().filter(|&&x| x == Some(k)).count() >= 3
    });
    if long_blocker {
        out.push("long_blocker".into());
    }
    // Interlock: a bent snake blocked by another bent snake that it hugs
    // along at least 3 cells, so their order has to be read carefully.
    let interlock = (0..n).any(|i| {
        let Some(k) = blocked_by[i] else { return false };
        if arrows[i].cells.len() < 3 || arrows[k].cells.len() < 3 || turns(&arrows[i].cells) == 0 || turns(&arrows[k].cells) == 0 {
            return false;
        }
        let touch = arrows[i]
            .cells
            .iter()
            .filter(|c| arrows[k].cells.iter().any(|d| (c[0] - d[0]).abs() + (c[1] - d[1]).abs() == 1))
            .count();
        touch >= 3
    });
    if interlock {
        out.push("interlock".into());
    }
    let free = level.stats.initial_free;
    if n >= 20 && (free as f32) <= (n as f32 * 0.08).max(3.0) {
        out.push("bottleneck".into());
    }
    out
}
