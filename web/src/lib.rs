//! Plain-WebAssembly bridge for the Godot web build, which can't load
//! GDExtensions. The page loads this module in JavaScript and Godot calls it
//! through JavaScriptBridge. Each call writes JSON into a buffer and returns
//! its length; `out_ptr` gives the buffer address.

use arrow_core::{custom, pack};
use std::cell::RefCell;

thread_local! {
    static OUT: RefCell<Vec<u8>> = RefCell::new(Vec::new());
    static IN: RefCell<Vec<u8>> = RefCell::new(Vec::new());
}

fn put(json: String) -> u32 {
    OUT.with(|o| {
        let mut o = o.borrow_mut();
        *o = json.into_bytes();
        o.len() as u32
    })
}

#[no_mangle]
pub extern "C" fn out_ptr() -> *const u8 {
    OUT.with(|o| o.borrow().as_ptr())
}

#[no_mangle]
pub extern "C" fn make_level(n: u32) -> u32 {
    put(serde_json::to_string(&pack::make_level(n.max(1))).unwrap_or_default())
}

/// Endless level `n` (> 300) under rules `version`.
#[no_mangle]
pub extern "C" fn make_endless(n: u32, version: u32) -> u32 {
    let n = n.max(arrow_core::endless::FIRST_ENDLESS);
    put(serde_json::to_string(&arrow_core::endless::make_endless(n, version.max(1))).unwrap_or_default())
}

#[no_mangle]
pub extern "C" fn engine_version() -> u32 {
    arrow_core::endless::ENGINE_VERSION
}

#[no_mangle]
pub extern "C" fn make_seeded(seed_hi: u32, seed_lo: u32) -> u32 {
    let seed = ((seed_hi as u64) << 32) | seed_lo as u64;
    put(serde_json::to_string(&pack::make_seeded(seed, "")).unwrap_or_default())
}

/// Input buffer for calls that take JSON: JavaScript asks for `len` bytes,
/// writes UTF-8 at the returned address, then calls the function with `len`.
#[no_mangle]
pub extern "C" fn in_ptr(len: u32) -> *mut u8 {
    IN.with(|i| {
        let mut i = i.borrow_mut();
        i.clear();
        i.resize(len as usize, 0);
        i.as_mut_ptr()
    })
}

fn input(len: u32) -> String {
    IN.with(|i| {
        let i = i.borrow();
        String::from_utf8_lossy(&i[..(len as usize).min(i.len())]).into_owned()
    })
}

/// Custom free run board (settings JSON in the input buffer).
#[no_mangle]
pub extern "C" fn custom_board(len: u32) -> u32 {
    let p: custom::CustomParams = serde_json::from_str(&input(len)).unwrap_or_default();
    put(serde_json::to_string(&custom::make_board(&p)).unwrap_or_default())
}

/// Infinite free run refill (play state JSON in the input buffer).
#[no_mangle]
pub extern "C" fn custom_refill(len: u32) -> u32 {
    let out = serde_json::from_str::<custom::PlayState>(&input(len)).map(|s| custom::refill(&s)).unwrap_or_default();
    put(serde_json::to_string(&out).unwrap_or_default())
}
