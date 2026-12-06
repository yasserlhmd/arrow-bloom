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

/// Levels per album: 15 albums x 20 = the 300-level main path.
pub const ALBUM_SIZE: u32 = 20;
pub const MAIN_LEVELS: u32 = 300;

const CANDIDATES: u64 = 8;

/// Target difficulty with a gentle rise, a harder level every 5th and a
/// breather right after.
pub fn target(n: u32) -> f32 {
    let base = 21.0 + 30.0 * (1.0 - (-(n as f32) / 45.0).exp()) + n as f32 * 0.07;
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
        two_way: if n >= 15 { 1 + (n as usize / 25).min(3) } else { 0 },
        locks: if n >= 35 { 1 + (n as usize / 50).min(2) } else if n >= 30 && n % 2 == 1 { 1 } else { 0 },
    };
    (p, shape)
}

/// Highest acceptable casual-bot fail rate: none early, a little later on.
pub fn max_fail(n: u32) -> f32 {
    match n {
        0..=14 => 0.0,
        15..=49 => 0.12,
        _ => 0.25,
    }
}

pub fn make_level(n: u32) -> Level {
    let goal = target(n);
    let cost = |l: &Level| (l.difficulty - goal).abs() + (l.stats.bot_fail - max_fail(n)).max(0.0) * 200.0;
    let mut best: Option<Level> = None;
    for k in 0..CANDIDATES {
        let seed = n as u64 * 1000 + k;
        let (p, shape) = params_for(n, seed);
        let mut l = generate(&p);
        l.shape = shape;
        let better = match &best {
            None => true,
            Some(b) => cost(&l) < cost(b),
        };
        if better {
            best = Some(l);
        }
    }
    let mut l = best.unwrap();
    l.id = n;
    let album = ALBUMS[((n - 1) / ALBUM_SIZE) as usize % ALBUMS.len()];
    l.name = if l.shape != "rect" {
        let title = shapes::by_name(&l.shape).map(|s| s.title).unwrap_or("Picture");
        format!("{album} · {title}")
    } else {
        format!("{album} {}", (n - 1) % ALBUM_SIZE + 1)
    };
    l
}

/// A board from a free seed, for the daily puzzle and friend challenges.
/// Uses mid-game settings and picks a picture or rectangle from the seed.
pub fn make_seeded(seed: u64, name: &str) -> Level {
    let mut rng = crate::rng::Rng::new(seed ^ 0xA11CE);
    let n = 30 + rng.range(0, 50) as u32;
    let picture = rng.range(0, 2) > 0;
    let (mut p, mut shape) = params_for(n, seed);
    if picture {
        let s = &SHAPES[rng.range(0, SHAPES.len() - 1)];
        p.mask = s.rows.iter().map(|r| r.to_string()).collect();
        shape = s.name.to_string();
    }
    p.chains = rng.range(0, 2);
    p.locks = rng.range(0, 2);
    let mut l = generate(&p);
    l.shape = shape;
    l.id = 0;
    l.name = name.to_string();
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
