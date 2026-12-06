# Arrow Escape (MVP)

Tap an arrow and it slides off the board in the direction it points. If another
arrow is in its path it bounces back and you lose a heart. Clear the board to win.

## Layout

| Path | What it is |
|---|---|
| `core/` | Rust puzzle core (`arrow_core`): removal-order generator, solver, difficulty score, level progression, picture masks. `cargo test -p arrow_core` |
| `core/src/bin/levelgen.rs` | CLI: `levelgen pack 120 game/levels/levels.json` builds the level pack; `levelgen show 12` prints a level |
| `gdext/` | GDExtension bridge exposing `ArrowCore` to Godot (`make_level`, `generate`, `is_solvable`) |
| `game/` | Godot 4.5+ project (GDScript UI and runtime rules) |
| `tools/split_wasm.py` | Packs the web export for hosts with file-type and size limits |

## How levels flow

`arrow_core::pack::make_level(n)` is deterministic. Native builds with the
GDExtension generate levels on the device (no level cap). The web build, which
has no GDExtension, loads `game/levels/levels.json`, built by the same Rust code.

## Build and test

```bash
cargo test -p arrow_core                          # generator/solver tests
cargo run -p arrow_core --release --bin levelgen -- pack 120 game/levels/levels.json
cargo build -p arrow_gdext --release && cp target/release/libarrow_gdext.so game/bin/
godot --headless --path game -- --smoke           # plays all 120 levels automatically
godot --headless --path game --export-release Web ../build/web/index.html
python3 tools/split_wasm.py build/web             # only needed for Claude artifact hosting
```

Godot 4.7.1 was used. Web export uses the no-threads template, so no special
server headers are needed. On the web you can jump to a level with `#level-12`.

## Testing without a phone

1. **Web build in a phone browser** (fastest): open the published page on any phone.
2. **Desktop browser device mode**: Chrome DevTools, toggle device toolbar, pick a phone, touch is emulated.
3. **Godot editor**: the project is portrait 720x1280 with mouse-as-touch, so Run (F5) behaves like a phone.
4. **Android emulator** (free): Android Studio, Device Manager, create a Pixel device, then in Godot use Remote Debug / one-click deploy, or install an exported APK with `adb install`.
5. **iOS Simulator**: needs a Mac with Xcode; export the Xcode project from Godot.

## Not in this MVP yet

Ads and purchases are stubs (no SDK, nothing charged). Two-way and locked arrows,
daily puzzle, albums screen, friend challenge, analytics and Android/iOS exports are next.
