//! Plain-WebAssembly bridge for the Godot web build, which can't load
//! GDExtensions. The page loads this module in JavaScript and Godot calls it
//! through JavaScriptBridge. Each call writes JSON into a buffer and returns
//! its length; `out_ptr` gives the buffer address.

use arrow_core::pack;
use std::cell::RefCell;

thread_local! {
    static OUT: RefCell<Vec<u8>> = RefCell::new(Vec::new());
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

#[no_mangle]
pub extern "C" fn make_seeded(seed_hi: u32, seed_lo: u32) -> u32 {
    let seed = ((seed_hi as u64) << 32) | seed_lo as u64;
    put(serde_json::to_string(&pack::make_seeded(seed, "")).unwrap_or_default())
}
