//! Unit tests for the puzzle core's public API: move rules, solver, generator,
//! level pack, free-run boards and Infinite refills, shapes, rng and the GIF
//! encoder. Run: cargo test -p arrow_core --release

use arrow_core::custom::{self, CustomParams, PlayState};
use arrow_core::generator::{generate, GenParams};
use arrow_core::gif::GifEncoder;
use arrow_core::pack::{self, Beat};
use arrow_core::rng::Rng;
use arrow_core::shapes::{self, SHAPES};
use arrow_core::solver::{self, Board, TapResult};
use arrow_core::{bots, difficulty, Arrow, Dir, Kind, Level};
use std::collections::HashSet;

fn arrow(cells: &[[i32; 2]], dir: Dir) -> Arrow {
    Arrow { cells: cells.to_vec(), dir, kind: Kind::Normal, two_way: false, key: None }
}

fn level(w: i32, h: i32, arrows: Vec<Arrow>) -> Level {
    Level {
        id: 1,
        name: "t".into(),
        shape: "rect".into(),
        seed: 0,
        width: w,
        height: h,
        mask: shapes::rect(w as usize, h as usize),
        arrows,
        difficulty: 0.0,
        stats: Default::default(),
        tags: Vec::new(),
    }
}

/// Every rule a well-formed level must keep.
fn assert_well_formed(l: &Level, what: &str) {
    let mut used = HashSet::new();
    let mask: Vec<Vec<char>> = l.mask.iter().map(|r| r.chars().collect()).collect();
    for (i, a) in l.arrows.iter().enumerate() {
        assert!(!a.cells.is_empty(), "{what}: arrow {i} has no cells");
        for (k, c) in a.cells.iter().enumerate() {
            assert!(l.in_bounds(c[0], c[1]), "{what}: arrow {i} cell {c:?} out of bounds");
            if !mask.is_empty() {
                let ch = mask.get(c[1] as usize).and_then(|r| r.get(c[0] as usize)).copied().unwrap_or('.');
                assert_eq!(ch, '#', "{what}: arrow {i} cell {c:?} outside the picture");
            }
            assert!(used.insert(*c), "{what}: cell {c:?} used twice");
            if k > 0 {
                let p = a.cells[k - 1];
                assert_eq!((p[0] - c[0]).abs() + (p[1] - c[1]).abs(), 1, "{what}: arrow {i} body not connected at {k}");
            }
        }
        // The head never points back into its own body.
        if a.cells.len() >= 2 {
            let h = a.head();
            let (dx, dy) = a.dir.delta();
            let next = [h[0] + dx, h[1] + dy];
            assert_ne!(next, a.cells[a.cells.len() - 2], "{what}: arrow {i} points into its own neck");
        }
        if let Some(k) = a.key {
            assert!(k < l.arrows.len() && k != i, "{what}: arrow {i} has a bad key {k}");
        }
    }
    assert!(solver::solve(l).is_some(), "{what}: not solvable");
}

// ------------------------------------------------------------------ basics

#[test]
fn dir_deltas_and_indexes() {
    let d: Vec<(i32, i32)> = Dir::ALL.iter().map(|d| d.delta()).collect();
    assert_eq!(d, vec![(0, -1), (1, 0), (0, 1), (-1, 0)]);
    for (i, x) in Dir::ALL.iter().enumerate() {
        assert_eq!(x.index(), i);
    }
}

#[test]
fn head_and_tail_direction() {
    let a = arrow(&[[0, 0], [1, 0], [2, 0]], Dir::Right);
    assert_eq!(a.head(), [2, 0]);
    assert_eq!(a.tail_dir(), Some(Dir::Left));
    let b = arrow(&[[3, 3], [3, 2]], Dir::Up);
    assert_eq!(b.tail_dir(), Some(Dir::Down));
    assert_eq!(arrow(&[[1, 1]], Dir::Up).tail_dir(), None);
}

#[test]
fn rng_is_deterministic_and_in_range() {
    let mut a = Rng::new(42);
    let mut b = Rng::new(42);
    for _ in 0..200 {
        assert_eq!(a.next_u64(), b.next_u64());
    }
    let mut r = Rng::new(7);
    for _ in 0..1000 {
        let v = r.range(3, 9);
        assert!((3..=9).contains(&v), "range is inclusive, got {v}");
        let f = r.f32();
        assert!((0.0..1.0).contains(&f));
    }
    let mut v: Vec<u32> = (0..50).collect();
    r.shuffle(&mut v);
    let mut s = v.clone();
    s.sort();
    assert_eq!(s, (0..50).collect::<Vec<u32>>(), "shuffle lost items");
}

// ------------------------------------------------------------------ move rules

#[test]
fn free_arrow_escapes_and_blocked_arrow_bounces() {
    // A points right into B; B points up and is free.
    let l = level(4, 3, vec![arrow(&[[0, 1], [1, 1]], Dir::Right), arrow(&[[3, 2], [3, 1]], Dir::Up)]);
    let mut b = Board::new(&l);
    assert!(!b.is_free(0));
    assert!(b.is_free(1));
    assert_eq!(b.blocker(0), Some((1, 1)));
    assert_eq!(b.tap(0), TapResult::Blocked { blocker: 1, distance: 1 });
    assert_eq!(b.remaining, 2, "a blocked tap removes nothing");
    assert_eq!(b.tap(1), TapResult::Escaped(vec![1]));
    assert!(b.is_free(0), "removing the blocker frees the arrow behind it");
    assert_eq!(b.tap(0), TapResult::Escaped(vec![0]));
    assert_eq!(b.tap(0), TapResult::Gone);
    assert_eq!(b.remaining, 0);
}

#[test]
fn locked_arrow_waits_for_its_key() {
    let mut lock = arrow(&[[0, 0]], Dir::Up);
    lock.key = Some(1);
    let l = level(3, 3, vec![lock, arrow(&[[2, 2]], Dir::Down)]);
    let mut b = Board::new(&l);
    assert!(b.is_locked(0));
    assert!(!b.is_free(0), "a locked arrow is never free");
    assert_eq!(b.tap(0), TapResult::Locked);
    assert_eq!(b.tap(1), TapResult::Escaped(vec![1]));
    assert!(!b.is_locked(0));
    assert_eq!(b.tap(0), TapResult::Escaped(vec![0]));
}

#[test]
fn chain_takes_touching_arrows_along() {
    let mut chain = arrow(&[[1, 0]], Dir::Up);
    chain.kind = Kind::Chain;
    // Two neighbours touch the chain arrow; a far one doesn't.
    let l = level(4, 4, vec![chain, arrow(&[[0, 0]], Dir::Down), arrow(&[[1, 1]], Dir::Down), arrow(&[[3, 3]], Dir::Right)]);
    let mut b = Board::new(&l);
    match b.tap(0) {
        TapResult::Escaped(gone) => {
            assert_eq!(gone[0], 0, "the tapped arrow comes first");
            let rest: HashSet<usize> = gone[1..].iter().copied().collect();
            assert_eq!(rest, [1, 2].into_iter().collect());
        }
        r => panic!("chain arrow did not escape: {r:?}"),
    }
    assert_eq!(b.remaining, 1);
}

#[test]
fn two_way_arrow_can_leave_tail_first() {
    // Head points right into a wall arrow; the tail end is open to the left.
    let mut tw = arrow(&[[1, 1], [2, 1]], Dir::Right);
    tw.two_way = true;
    let l = level(5, 3, vec![tw, arrow(&[[4, 1]], Dir::Down), arrow(&[[4, 0]], Dir::Down)]);
    let b = Board::new(&l);
    assert!(b.blocker(0).is_some());
    assert!(b.tail_blocker(0).is_none());
    assert!(b.is_free(0), "a two-way arrow is free when either end is clear");
}

#[test]
fn facing_arrows_are_a_deadlock() {
    let a = arrow(&[[0, 0], [1, 0]], Dir::Right);
    let b = arrow(&[[3, 0], [2, 0]], Dir::Left);
    let l = level(4, 1, vec![a.clone(), b.clone()]);
    assert!(solver::solve(&l).is_none());
    assert!(solver::waves(&l).is_none());
    assert!(!solver::arrangement_solvable(4, 1, &[a, b]));
}

#[test]
fn hint_is_always_a_free_arrow_until_solved() {
    for seed in 1..15u64 {
        let l = generate(&GenParams { seed, ..Default::default() });
        let mut b = Board::new(&l);
        let mut guard = 0;
        while b.remaining > 0 {
            guard += 1;
            assert!(guard < 500);
            let h = b.best_hint().expect("a solvable board always has a hint");
            assert!(b.is_free(h), "hint {h} is not free (seed {seed})");
            assert!(matches!(b.tap(h), TapResult::Escaped(_)));
        }
        assert!(b.best_hint().is_none());
    }
}

#[test]
fn waves_agree_with_solve() {
    for seed in 1..20u64 {
        let l = generate(&GenParams { seed, max_len: 6, ..Default::default() });
        let order = solver::solve(&l).expect("solvable");
        assert_eq!(order.len(), l.arrows.len());
        let w = solver::waves(&l).expect("waves");
        assert!(w.iter().all(|&x| x != usize::MAX), "every arrow gets a wave");
        // An arrow in wave 0 must be free on the full board.
        let b = Board::new(&l);
        for (i, &x) in w.iter().enumerate() {
            if x == 0 {
                assert!(b.is_free(i));
            }
        }
    }
}

// ------------------------------------------------------------------ generator

#[test]
fn generated_boards_are_well_formed_on_every_shape() {
    for (si, s) in SHAPES.iter().enumerate() {
        for seed in 0..3u64 {
            let p = GenParams {
                mask: s.rows.iter().map(|r| r.to_string()).collect(),
                seed: seed * 31 + si as u64,
                chains: 1,
                coins: 1,
                two_way: 1,
                locks: 1,
                max_len: 7,
                long_share: 0.4,
                curl: 0.5,
                ..Default::default()
            };
            let l = generate(&p);
            assert_well_formed(&l, &format!("shape {} seed {}", s.name, p.seed));
            assert!(!l.arrows.is_empty());
        }
    }
}

#[test]
fn generator_is_deterministic() {
    let p = GenParams { seed: 99, max_len: 8, long_share: 0.5, curl: 0.4, ..Default::default() };
    assert_eq!(generate(&p), generate(&p));
}

#[test]
fn shapes_are_rectangular_and_findable() {
    for s in SHAPES {
        let w = s.rows[0].chars().count();
        assert!(s.rows.iter().all(|r| r.chars().count() == w), "{}: ragged rows", s.name);
        assert!(s.rows.iter().any(|r| r.contains('#')), "{}: empty", s.name);
        assert_eq!(shapes::by_name(s.name).map(|x| x.title), Some(s.title));
    }
    assert!(shapes::by_name("no-such-shape").is_none());
    assert_eq!(shapes::rect(3, 2), vec!["###".to_string(), "###".to_string()]);
    assert_eq!(shapes::scale(&["#."], 2), vec!["##..".to_string(), "##..".to_string()]);
}

// ------------------------------------------------------------------ level pack

#[test]
fn pack_levels_are_deterministic_and_solvable() {
    for n in [1u32, 2, 5, 10, 15, 20, 30, 41, 60] {
        let a = pack::make_level(n);
        let b = pack::make_level(n);
        assert_eq!(a, b, "level {n} is not deterministic");
        assert_eq!(a.id, n);
        assert_well_formed(&a, &format!("level {n}"));
    }
}

#[test]
fn beat_cycle() {
    assert_eq!(pack::beat(1), Beat::Warmup);
    assert_eq!(pack::beat(11), Beat::Warmup);
    assert_eq!(pack::beat(15), Beat::Hard);
    assert_eq!(pack::beat(16), Beat::Breather);
    assert_eq!(pack::beat(30), Beat::SuperHard);
    // The early game has no peaks.
    for n in 1..15 {
        assert!(!matches!(pack::beat(n), Beat::Hard | Beat::SuperHard), "level {n} is a peak too early");
    }
}

#[test]
fn hard_and_super_hard_levels_are_tagged() {
    for n in [15u32, 25, 30, 40] {
        let l = pack::make_level(n);
        let want = match pack::beat(n) {
            Beat::Hard => Some("hard"),
            Beat::SuperHard => Some("super_hard"),
            _ => None,
        };
        if let Some(t) = want {
            assert!(l.tags.iter().any(|x| x == t), "level {n} missing tag {t}: {:?}", l.tags);
        }
    }
}

#[test]
fn seeded_boards_for_daily_and_challenges() {
    for seed in [1u64, 20261208, 424242, 999999] {
        let a = pack::make_seeded(seed, "Daily");
        assert_eq!(a, pack::make_seeded(seed, "Daily"), "same code must give the same board");
        assert_eq!(a.name, "Daily");
        assert_well_formed(&a, &format!("seeded {seed}"));
    }
    assert_ne!(pack::make_seeded(1, "x").arrows, pack::make_seeded(2, "x").arrows);
}

#[test]
fn shipped_level_pack_is_valid() {
    let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../game/levels/levels.json");
    let text = std::fs::read_to_string(path).expect("game/levels/levels.json");
    let v: serde_json::Value = serde_json::from_str(&text).expect("valid JSON");
    let arr = v.as_array().or_else(|| v.get("levels").and_then(|x| x.as_array())).expect("a list of levels");
    assert!(arr.len() >= 300, "pack has {} levels", arr.len());
    for (i, lv) in arr.iter().enumerate() {
        let l: Level = serde_json::from_value(lv.clone()).unwrap_or_else(|e| panic!("level {}: {e}", i + 1));
        assert_well_formed(&l, &format!("levels.json #{}", i + 1));
    }
}

#[test]
fn level_json_round_trip() {
    let l = pack::make_level(17);
    let s = serde_json::to_string(&l).unwrap();
    let back: Level = serde_json::from_str(&s).unwrap();
    assert_eq!(l, back);
}

// ------------------------------------------------------------------ free run

#[test]
fn custom_params_are_clamped() {
    let p = CustomParams { width: 1, height: 999, min_len: 0, max_len: 99, arrows: 9999, difficulty: 9, ..Default::default() }.sanitized();
    assert!(p.width >= 3 && p.height <= 40, "{p:?}");
    assert!(p.min_len >= 1 && p.max_len <= 12 && p.max_len >= p.min_len);
    assert!(p.difficulty <= 3);
    assert!(p.arrows <= custom::max_arrows(p.width, p.height));
    // Defaults from an empty JSON object.
    let d: CustomParams = serde_json::from_str("{}").unwrap();
    assert_eq!(d, CustomParams::default());
}

#[test]
fn free_run_boards_for_every_difficulty_and_option() {
    for difficulty in 0..=3u8 {
        for (w, h) in [(5, 5), (8, 10), (12, 12)] {
            let p = CustomParams {
                width: w,
                height: h,
                arrows: custom::max_arrows(w, h) / 2 + 2,
                difficulty,
                two_way: true,
                chain: true,
                coin: true,
                lock: true,
                seed: 7 + difficulty as u64,
                ..Default::default()
            };
            let l = custom::make_board(&p);
            assert_well_formed(&l, &format!("free run d{difficulty} {w}x{h}"));
            assert!(l.arrows.len() >= 2);
        }
    }
}

/// Infinite: clear an arrow, add a new one, many times. The board must stay
/// solvable and never run out of arrows that can leave (a stranded board
/// looks "stuck" to the player).
#[test]
fn infinite_refills_never_strand_the_player() {
    for difficulty in 0..=3u8 {
        let params = CustomParams { width: 7, height: 9, arrows: 14, difficulty, seed: 11, ..Default::default() };
        let start = custom::make_board(&params);
        let mut arrows = start.arrows.clone();
        let mut removed = vec![false; arrows.len()];
        for step in 0..120u64 {
            let lv = Level { arrows: arrows.clone(), ..start.clone() };
            let mut b = Board::new(&lv);
            for (i, &r) in removed.iter().enumerate() {
                if r {
                    b.remove(i);
                }
            }
            let hint = b.best_hint();
            assert!(hint.is_some(), "difficulty {difficulty}: stranded after {step} clears");
            let h = hint.unwrap();
            if let TapResult::Escaped(gone) = b.tap(h) {
                for g in gone {
                    removed[g] = true;
                }
            }
            let st = PlayState {
                width: start.width,
                height: start.height,
                mask: start.mask.clone(),
                arrows: arrows.clone(),
                removed: removed.clone(),
                params: params.clone(),
                seed: 1000 + step,
                count: 1,
            };
            let add = custom::refill(&st);
            // New arrows never overlap arrows still on the board.
            let mut taken = HashSet::new();
            for (i, a) in arrows.iter().enumerate() {
                if !removed[i] {
                    taken.extend(a.cells.iter().copied());
                }
            }
            for a in &add {
                for c in &a.cells {
                    assert!(!taken.contains(c), "difficulty {difficulty}: refill overlaps at {c:?}");
                    assert!(start.in_bounds(c[0], c[1]));
                }
                if let Some(k) = a.key {
                    assert!(k < arrows.len() + add.len());
                }
            }
            arrows.extend(add.iter().cloned());
            removed.resize(arrows.len(), false);
            // What is left on the board can still be cleared.
            let left: Vec<Arrow> = arrows.iter().enumerate().filter(|(i, _)| !removed[*i]).map(|(_, a)| {
                let mut a = a.clone();
                a.key = None; // keys index the full list; check geometry only
                a
            }).collect();
            assert!(solver::arrangement_solvable(start.width, start.height, &left),
                "difficulty {difficulty}: board not clearable after {step} refills");
        }
    }
}

// ------------------------------------------------------------------ difficulty, bots

#[test]
fn difficulty_stats_and_turns() {
    assert_eq!(difficulty::turns(&[[0, 0], [1, 0], [2, 0]]), 0);
    assert_eq!(difficulty::turns(&[[0, 0], [1, 0], [1, 1]]), 1);
    let l = pack::make_level(25);
    let s = difficulty::stats(&l, l.arrows.iter().map(|a| a.cells.len()).sum());
    assert_eq!(s.arrows, l.arrows.len());
    assert!(s.initial_free >= 1 && s.initial_free <= s.arrows);
    assert!(difficulty::score(&s).is_finite());
}

#[test]
fn bots_are_deterministic_and_skill_helps() {
    let l = pack::make_level(40);
    let a = bots::simulate(&l, 0.5, 30, 3);
    let b = bots::simulate(&l, 0.5, 30, 3);
    assert_eq!(a.hearts, b.hearts);
    assert!((0.0..=3.0).contains(&a.hearts));
    assert!((0.0..=1.0).contains(&a.fail_rate));
    let pro = bots::simulate(&l, 1.0, 30, 3);
    assert!(pro.hearts <= a.hearts + 1e-6, "a perfect bot should not lose more hearts");
}

// ------------------------------------------------------------------ gif

#[test]
fn gif_has_header_frames_and_trailer() {
    let (w, h) = (16usize, 12usize);
    let mut g = GifEncoder::new(w, h);
    for k in 0..3u8 {
        let mut rgba = vec![0u8; w * h * 4];
        for (i, px) in rgba.chunks_mut(4).enumerate() {
            px.copy_from_slice(&[(i as u8).wrapping_mul(7), k * 60, 200, 255]);
        }
        g.add_frame(&rgba, 10.0);
    }
    assert_eq!(g.frame_count(), 3);
    let bytes = g.finish();
    assert_eq!(&bytes[..6], b"GIF89a");
    assert_eq!(u16::from_le_bytes([bytes[6], bytes[7]]) as usize, w);
    assert_eq!(u16::from_le_bytes([bytes[8], bytes[9]]) as usize, h);
    assert_eq!(*bytes.last().unwrap(), 0x3B, "GIF trailer");
}
