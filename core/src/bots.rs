//! Simulated players.
//!
//! The classic puzzle is about spotting a free arrow, so a bot is modelled as a
//! player who looks at arrows one at a time and sometimes misjudges a blocked
//! one as free. Misjudging is more likely when the path is long and the blocker
//! is far away. Many runs give expected hearts lost and a fail rate, which feed
//! the difficulty score and can be compared with real player data later.

use crate::rng::Rng;
use crate::solver::{Board, TapResult};
use crate::Level;

#[derive(Clone, Debug, Default, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct BotReport {
    /// Average hearts lost per attempt (capped at 3).
    pub hearts: f32,
    /// Share of attempts that ran out of hearts.
    pub fail_rate: f32,
    /// Average arrows looked at before each tap (a proxy for search time).
    pub scan: f32,
}

/// `skill` 0..1: 1 never misjudges, 0 misjudges often.
pub fn simulate(level: &Level, skill: f32, runs: usize, seed: u64) -> BotReport {
    let mut rng = Rng::new(seed ^ 0xB07);
    let n = level.arrows.len();
    if n == 0 || runs == 0 {
        return BotReport::default();
    }
    let (mut hearts_sum, mut fails, mut scan_sum, mut taps) = (0.0f32, 0usize, 0usize, 0usize);
    let mut order: Vec<usize> = (0..n).collect();
    for _ in 0..runs {
        let mut b = Board::new(level);
        let mut hearts = 3;
        let mut last_wrong: Option<usize> = None;
        let mut guard = 0;
        while b.remaining > 0 && hearts > 0 && guard < n * 8 {
            guard += 1;
            rng.shuffle(&mut order);
            let mut pick = None;
            let mut looked = 0;
            for &i in &order {
                if b.removed[i] || b.is_locked(i) {
                    continue;
                }
                looked += 1;
                let free = b.is_free(i);
                let judged_free = if free {
                    rng.f32() > 0.04
                } else {
                    let (_, dist) = b.blocker(i).unwrap_or((i, 0));
                    let err = (1.0 - skill) * (0.06 + 0.035 * dist as f32).min(0.6);
                    rng.f32() < err
                };
                if judged_free {
                    pick = Some(i);
                    break;
                }
            }
            scan_sum += looked;
            taps += 1;
            let i = match pick {
                Some(i) => i,
                // Nothing looked free: the player keeps searching and finds one.
                None => match b.free_arrows().first() {
                    Some(&f) => f,
                    None => break,
                },
            };
            match b.tap(i) {
                TapResult::Blocked { .. } => {
                    if last_wrong != Some(i) {
                        hearts -= 1;
                    }
                    last_wrong = Some(i);
                }
                TapResult::Escaped(_) => last_wrong = None,
                _ => {}
            }
        }
        hearts_sum += (3 - hearts) as f32;
        if hearts == 0 {
            fails += 1;
        }
    }
    BotReport {
        hearts: hearts_sum / runs as f32,
        fail_rate: fails as f32 / runs as f32,
        scan: if taps > 0 { scan_sum as f32 / taps as f32 } else { 0.0 },
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::generator::{generate, GenParams};

    #[test]
    fn skilled_bots_lose_fewer_hearts() {
        let l = generate(&GenParams { mask: crate::shapes::rect(9, 11), seed: 3, ..Default::default() });
        let casual = simulate(&l, 0.3, 200, 1);
        let expert = simulate(&l, 0.95, 200, 1);
        assert!(expert.hearts < casual.hearts, "{expert:?} vs {casual:?}");
        assert!(simulate(&l, 1.0, 50, 2).fail_rate == 0.0);
    }
}
