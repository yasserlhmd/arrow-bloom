//! Level progression. `make_level(n)` is deterministic, so the game can either
//! load a pre-built pack (web) or rebuild any level on the device (native,
//! through the GDExtension) and get the exact same board.

use crate::generator::{generate, GenParams};
use crate::shapes::{self, SHAPES};
use crate::Level;

pub const ALBUMS: &[&str] = &[
    "First Steps", "Meadow", "Harbour", "Orchard", "Old Town",
    "Night Sky", "Tea House", "Snowfield", "Lighthouse", "Market",
    "Canyon", "Lagoon", "Observatory", "Bazaar", "Summit",
];

const CANDIDATES: u64 = 6;

/// Target difficulty with a gentle rise, a harder level every 5th and a
/// breather right after.
pub fn target(n: u32) -> f32 {
    let base = 20.0 + 26.0 * (1.0 - (-(n as f32) / 45.0).exp()) + n as f32 * 0.05;
    match n % 5 {
        0 => base * 1.18,
        1 if n > 5 => base * 0.85,
        _ => base,
    }
}

fn params_for(n: u32, seed: u64) -> (GenParams, String) {
    let f = n as f32;
    let picture = n >= 12 && n % 4 == 0;
    let (mask, shape) = if picture {
        let s = &SHAPES[((n / 4) as usize) % SHAPES.len()];
        (s.rows.iter().map(|r| r.to_string()).collect(), s.name.to_string())
    } else {
        let (w, h) = match n {
            1 => (3, 3),
            2 => (4, 4),
            3 => (4, 5),
            4 => (5, 5),
            _ => {
                let w = (5 + (n - 4) / 7).min(11) as usize;
                let h = (w + 1 + (n / 12) as usize).min(14);
                (w, h)
            }
        };
        (shapes::rect(w, h), "rect".to_string())
    };
    let p = GenParams {
        mask,
        seed,
        noise: (0.25 + f * 0.02).min(1.4),
        blocker_bias: (0.15 + f * 0.012).min(0.9),
        min_len: if n <= 2 { 1 } else { 2 },
        max_len: (2 + n / 6).min(8) as usize,
        chains: if n >= 25 && n % 3 == 0 { 2 } else if n >= 10 && n % 2 == 0 { 1 } else { 0 },
        coins: if n >= 5 { 1 + (n as usize / 30).min(2) } else { 0 },
    };
    (p, shape)
}

pub fn make_level(n: u32) -> Level {
    let goal = target(n);
    let mut best: Option<Level> = None;
    for k in 0..CANDIDATES {
        let seed = n as u64 * 1000 + k;
        let (p, shape) = params_for(n, seed);
        let mut l = generate(&p);
        l.shape = shape;
        let better = match &best {
            None => true,
            Some(b) => (l.difficulty - goal).abs() < (b.difficulty - goal).abs(),
        };
        if better {
            best = Some(l);
        }
    }
    let mut l = best.unwrap();
    l.id = n;
    let album = ALBUMS[((n - 1) / 10) as usize % ALBUMS.len()];
    l.name = if l.shape != "rect" {
        let title = shapes::by_name(&l.shape).map(|s| s.title).unwrap_or("Picture");
        format!("{album} · {title}")
    } else {
        format!("{album} {}", (n - 1) % 10 + 1)
    };
    l
}

pub fn make_pack(count: u32) -> Vec<Level> {
    (1..=count).map(make_level).collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::solver::solve;

    #[test]
    fn pack_levels_are_solvable_and_reproducible() {
        for n in 1..=40 {
            let l = make_level(n);
            assert!(solve(&l).is_some(), "level {n}");
            assert_eq!(l, make_level(n));
        }
    }
}
