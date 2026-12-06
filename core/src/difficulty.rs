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
