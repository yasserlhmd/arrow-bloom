//! GDExtension bridge: exposes arrow_core to Godot as the `ArrowCore` class.

use arrow_core::generator::{generate, GenParams};
use arrow_core::{custom, pack, shapes, solver, Level};
use godot::prelude::*;

struct ArrowEscapeExtension;

#[gdextension]
unsafe impl ExtensionLibrary for ArrowEscapeExtension {}

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct ArrowCore {
    base: Base<RefCounted>,
}

#[godot_api]
impl ArrowCore {
    /// Level `n` of the progression, as JSON (same as the web level pack).
    #[func]
    fn make_level(&self, n: i64) -> GString {
        let level = pack::make_level(n.max(1) as u32);
        GString::from(serde_json::to_string(&level).unwrap_or_default().as_str())
    }

    /// A board from a free seed (daily puzzle, friend challenge), as JSON.
    #[func]
    fn make_seeded(&self, seed: i64) -> GString {
        let level = pack::make_seeded(seed as u64, "");
        GString::from(serde_json::to_string(&level).unwrap_or_default().as_str())
    }

    /// A one-off board. `shape` is a picture name ("heart", "cat"...) or
    /// "rect" with the given width and height.
    #[func]
    fn generate(&self, seed: i64, shape: GString, width: i64, height: i64, max_len: i64, chains: i64) -> GString {
        let shape = shape.to_string();
        let mask = match shapes::by_name(&shape) {
            Some(s) => s.rows.iter().map(|r| r.to_string()).collect(),
            None => shapes::rect(width.clamp(2, 30) as usize, height.clamp(2, 30) as usize),
        };
        let p = GenParams {
            mask,
            seed: seed as u64,
            max_len: max_len.clamp(1, 20) as usize,
            chains: chains.clamp(0, 10) as usize,
            ..Default::default()
        };
        let mut level = generate(&p);
        level.shape = shape;
        GString::from(serde_json::to_string(&level).unwrap_or_default().as_str())
    }

    /// Custom free run board from the settings JSON (see core/src/custom.rs).
    #[func]
    fn custom_board(&self, params_json: GString) -> GString {
        let p: custom::CustomParams = serde_json::from_str(&params_json.to_string()).unwrap_or_default();
        GString::from(serde_json::to_string(&custom::make_board(&p)).unwrap_or_default().as_str())
    }

    /// Infinite free run: new arrows for the board in play, as a JSON array.
    #[func]
    fn custom_refill(&self, state_json: GString) -> GString {
        let out = serde_json::from_str::<custom::PlayState>(&state_json.to_string())
            .map(|s| custom::refill(&s))
            .unwrap_or_default();
        GString::from(serde_json::to_string(&out).unwrap_or_default().as_str())
    }

    /// True if the level JSON can be cleared.
    #[func]
    fn is_solvable(&self, level_json: GString) -> bool {
        serde_json::from_str::<Level>(&level_json.to_string())
            .map(|l| solver::solve(&l).is_some())
            .unwrap_or(false)
    }

    #[func]
    fn version(&self) -> GString {
        GString::from(env!("CARGO_PKG_VERSION"))
    }
}

/// Animated GIF writer for gameplay clips (Android and desktop; the web
/// build records real video in the browser instead).
#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct GifWriter {
    enc: Option<arrow_core::gif::GifEncoder>,
    base: Base<RefCounted>,
}

#[godot_api]
impl GifWriter {
    /// Starts a new clip of `width` x `height` pixels.
    #[func]
    fn begin(&mut self, width: i64, height: i64) {
        self.enc = Some(arrow_core::gif::GifEncoder::new(width.max(1) as usize, height.max(1) as usize));
    }

    /// Adds an RGBA8 frame shown for `seconds`.
    #[func]
    fn add_frame(&mut self, rgba: PackedByteArray, seconds: f64) {
        if let Some(e) = self.enc.as_mut() {
            e.add_frame(rgba.as_slice(), (seconds * 100.0) as f32);
        }
    }

    #[func]
    fn frame_count(&self) -> i64 {
        self.enc.as_ref().map(|e| e.frame_count() as i64).unwrap_or(0)
    }

    /// Ends the clip and returns the GIF file bytes.
    #[func]
    fn finish(&mut self) -> PackedByteArray {
        match self.enc.take() {
            Some(e) => PackedByteArray::from(e.finish().as_slice()),
            None => PackedByteArray::new(),
        }
    }
}
