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

/// Where a level sits in its 10-level cycle. The baseline rises album by
/// album; inside every 10 levels the pace is a sawtooth: warm-up, rise, a
/// Hard level at 5, a breather at 6, rise again, Super hard at 10.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Beat {
    Warmup,
    Normal,
    Hard,
    Breather,
    SuperHard,
}

pub fn beat(n: u32) -> Beat {
    let pos = (n - 1) % 10 + 1;
    match pos {
        1 => Beat::Warmup,
        5 if n >= 15 => Beat::Hard,
        6 if n >= 15 => Beat::Breather,
        10 if n >= 30 => Beat::SuperHard,
        10 if n >= 20 => Beat::Hard,
        _ => Beat::Normal,
    }
}

/// Baseline knobs by level, linear between anchors:
/// (level, width, height, longest snake, long-snake share, curl).
const ANCHORS: &[(f32, f32, f32, f32, f32, f32)] = &[
    (5.0, 5.0, 6.0, 3.0, 0.0, 0.0),
    (20.0, 8.0, 10.0, 5.0, 0.10, 0.10),
    (40.0, 10.0, 13.0, 8.0, 0.15, 0.20),
    (60.0, 12.0, 16.0, 10.0, 0.20, 0.30),
    (120.0, 16.0, 22.0, 16.0, 0.25, 0.40),
    (200.0, 20.0, 28.0, 24.0, 0.30, 0.50),
    (300.0, 24.0, 34.0, 40.0, 0.35, 0.60),
];

fn baseline(n: u32) -> (f32, f32, f32, f32, f32) {
    let f = n as f32;
    let mut lo = ANCHORS[0];
    let mut hi = ANCHORS[ANCHORS.len() - 1];
    if f <= lo.0 {
        return (lo.1, lo.2, lo.3, lo.4, lo.5);
    }
    if f >= hi.0 {
        // Past the main path keep growing slowly, capped for phones.
        let k = ((f - hi.0) / 200.0).min(1.0);
        return (hi.1 + 4.0 * k, hi.2 + 6.0 * k, hi.3, hi.4, hi.5);
    }
    for w in ANCHORS.windows(2) {
        if f >= w[0].0 && f <= w[1].0 {
            lo = w[0];
            hi = w[1];
            break;
        }
    }
    let t = (f - lo.0) / (hi.0 - lo.0);
    let m = |a: f32, b: f32| a + (b - a) * t;
    (m(lo.1, hi.1), m(lo.2, hi.2), m(lo.3, hi.3), m(lo.4, hi.4), m(lo.5, hi.5))
}

/// Old-style difficulty target, kept for the levelgen log and seeded boards.
pub fn target(n: u32) -> f32 {
    let base = 21.0 + 30.0 * (1.0 - (-(n as f32) / 45.0).exp()) + n as f32 * 0.07;
    match beat(n) {
        Beat::Hard => base * 1.2,
        Beat::SuperHard => base * 1.35,
        Beat::Breather | Beat::Warmup => base * 0.85,
        Beat::Normal => base,
    }
}

fn params_for(n: u32, seed: u64) -> (GenParams, String) {
    let f = n as f32;
    let bt = beat(n);
    let (bw, bh, blen, blong, bcurl) = baseline(n);
    let size_k = match bt {
        Beat::Warmup => 0.9,
        Beat::Breather => 0.85,
        Beat::Hard => 1.08,
        Beat::SuperHard => 1.15,
        Beat::Normal => 1.0,
    };
    let picture = n >= 12 && n % 4 == 0 && bt != Beat::SuperHard && bt != Beat::Hard;
    let (mask, shape) = if picture {
        let s = &SHAPES[((n / 4) as usize) % SHAPES.len()];
        // Later pictures are drawn at double size so they keep up with the
        // growing boards.
        let rows = if n >= 120 { shapes::scale(s.rows, 2) } else { s.rows.iter().map(|r| r.to_string()).collect() };
        (rows, s.name.to_string())
    } else {
        let (w, h) = match n {
            1 => (3, 3),
            2 => (4, 4),
            3 => (4, 5),
            4 => (5, 5),
            _ => (
                ((bw * size_k).round() as usize).clamp(5, 26),
                ((bh * size_k).round() as usize).clamp(6, 36),
            ),
        };
        (shapes::rect(w, h), "rect".to_string())
    };
    let cells = mask.iter().map(|r| r.chars().filter(|&c| c == '#').count()).sum::<usize>();
    let est_arrows = (cells as f32 / (2.0 + blen * 0.25)).max(4.0) as usize;
    let hard = matches!(bt, Beat::Hard | Beat::SuperHard);
    let p = GenParams {
        mask,
        seed,
        noise: (0.25 + f * 0.02).min(1.4),
        blocker_bias: (0.15 + f * 0.012).min(0.9) + if hard { 0.05 } else { 0.0 },
        min_len: if n <= 2 { 1 } else { 2 },
        max_len: (blen.round() as usize + if bt == Beat::SuperHard { 4 } else { 0 }).max(2),
        long_share: (blong + if hard { 0.08 } else { 0.0 }).min(0.5),
        curl: bcurl,
        straight: 0.0,
        absorb: 0,
        chains: if n >= 10 { (if n % 2 == 0 { 1 } else { 0 }) + est_arrows / 60 } else { 0 },
        coins: if n >= 5 { 1 + (est_arrows / 40).min(4) } else { 0 },
        two_way: if n >= 15 { 1 + (est_arrows / 30).min(6) } else { 0 },
        locks: if n >= 35 { 1 + (est_arrows / 60).min(4) } else if n >= 30 && n % 2 == 1 { 1 } else { 0 },
    };
    (p, shape)
}

/// Highest acceptable casual-bot fail rate on the gentle beats; Hard and
/// Super hard boards are allowed to beat the casual bot.
pub fn max_fail(n: u32) -> f32 {
    match n {
        0..=14 => 0.0,
        15..=49 => 0.12,
        _ => 0.25,
    }
}

/// How hard a board plays, for picking between candidates of one level:
/// fewer free arrows, deeper "this before that" chains, tight waves.
pub(crate) fn hardness(l: &Level) -> f32 {
    let s = &l.stats;
    let free = s.initial_free as f32 / s.arrows.max(1) as f32;
    (1.0 - free) * 40.0 + s.depth as f32 * 2.0 + s.tight_steps * 15.0 + s.bot_fail * 20.0
}

pub fn make_level(n: u32) -> Level {
    let bt = beat(n);
    let k = match bt {
        Beat::Hard | Beat::SuperHard => CANDIDATES + 4,
        _ => CANDIDATES,
    };
    let mut cands: Vec<Level> = Vec::new();
    for c in 0..k {
        let seed = n as u64 * 1000 + c;
        let (p, shape) = params_for(n, seed);
        let mut l = generate(&p);
        l.shape = shape;
        cands.push(l);
    }
    // Gentle beats must stay kind to a casual player; peaks may not.
    let gentle = matches!(bt, Beat::Warmup | Beat::Breather | Beat::Normal);
    if gentle {
        let ok: Vec<Level> = cands.iter().filter(|l| l.stats.bot_fail <= max_fail(n)).cloned().collect();
        if !ok.is_empty() {
            cands = ok;
        }
    }
    cands.sort_by(|a, b| hardness(a).partial_cmp(&hardness(b)).unwrap_or(std::cmp::Ordering::Equal).then(a.seed.cmp(&b.seed)));
    let pos = (n - 1) % 10 + 1;
    let rank: f32 = match bt {
        Beat::Warmup | Beat::Breather => 0.0,
        Beat::Hard | Beat::SuperHard => 1.0,
        // Rise through the cycle: 2,3,4 then 7,8,9 climb from the middle.
        Beat::Normal => 0.35 + 0.1 * ((pos as f32 - 1.0) % 5.0),
    };
    let idx = ((cands.len() - 1) as f32 * rank.clamp(0.0, 1.0)).round() as usize;
    let mut l = cands.swap_remove(idx);
    l.id = n;
    let album = ALBUMS[((n - 1) / ALBUM_SIZE) as usize % ALBUMS.len()];
    l.name = if l.shape != "rect" {
        let title = shapes::by_name(&l.shape).map(|s| s.title).unwrap_or("Picture");
        format!("{album} · {title}")
    } else {
        format!("{album} {}", (n - 1) % ALBUM_SIZE + 1)
    };
    l.tags = crate::difficulty::tags(&l);
    match bt {
        Beat::Hard => l.tags.push("hard".into()),
        Beat::SuperHard => l.tags.push("super_hard".into()),
        _ => {}
    }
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
    fn sawtooth_beats_and_tags() {
        assert_eq!(beat(5), Beat::Normal);
        assert_eq!(beat(15), Beat::Hard);
        assert_eq!(beat(16), Beat::Breather);
        assert_eq!(beat(20), Beat::Hard);
        assert_eq!(beat(30), Beat::SuperHard);
        assert!(make_level(45).tags.contains(&"hard".to_string()));
        assert!(make_level(60).tags.contains(&"super_hard".to_string()));
        // Boards grow and snakes get longer along the path.
        let early = make_level(42);
        let late = make_level(242);
        assert!(late.width * late.height > 2 * early.width * early.height);
        let longest = late.arrows.iter().map(|a| a.cells.len()).max().unwrap();
        assert!(longest >= 16, "longest snake {longest}");
        assert!(solve(&late).is_some());
    }

    #[test]
    fn pack_levels_are_solvable_and_reproducible() {
        for n in 1..=40 {
            let l = make_level(n);
            assert!(solve(&l).is_some(), "level {n}");
            assert_eq!(l, make_level(n));
        }
    }
}
