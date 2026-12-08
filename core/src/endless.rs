//! The endless path: level 301 onward, built by rules instead of a fixed list.
//!
//! Levels 1-300 are frozen (`pack::make_level`, shipped as levels.json) so no
//! player's board ever changes. From 301 every level comes from
//! `make_endless(n, version)`, which is pure: the same `n` and rules
//! `version` give the same board on every phone, the web and the server.
//!
//! A level is made in three layers:
//!
//! 1. **Plan** (cheap, no board yet): beat in the 10-level sawtooth, album
//!    and its featured piece, board size class and aspect, shape (plain,
//!    hand-drawn picture, mirrored picture or a generated outline) and a
//!    pattern recipe. Plans are made level by level with a novelty check
//!    against the last 30 plans, so boards never look like a recent one.
//! 2. **Knobs**: the plan plus a rising intensity `I(n)` (soft-capped, never
//!    reaches 1) set the generator parameters. Board size is capped for phone
//!    readability; past the cap difficulty grows through longer snakes, fewer
//!    free arrows, more special pieces and harder recipes.
//! 3. **Gates**: candidates are generated from derived seeds and must pass
//!    solvable, free-at-start band for the beat, and the recipe's signature.
//!    The keeper is picked by rank in the beat (easy end for breathers, hard
//!    end for peaks). If no candidate passes, more seeds are tried, then the
//!    closest one is kept.
//!
//! Changing any rule here means bumping `ENGINE_VERSION`: the game stores
//! from which level each version applies, so boards a player has already
//! seen keep their old rules.

use std::cell::RefCell;
use std::collections::VecDeque;

use crate::difficulty;
use crate::generator::{generate_unscored, score_with_bots, GenParams};
use crate::outlines;
use crate::pack::{beat, Beat, ALBUMS, ALBUM_SIZE, MAIN_LEVELS};
use crate::rng::Rng;
use crate::shapes::{self, SHAPES};
use crate::solver::{solve, Board};
use crate::Level;

/// Current rules. Bump on any change that alters boards.
pub const ENGINE_VERSION: u32 = 1;
pub const FIRST_ENDLESS: u32 = MAIN_LEVELS + 1;

/// Album names after the first 15 (which belong to levels 1-300). After all
/// of them, the list repeats with a season: "Meadow · Spring".
pub const MORE_ALBUMS: &[&str] = &[
    "Riverbank", "Bamboo Grove", "Coral Reef", "Oasis", "Waterfall",
    "Rose Garden", "Vineyard", "Lantern Street", "Windmill", "Pine Forest",
    "Glacier", "Volcano", "Palm Grove", "Spice Road", "Castle",
    "Library", "Rooftops", "Railway", "Fountain", "Cherry Hill",
    "Sunflower Field", "Lotus Pond", "Mountain Pass", "Seashell Bay", "Aurora",
    "Moon Garden", "Clock Tower", "Kite Festival", "Dunes", "Rainforest",
    "Harvest", "Fireflies", "Rainbow", "Island", "Desert Rose",
];
pub const SEASONS: &[&str] = &["", "Spring", "Summer", "Autumn", "Winter", "Dawn", "Dusk", "Starlight"];

/// Album title for album index `a` (0-based, 20 levels each).
pub fn album_name(a: u32) -> String {
    let a = a as usize;
    if a < ALBUMS.len() {
        return ALBUMS[a].to_string();
    }
    let names = ALBUMS.len() + MORE_ALBUMS.len();
    let i = a % names;
    let base = if i < ALBUMS.len() { ALBUMS[i] } else { MORE_ALBUMS[i - ALBUMS.len()] };
    // The first round of names past level 300 starts at MORE_ALBUMS[0], so
    // the season changes every time the whole list has gone by.
    let season = SEASONS[(a / names) % SEASONS.len()];
    if season.is_empty() {
        base.to_string()
    } else {
        format!("{base} · {season}")
    }
}

/// Rising intensity, 0 at level 300, 0.5 at level 900, 0.75 at 2100; it
/// never reaches 1, so difficulty keeps rising ever more slowly.
pub fn intensity(n: u32) -> f32 {
    let x = n.saturating_sub(MAIN_LEVELS) as f32;
    x / (x + 600.0)
}

// ------------------------------------------------------------------ plan

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Recipe {
    /// Room to breathe: fewer blockers.
    Open,
    /// Long bodies that coil into hooks and spirals.
    Coil,
    /// Straight lines, no bends: a pure reading test.
    Straight,
    /// Long bent snakes that hug each other: read the order carefully.
    Weave,
    /// A few very long snakes that block lots of others.
    Serpent,
    /// Very few free arrows at a time.
    Bottleneck,
    /// Peel the board layer by layer: long "this before that" chains.
    Layers,
}

impl Recipe {
    pub const ALL: [Recipe; 7] =
        [Recipe::Open, Recipe::Coil, Recipe::Straight, Recipe::Weave, Recipe::Serpent, Recipe::Bottleneck, Recipe::Layers];

    pub fn tag(self) -> &'static str {
        match self {
            Recipe::Open => "open",
            Recipe::Coil => "coil",
            Recipe::Straight => "straight",
            Recipe::Weave => "weave",
            Recipe::Serpent => "serpent",
            Recipe::Bottleneck => "bottleneck",
            Recipe::Layers => "layers",
        }
    }

    /// Which recipes fit which beat: no traps on rest levels.
    fn allowed(self, b: Beat) -> bool {
        match b {
            Beat::Warmup | Beat::Breather => matches!(self, Recipe::Open | Recipe::Coil | Recipe::Straight),
            Beat::Normal => self != Recipe::Open,
            Beat::Hard | Beat::SuperHard => matches!(self, Recipe::Coil | Recipe::Weave | Recipe::Serpent | Recipe::Bottleneck | Recipe::Layers),
        }
    }
}

/// The special piece an album leans on. New mechanics join this list with
/// the rules version that introduced them, so older versions never see them.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Feature {
    TwoWay,
    Locks,
    Chains,
    Coins,
    LongSnakes,
}

/// (feature, first rules version that may use it).
pub const MECHANICS: &[(Feature, u32)] = &[
    (Feature::TwoWay, 1),
    (Feature::Locks, 1),
    (Feature::Chains, 1),
    (Feature::Coins, 1),
    (Feature::LongSnakes, 1),
];

#[derive(Clone, Debug, PartialEq)]
pub enum ShapePlan {
    Rect,
    /// Index into SHAPES, mirrored or not.
    Picture(usize, bool),
    /// Outline family index into outlines::FAMILIES.
    Outline(usize),
}

#[derive(Clone, Debug, PartialEq)]
pub struct Plan {
    pub n: u32,
    pub beat: Beat,
    pub album: u32,
    pub feature: Feature,
    /// 0 small .. 3 extra large.
    pub size: u8,
    /// 0 squarer .. 3 tallest.
    pub aspect: u8,
    pub shape: ShapePlan,
    pub recipe: Recipe,
    /// Seed for this plan's sizes and outline.
    pub seed: u64,
}

impl Plan {
    fn shape_key(&self) -> String {
        match &self.shape {
            ShapePlan::Rect => "rect".into(),
            ShapePlan::Picture(i, m) => format!("pic:{}:{}", SHAPES[*i].name, m),
            ShapePlan::Outline(f) => format!("out:{}", outlines::FAMILIES[*f]),
        }
    }
}

/// Everything needed to plan the next level: a window of recent plans and
/// the decks being dealt from.
#[derive(Clone)]
struct State {
    next: u32,
    recent: VecDeque<Plan>,
    pictures: Vec<(usize, bool)>,
    recent_pictures: VecDeque<(usize, bool)>,
    pic_rounds: u32,
    features: Vec<Feature>,
    feature: Feature,
}

const WINDOW: usize = 30;

pub fn mix(parts: &[u64]) -> u64 {
    let mut h: u64 = 0x5EED_B100_A77E_0001;
    for &p in parts {
        h = Rng::new(h ^ p.wrapping_mul(0x9E37_79B9_7F4A_7C15)).next_u64();
    }
    h
}

fn pick<T: Copy>(rng: &mut Rng, items: &[(T, u32)]) -> T {
    let total: u32 = items.iter().map(|x| x.1).sum();
    let mut r = rng.range(0, total.max(1) as usize - 1) as u32;
    for &(v, w) in items {
        if r < w {
            return v;
        }
        r -= w;
    }
    items[items.len() - 1].0
}

impl State {
    fn new() -> Self {
        State {
            next: FIRST_ENDLESS,
            recent: VecDeque::new(),
            pictures: Vec::new(),
            recent_pictures: VecDeque::new(),
            pic_rounds: 0,
            features: Vec::new(),
            feature: Feature::TwoWay,
        }
    }

    fn deal_picture(&mut self, v: u32, n: u32) -> (usize, bool) {
        if self.pictures.is_empty() {
            // A fresh shuffled deck of every picture, facing the other way
            // than last round. Pictures seen in the last 8 picture boards go
            // to the bottom, so no picture comes back within 8.
            let mirror = self.pic_rounds % 2 == 1;
            self.pic_rounds += 1;
            let mut deck: Vec<(usize, bool)> = (0..SHAPES.len()).map(|i| (i, mirror)).collect();
            Rng::new(mix(&[v as u64, n as u64, 0x51C])).shuffle(&mut deck);
            let (recent, fresh): (Vec<_>, Vec<_>) =
                deck.into_iter().partition(|c| self.recent_pictures.iter().any(|r| r.0 == c.0));
            // Deck pops from the end: fresh cards last so they come first.
            self.pictures = recent.into_iter().chain(fresh).collect();
        }
        let c = self.pictures.pop().unwrap();
        self.recent_pictures.push_back(c);
        if self.recent_pictures.len() > 8 {
            self.recent_pictures.pop_front();
        }
        c
    }

    fn deal_feature(&mut self, v: u32, n: u32) -> Feature {
        if self.features.is_empty() {
            let mut deck: Vec<Feature> = MECHANICS.iter().filter(|m| m.1 <= v).map(|m| m.0).collect();
            Rng::new(mix(&[v as u64, n as u64, 0xFEA7])).shuffle(&mut deck);
            // Never the same featured piece in two albums in a row.
            if deck.len() > 1 && *deck.last().unwrap() == self.feature {
                let last = deck.len() - 1;
                deck.swap(0, last);
            }
            self.features = deck;
        }
        self.features.pop().unwrap()
    }

    /// How many variety rules a candidate plan breaks (0 = fully fresh).
    fn violations(&self, p: &Plan) -> u32 {
        let mut v = 0;
        let key = p.shape_key();
        if self.recent.iter().any(|q| q.shape_key() == key && q.size == p.size && q.aspect == p.aspect && q.recipe == p.recipe) {
            v += 3;
        }
        if let Some(last) = self.recent.back() {
            if last.recipe == p.recipe {
                v += 2;
            }
            if last.size == p.size && last.aspect == p.aspect && std::mem::discriminant(&last.shape) == std::mem::discriminant(&p.shape) {
                v += 1;
            }
        }
        if self.recent.iter().rev().take(10).filter(|q| q.recipe == p.recipe).count() >= 3 {
            v += 1;
        }
        if let ShapePlan::Outline(f) = p.shape {
            let last_outlines = self.recent.iter().rev().filter(|q| matches!(q.shape, ShapePlan::Outline(_))).take(4);
            if last_outlines.into_iter().any(|q| q.shape == ShapePlan::Outline(f)) {
                v += 2;
            }
        }
        v
    }

    fn step(&mut self, v: u32) -> Plan {
        let n = self.next;
        self.next += 1;
        let b = beat(n);
        let album = (n - 1) / ALBUM_SIZE;
        let p20 = (n - 1) % ALBUM_SIZE + 1;
        if p20 == 1 || self.features.is_empty() && self.recent.is_empty() {
            self.feature = self.deal_feature(v, n);
        }
        let slot = match p20 {
            4 | 12 => 1u8, // hand-drawn picture
            8 | 16 => 2,   // generated outline
            _ => 0,
        };
        let picture = if slot == 1 { Some(self.deal_picture(v, n)) } else { None };
        let i = intensity(n);
        let mut best: Option<(u32, Plan)> = None;
        for attempt in 0..12u64 {
            let mut rng = Rng::new(mix(&[v as u64, n as u64, attempt]));
            let big = (i * 20.0) as u32;
            let size = match b {
                Beat::Warmup => pick(&mut rng, &[(0u8, 50), (1, 50)]),
                Beat::Breather => pick(&mut rng, &[(0u8, 60), (1, 40)]),
                Beat::Normal => pick(&mut rng, &[(0u8, 10), (1, 45 - big), (2, 45 + big)]),
                Beat::Hard => pick(&mut rng, &[(2u8, 70 - big), (3, 30 + big)]),
                Beat::SuperHard => pick(&mut rng, &[(2u8, 30), (3, 70)]),
            };
            let aspect = rng.range(0, 3) as u8;
            let shape = match (slot, picture) {
                (1, Some((s, m))) => ShapePlan::Picture(s, m),
                (2, _) => ShapePlan::Outline(rng.range(0, outlines::FAMILIES.len() - 1)),
                _ => {
                    let outline_w = match b {
                        Beat::Warmup => 60,
                        Beat::Breather => 70,
                        Beat::Normal => 35,
                        Beat::Hard => 20,
                        Beat::SuperHard => 15,
                    };
                    if rng.range(0, 99) < outline_w {
                        ShapePlan::Outline(rng.range(0, outlines::FAMILIES.len() - 1))
                    } else {
                        ShapePlan::Rect
                    }
                }
            };
            let allowed: Vec<Recipe> = Recipe::ALL.iter().copied().filter(|r| r.allowed(b)).collect();
            let recipe = allowed[rng.range(0, allowed.len() - 1)];
            let plan = Plan { n, beat: b, album, feature: self.feature, size, aspect, shape, recipe, seed: rng.next_u64() };
            let bad = self.violations(&plan);
            if best.as_ref().map_or(true, |(bv, _)| bad < *bv) {
                best = Some((bad, plan));
            }
            if bad == 0 {
                break;
            }
        }
        let plan = best.unwrap().1;
        self.recent.push_back(plan.clone());
        if self.recent.len() > WINDOW {
            self.recent.pop_front();
        }
        plan
    }
}

thread_local! {
    /// Plans are made in order, so keep the last state: asking for the next
    /// level costs one step instead of a replay from 301.
    static MEMO: RefCell<Option<(u32, State)>> = RefCell::new(None);
}

/// The plan for level `n` (n > 300) under rules `version`.
pub fn plan(n: u32, version: u32) -> Plan {
    assert!(n >= FIRST_ENDLESS, "levels up to {MAIN_LEVELS} are the fixed pack");
    MEMO.with(|m| {
        let mut m = m.borrow_mut();
        let mut st = match m.take() {
            Some((v, s)) if v == version && s.next <= n => s,
            _ => State::new(),
        };
        loop {
            // Keep a copy one step back so asking for the same level again
            // (retry, replay) doesn't start over from 301.
            let before = st.clone();
            let p = st.step(version);
            if p.n == n {
                *m = Some((version, before));
                return p;
            }
        }
    })
}

// ----------------------------------------------------------------- knobs

const SIZE_W: [(usize, usize); 4] = [(10, 13), (14, 17), (18, 21), (22, 24)];
const ASPECT: [f32; 4] = [1.15, 1.25, 1.35, 1.5];
/// Phone readability caps (same as the end of the fixed path).
pub const MAX_W: usize = 26;
pub const MAX_H: usize = 36;

fn mask_for(p: &Plan) -> (Vec<String>, String) {
    let mut rng = Rng::new(p.seed);
    let (lo, hi) = SIZE_W[p.size as usize];
    let w = rng.range(lo, hi);
    let h = ((w as f32 * ASPECT[p.aspect as usize]).round() as usize).min(MAX_H);
    match &p.shape {
        ShapePlan::Rect => (shapes::rect(w, h), "rect".into()),
        ShapePlan::Picture(i, m) => {
            let s = &SHAPES[*i];
            let rows = outlines::fit(s.rows, MAX_W, MAX_H);
            let rows = if *m { outlines::mirror(&rows) } else { rows };
            (rows, s.name.into())
        }
        ShapePlan::Outline(f) => (outlines::outline(outlines::FAMILIES[*f], p.seed, w, h), "outline".into()),
    }
}

/// The two main dials, kept apart on purpose:
/// - **length** 0..1: how long the snakes are. Boards are mostly long
///   snakes at every level; length alone doesn't make a board hard.
/// - **tangle** 0..1: how knotted the snakes are, which decides how easy
///   the free ones are to spot: bends and coils, how many arrows point
///   across the board, how mixed the removal order is.
/// A rest level is long but untangled; a peak is long and tangled.
pub fn dials(b: Beat, i: f32) -> (f32, f32) {
    match b {
        Beat::Warmup => (0.65, 0.25 + 0.1 * i),
        Beat::Breather => (0.65, 0.2 + 0.1 * i),
        Beat::Normal => (0.8, 0.5 + 0.2 * i),
        Beat::Hard => (0.9, 0.82 + 0.1 * i),
        Beat::SuperHard => (1.0, 0.92 + 0.08 * i),
    }
}

fn params(p: &Plan, mask: Vec<String>, seed: u64) -> GenParams {
    let i = intensity(p.n);
    let (mut length, mut tangle) = dials(p.beat, i);
    let h = mask.len();
    let w = mask.iter().map(|r| r.len()).max().unwrap_or(1);
    let cells = mask.iter().map(|r| r.chars().filter(|&c| c == '#').count()).sum::<usize>();
    let side_cap = (w + h) as f32 * 1.2;
    let mut straight = 0.0;
    match p.recipe {
        Recipe::Open => tangle -= 0.15,
        Recipe::Serpent => length = 1.0,
        Recipe::Weave | Recipe::Coil => tangle += 0.1,
        _ => {}
    }
    if p.feature == Feature::LongSnakes {
        length = (length + 0.15).min(1.0);
    }
    let tangle = tangle.clamp(0.0, 1.0);
    // Length dial.
    let mut max_len = (12.0 + 20.0 * length + 10.0 * i).min(side_cap);
    let mut long_share = 0.45 + 0.35 * length;
    // Tangle dial.
    let mut curl = 0.15 + 0.7 * tangle;
    let mut bias = 0.35 + 0.62 * tangle;
    let mut noise = 0.5 + 0.9 * tangle;
    if tangle < 0.5 {
        straight = (0.5 - tangle) * 1.2;
    }
    match p.recipe {
        Recipe::Coil => curl = 0.92,
        Recipe::Straight => {
            curl = 0.0;
            straight = 0.9;
        }
        Recipe::Serpent => max_len = max_len.max((w.max(h) as f32) * 1.5).min(side_cap + 8.0),
        Recipe::Bottleneck => {
            bias = 0.97;
            curl = curl.max(0.8);
        }
        Recipe::Layers => noise = 0.35,
        Recipe::Weave => curl = curl.max(0.75),
        Recipe::Open => {}
    }
    if p.beat == Beat::SuperHard {
        max_len += 4.0;
    }
    let est = (cells as f32 / (2.0 + max_len * 0.25)).max(4.0) as usize;
    // Special pieces: more with intensity, double for the album's featured
    // piece, half on rest levels.
    let gentle = matches!(p.beat, Beat::Warmup | Beat::Breather);
    let dens = 1.0 + i;
    let scale = |base: usize, f: Feature| -> usize {
        let mut x = base as f32 * dens;
        if p.feature == f {
            x = x * 2.0 + 1.0;
        }
        if gentle {
            x *= 0.5;
        }
        x.round() as usize
    };
    long_share = long_share.clamp(0.0, 0.85);
    GenParams {
        mask,
        seed,
        noise,
        blocker_bias: bias.clamp(0.0, 0.97),
        min_len: 3,
        max_len: (max_len.round() as usize).max(4),
        long_share,
        curl: curl.clamp(0.0, 1.0),
        straight,
        absorb: 3,
        chains: scale((p.n % 2) as usize + est / 60, Feature::Chains),
        coins: scale(1 + (est / 40).min(4), Feature::Coins),
        two_way: scale(1 + (est / 30).min(6), Feature::TwoWay),
        locks: scale(1 + (est / 60).min(4), Feature::Locks),
    }
}

/// Share of arrows with 3 cells or fewer (stubs).
pub fn short_share(l: &Level) -> f32 {
    l.arrows.iter().filter(|a| a.cells.len() <= 3).count() as f32 / l.arrows.len().max(1) as f32
}

/// Most stubs a board may have: boards read as long snakes.
pub const MAX_SHORT_SHARE: f32 = 0.3;

// ----------------------------------------------------------------- gates

/// Share of arrows free at the start that a beat allows: (min, max).
pub fn free_band(b: Beat, recipe: Recipe, i: f32) -> (f32, f32) {
    let (lo, hi): (f32, f32) = match b {
        Beat::Warmup => (0.15, 0.6),
        Beat::Breather => (0.18, 0.7),
        Beat::Normal => (0.05, 0.30 - 0.08 * i),
        Beat::Hard => (0.03, 0.14 - 0.03 * i),
        Beat::SuperHard => (0.02, 0.10 - 0.02 * i),
    };
    match recipe {
        Recipe::Bottleneck => (lo.min(0.02), hi.min(0.10)),
        Recipe::Open => (lo, (hi + 0.1).min(0.75)),
        // Long snakes free more of the board at once.
        Recipe::Serpent => (lo, hi + if hi < 0.2 { 0.10 } else { 0.06 }),
        Recipe::Layers => (lo, hi + 0.06),
        _ => (lo, hi),
    }
}

/// Arrows that look free but are blocked five or more cells down their path.
pub fn decoys(l: &Level) -> usize {
    let b = Board::new(l);
    (0..l.arrows.len()).filter(|&k| matches!(b.blocker(k), Some((_, gap)) if gap >= 5)).count()
}

/// Bends per cell of snake: low = straight bars, high = coils.
fn turns_per_cell(l: &Level) -> f32 {
    let t: usize = l.arrows.iter().map(|a| difficulty::turns(&a.cells)).sum();
    let c: usize = l.arrows.iter().map(|a| a.cells.len()).sum();
    t as f32 / c.max(1) as f32
}

/// Does the board show the recipe's pattern?
pub fn signature(l: &Level, r: Recipe) -> bool {
    let side = l.width.max(l.height) as usize;
    match r {
        Recipe::Open => true,
        Recipe::Coil => difficulty::tags(l).iter().any(|t| t == "spiral"),
        Recipe::Straight => turns_per_cell(l) <= 0.24,
        Recipe::Weave => difficulty::tags(l).iter().any(|t| t == "interlock"),
        Recipe::Serpent => l.arrows.iter().filter(|a| a.cells.len() >= side).count() >= 2,
        Recipe::Bottleneck => (l.stats.initial_free as f32) <= (l.stats.arrows as f32 * 0.10).max(3.0),
        Recipe::Layers => l.stats.depth as f32 >= (l.stats.arrows as f32).sqrt(),
    }
}

/// How far a candidate is from passing every gate (0 = passes).
fn gate_miss(l: &Level, p: &Plan) -> f32 {
    if l.arrows.len() < 6 || solve(l).is_none() {
        return 1000.0;
    }
    let mut miss = 0.0;
    let free = l.stats.initial_free as f32 / l.stats.arrows.max(1) as f32;
    let (lo, hi) = free_band(p.beat, p.recipe, intensity(p.n));
    if free < lo {
        miss += (lo - free) * 10.0;
    }
    if free > hi {
        miss += (free - hi) * 10.0;
    }
    if !signature(l, p.recipe) {
        miss += 1.0;
    }
    let short = short_share(l);
    if short > MAX_SHORT_SHARE {
        miss += (short - MAX_SHORT_SHARE) * 10.0;
    }
    miss
}

/// Hardness from structure only (no bots), for ranking candidates.
fn hardness(l: &Level) -> f32 {
    let s = &l.stats;
    let free = s.initial_free as f32 / s.arrows.max(1) as f32;
    (1.0 - free) * 40.0 + s.depth as f32 * 2.0 + s.tight_steps * 15.0
}

// ----------------------------------------------------------------- level

/// Level `n` (> 300) of the endless path under rules `version`.
pub fn make_endless(n: u32, version: u32) -> Level {
    build(n, version).0
}

/// The level, how many candidates were generated, and whether the keeper
/// passed every gate (false = closest fallback).
pub fn build(n: u32, version: u32) -> (Level, usize, bool) {
    let p = plan(n, version);
    let (mask, shape) = mask_for(&p);
    let per_round: u64 = match p.beat {
        Beat::Warmup | Beat::Breather => 4,
        Beat::Normal => 5,
        Beat::Hard | Beat::SuperHard => 7,
    };
    let mut passing: Vec<Level> = Vec::new();
    let mut closest: Option<(f32, Level)> = None;
    let mut tried = 0usize;
    for round in 0..3u64 {
        for k in 0..per_round {
            tried += 1;
            let seed = mix(&[version as u64, n as u64, 0xCA4D, round, k]);
            let l = generate_unscored(&params(&p, mask.clone(), seed));
            let miss = gate_miss(&l, &p);
            if miss == 0.0 {
                passing.push(l);
            } else if closest.as_ref().map_or(true, |(m, _)| miss < *m) {
                closest = Some((miss, l));
            }
        }
        if !passing.is_empty() {
            break;
        }
    }
    let passed = !passing.is_empty();
    let mut l = if passing.is_empty() {
        closest.expect("at least one candidate").1
    } else {
        passing.sort_by(|a, b| hardness(a).partial_cmp(&hardness(b)).unwrap_or(std::cmp::Ordering::Equal).then(a.seed.cmp(&b.seed)));
        let pos = (n - 1) % 10 + 1;
        let rank: f32 = match p.beat {
            Beat::Warmup | Beat::Breather => 0.0,
            Beat::Hard | Beat::SuperHard => 1.0,
            Beat::Normal => 0.35 + 0.1 * ((pos as f32 - 1.0) % 5.0),
        };
        let idx = ((passing.len() - 1) as f32 * rank).round() as usize;
        passing.swap_remove(idx)
    };
    let seed = l.seed;
    score_with_bots(&mut l, seed);
    l.id = n;
    l.shape = shape.clone();
    let album = album_name(p.album);
    let p20 = (n - 1) % ALBUM_SIZE + 1;
    l.name = match &p.shape {
        ShapePlan::Picture(i, _) => format!("{album} · {}", SHAPES[*i].title),
        _ => format!("{album} {p20}"),
    };
    let mut tags = difficulty::tags(&l);
    if shape == "outline" {
        // An outline is a board shape, not a collectable picture.
        tags.retain(|t| t != "picture");
        tags.push("outline".into());
    }
    if decoys(&l) >= 3 && !tags.iter().any(|t| t == "decoy") {
        tags.push("decoy".into());
    }
    let rt = p.recipe.tag();
    if !tags.iter().any(|t| t == rt) {
        tags.push(rt.into());
    }
    match p.beat {
        Beat::Hard => tags.push("hard".into()),
        Beat::SuperHard => tags.push("super_hard".into()),
        _ => {}
    }
    l.tags = tags;
    (l, tried, passed)
}

/// Any level of the main path: the frozen pack up to 300, rules after.
pub fn level(n: u32, version: u32) -> Level {
    if n <= MAIN_LEVELS {
        crate::pack::make_level(n)
    } else {
        make_endless(n, version)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashMap;

    #[test]
    fn album_names_never_run_out() {
        assert_eq!(album_name(0), "First Steps");
        assert_eq!(album_name(14), "Summit");
        assert_eq!(album_name(15), "Riverbank");
        let names = ALBUMS.len() + MORE_ALBUMS.len();
        assert_eq!(album_name(names as u32), "First Steps · Spring");
        // 400 albums (8,000 levels) before any name repeats.
        let mut seen = std::collections::HashSet::new();
        for a in 15..(names * SEASONS.len()) as u32 {
            assert!(seen.insert(album_name(a)), "repeat at album {a}");
        }
    }

    #[test]
    fn intensity_rises_but_never_reaches_one() {
        assert_eq!(intensity(300), 0.0);
        assert!((intensity(900) - 0.5).abs() < 1e-6);
        assert!(intensity(1_000_000) < 1.0);
        let mut last = -1.0;
        for n in (301..20_000).step_by(97) {
            let i = intensity(n);
            assert!(i > last);
            last = i;
        }
    }

    #[test]
    fn plans_are_pure_and_order_free() {
        // Same answer whether asked in order, backwards, or after a jump.
        let fwd: Vec<Plan> = (301..420).map(|n| plan(n, 1)).collect();
        let back: Vec<Plan> = (301..420).rev().map(|n| plan(n, 1)).collect();
        for (a, b) in fwd.iter().zip(back.iter().rev()) {
            assert_eq!(a, b);
        }
        let jump = plan(5000, 1);
        assert_eq!(jump, plan(5000, 1));
        assert_eq!(plan(350, 1), fwd[49]);
    }

    #[test]
    fn variety_rules_hold_over_thousands_of_plans() {
        let plans: Vec<Plan> = (301..10_301).map(|n| plan(n, 1)).collect();
        let mut fresh = 0;
        for (k, p) in plans.iter().enumerate() {
            // No exact repeat (shape, size, aspect, recipe) in the last 30.
            let start = k.saturating_sub(WINDOW);
            let dup = plans[start..k].iter().any(|q| q.shape_key() == p.shape_key() && q.size == p.size && q.aspect == p.aspect && q.recipe == p.recipe);
            assert!(!dup, "level {} repeats a recent board plan", p.n);
            if k > 0 && plans[k - 1].recipe != p.recipe {
                fresh += 1;
            }
            assert!(p.recipe.allowed(p.beat), "level {} recipe fits its beat", p.n);
        }
        // Recipe changes from one level to the next nearly always.
        assert!(fresh as f32 > plans.len() as f32 * 0.97, "recipe changed {fresh} times");
        // Every picture comes back, both ways round, and none twice within
        // 8 picture boards.
        let pics: Vec<(usize, bool)> =
            plans.iter().filter_map(|p| if let ShapePlan::Picture(i, m) = p.shape { Some((i, m)) } else { None }).collect();
        for w in pics.windows(8) {
            for a in 0..8 {
                for b in a + 1..8 {
                    assert_ne!(w[a].0, w[b].0, "picture repeats within 8");
                }
            }
        }
        let mut count: HashMap<(usize, bool), usize> = HashMap::new();
        for c in &pics {
            *count.entry(*c).or_default() += 1;
        }
        assert_eq!(count.len(), SHAPES.len() * 2);
        // Featured piece changes every album.
        for a in plans.windows(21) {
            if (a[0].n - 1) % 20 == 0 {
                assert_ne!(a[0].feature, a[20].feature);
            }
        }
    }

    #[test]
    fn endless_levels_are_valid_and_reproducible() {
        for n in [301, 302, 305, 306, 310, 316, 324, 328, 350, 500, 777, 1000, 2500, 10_000] {
            let l = make_endless(n, 1);
            assert!(solve(&l).is_some(), "level {n} solvable");
            assert!(l.width as usize <= MAX_W && l.height as usize <= MAX_H, "level {n} fits a phone: {}x{}", l.width, l.height);
            assert_eq!(l.id, n);
            assert_eq!(l, make_endless(n, 1), "level {n} reproducible");
        }
    }

    #[test]
    fn sampled_levels_across_the_endless_path() {
        // 120 levels spread from 301 to ~60,000, every beat represented.
        let mut passed = 0;
        let (mut rest_free, mut peak_free, mut rests, mut peaks) = (0.0, 0.0, 0, 0);
        let mut seen = std::collections::HashSet::new();
        for k in 0..120u32 {
            let n = 301 + k * k * 4 + k;
            let (l, _, ok) = build(n, 1);
            if ok {
                passed += 1;
            }
            assert!(solve(&l).is_some(), "level {n} solvable");
            assert!(l.arrows.len() >= 6, "level {n} has enough arrows");
            assert!(l.width as usize <= MAX_W && l.height as usize <= MAX_H, "level {n}: {}x{}", l.width, l.height);
            assert!(seen.insert(serde_json::to_string(&l.arrows).unwrap()), "level {n} is a copy of another");
            let free = l.stats.initial_free as f32 / l.stats.arrows as f32;
            match beat(n) {
                Beat::Warmup | Beat::Breather => {
                    rest_free += free;
                    rests += 1;
                }
                Beat::Hard | Beat::SuperHard => {
                    peak_free += free;
                    peaks += 1;
                    assert!(l.tags.iter().any(|t| t == "hard" || t == "super_hard"));
                }
                Beat::Normal => {}
            }
        }
        assert!(passed >= 100, "only {passed} of 120 passed every gate");
        assert!(rest_free / rests as f32 > 1.8 * peak_free / peaks as f32, "rests are clearly roomier than peaks");
    }

    #[test]
    fn peaks_and_rests_follow_the_beat() {
        let l = make_endless(305, 1);
        assert!(l.tags.contains(&"hard".to_string()));
        let l = make_endless(310, 1);
        assert!(l.tags.contains(&"super_hard".to_string()));
        let rest = make_endless(306, 1);
        let peak = make_endless(310, 1);
        let free = |l: &Level| l.stats.initial_free as f32 / l.stats.arrows as f32;
        assert!(free(&rest) > free(&peak));
    }
}

#[cfg(test)]
mod diag {
    use super::*;
    use std::collections::HashMap;
    #[test]
    #[ignore]
    fn why_fallbacks() {
        let mut stats: HashMap<String, [usize; 4]> = HashMap::new();
        let mut shorts = Vec::new();
        for n in 301..401u32 {
            let p = plan(n, 1);
            let (mask, _) = mask_for(&p);
            for k in 0..5u64 {
                let l = generate_unscored(&params(&p, mask.clone(), mix(&[1, n as u64, 0xCA4D, 0, k])));
                let free = l.stats.initial_free as f32 / l.stats.arrows.max(1) as f32;
                let (lo, hi) = free_band(p.beat, p.recipe, intensity(n));
                let e = stats.entry(format!("{:?}/{:?}", p.recipe, p.beat)).or_default();
                e[0] += 1;
                if free < lo || free > hi { e[1] += 1; }
                if !signature(&l, p.recipe) { e[2] += 1; }
                if short_share(&l) > MAX_SHORT_SHARE { e[3] += 1; }
                shorts.push(short_share(&l));
                if k == 0 && p.recipe == Recipe::Straight { eprintln!("ST tpc {:.3}", turns_per_cell(&l)); }
                if k == 0 && p.recipe == Recipe::Layers { eprintln!("LY ratio {:.2}", l.stats.depth as f32 / (l.stats.arrows as f32).sqrt()); }
                if k == 0 && p.recipe == Recipe::Coil { eprintln!("CO tpc {:.3}", turns_per_cell(&l)); }
            }
        }
        let mut v: Vec<_> = stats.into_iter().collect();
        v.sort();
        for (k, e) in v { eprintln!("{k:<24} n {:>3} free {:>3} sig {:>3} short {:>3}", e[0], e[1], e[2], e[3]); }
        shorts.sort_by(|a, b| a.partial_cmp(b).unwrap());
        eprintln!("short share median {:.2} p90 {:.2}", shorts[shorts.len() / 2], shorts[shorts.len() * 9 / 10]);
    }
}
