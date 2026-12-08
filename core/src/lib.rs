//! Arrow Bloom puzzle core.
//!
//! A board is a grid of cells. Each arrow is a snake of one or more cells
//! (tail first, head last) whose head points in a direction. Tapping an arrow
//! sends its head straight out in that direction with the body following.
//! If another arrow sits anywhere on the head's ray, the arrow bounces back.
//!
//! Because removing an arrow only ever frees space, the classic puzzle is
//! monotone: any free arrow is a safe tap, and a board is solvable exactly when
//! the "is blocked by" graph has no cycle. The generator builds boards from a
//! removal order so every level is solvable by construction.

pub mod bots;
pub mod custom;
pub mod difficulty;
pub mod endless;
pub mod generator;
pub mod outlines;
pub mod gif;
pub mod pack;
pub mod rng;
pub mod shapes;
pub mod solver;

use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub enum Dir {
    Up,
    Right,
    Down,
    Left,
}

impl Dir {
    pub const ALL: [Dir; 4] = [Dir::Up, Dir::Right, Dir::Down, Dir::Left];

    pub fn delta(self) -> (i32, i32) {
        match self {
            Dir::Up => (0, -1),
            Dir::Right => (1, 0),
            Dir::Down => (0, 1),
            Dir::Left => (-1, 0),
        }
    }

    pub fn index(self) -> usize {
        self as usize
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize, Default)]
pub enum Kind {
    #[default]
    Normal,
    /// When it leaves, every arrow touching its body leaves with it.
    Chain,
    /// Pays bonus coins when cleared.
    Coin,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Arrow {
    /// Cells from tail to head, as [x, y].
    pub cells: Vec<[i32; 2]>,
    pub dir: Dir,
    #[serde(default)]
    pub kind: Kind,
    /// Two-way arrows can also leave tail-first (the player picks the end).
    #[serde(default, skip_serializing_if = "is_false")]
    pub two_way: bool,
    /// Locked arrows can't move until the arrow with this index has left.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub key: Option<usize>,
}

fn is_false(b: &bool) -> bool {
    !*b
}

impl Arrow {
    pub fn head(&self) -> [i32; 2] {
        *self.cells.last().expect("arrow has at least one cell")
    }

    /// Direction the tail end travels when a two-way arrow leaves tail-first.
    pub fn tail_dir(&self) -> Option<Dir> {
        if self.cells.len() < 2 {
            return None;
        }
        let (a, b) = (self.cells[0], self.cells[1]);
        let d = (a[0] - b[0], a[1] - b[1]);
        Dir::ALL.into_iter().find(|x| x.delta() == d)
    }
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Stats {
    pub arrows: usize,
    pub cells: usize,
    pub fill: f32,
    pub initial_free: usize,
    pub depth: usize,
    pub tight_steps: f32,
    pub avg_len: f32,
    /// Casual-bot hearts lost per attempt and fail rate (see bots.rs).
    #[serde(default)]
    pub bot_hearts: f32,
    #[serde(default)]
    pub bot_fail: f32,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Level {
    pub id: u32,
    pub name: String,
    pub shape: String,
    pub seed: u64,
    pub width: i32,
    pub height: i32,
    /// Rows of '#' (playable) and '.' (outside the picture).
    pub mask: Vec<String>,
    pub arrows: Vec<Arrow>,
    pub difficulty: f32,
    pub stats: Stats,
    /// Patterns and pacing marks the board was built with: "spiral",
    /// "interlock", "bottleneck", "long_blocker", "picture", "hard",
    /// "super_hard". The game uses them for banners and Academy lessons.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub tags: Vec<String>,
}

impl Level {
    pub fn in_bounds(&self, x: i32, y: i32) -> bool {
        x >= 0 && y >= 0 && x < self.width && y < self.height
    }
}
