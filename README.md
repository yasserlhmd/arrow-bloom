# Arrow Bloom

Tap arrows to slide them off the board; clear the board and it blooms into a picture.

- **Play in your browser:** https://yasserlhmd.github.io/arrow-bloom/ (stable)
- **Beta, new features first:** https://yasserlhmd.github.io/arrow-bloom/beta/
- **Android APK (latest build):** https://github.com/yasserlhmd/arrow-bloom/releases/tag/dev-build

Tap an arrow and it slides off the board in the direction it points. If another
arrow is in its path it bounces back and you lose a heart. Clear the board to win.

## Layout

| Path | What it is |
|---|---|
| `core/` | Rust puzzle core (`arrow_core`): removal-order generator, solver, difficulty score, level progression, picture masks. `cargo test -p arrow_core` |
| `core/src/bin/levelgen.rs` | CLI: `levelgen pack 300 game/levels/levels.json` builds the level pack; `levelgen show 12` prints a level |
| `gdext/` | GDExtension bridge exposing `ArrowCore` to Godot (`make_level`, `make_seeded`, `generate`, `is_solvable`) |
| `web/` | Same core compiled to plain WebAssembly (`arrow_core.wasm`, ~110 KB) for the web build, called through `JavaScriptBridge` |
| `game/` | Godot 4.5+ project (GDScript UI and runtime rules) |
| `tools/split_wasm.py` | Packs the web export for hosts with file-type and size limits |

## How levels flow

`arrow_core::pack::make_level(n)` and `make_seeded(seed)` are deterministic.
Native builds call them through the GDExtension; the web build calls the same
code compiled to WebAssembly. Levels 1-300 also ship as `game/levels/levels.json`
as a fallback.

From level 301 the path is endless: `arrow_core::endless::make_endless(n, version)`
plans each level (beat, album, featured piece, size, shape, pattern recipe, with
variety rules against the last 30 levels), sets two separate dials (arrow
**length** and **tangle**), and keeps only boards that pass the quality gates
(solvable, free-arrow band for the beat, recipe signature, at most 30% stubs).
Board outlines come from `core/src/outlines.rs`. Rules are versioned
(`ENGINE_VERSION`); the save keeps where each version starts, so a board a player
has seen never changes. The next level is built in the background (a Rust thread
natively, a web worker on the web). `levelgen endless 301 400` prints a report;
`levelgen json <n>` prints one level. Daily puzzles use the date as seed (YYYYMMDD); friend challenges
use a 6-digit code, so everyone with the code gets the same board.

Special pieces: chain (orange, clears touching arrows), coin (gold), two-way
(blue, two heads, tap the end you want, from level 15) and lock/key (purple,
from level 30; the key always leaves in an earlier wave, so boards stay solvable).

## Play with friends (online)

Home > Play with friends opens a party. Friends are added from **Nearby** (players on
the same Wi-Fi who have the screen open) or from people you just played
with; both sides accept. Online friends get an in-game invite pop-up. The
host picks a mode and switches bots on or off:

| Mode | Board | Who wins |
|---|---|---|
| Race | each player has their own copy of the same board | best score: arrows, finish place, speed, no mis-taps |
| Co-op | one shared board, 5 shared hearts | the team together, up to 3 stars per round |
| Grab | one shared board, rivals | whoever taps the most arrows first |
| Team race | 2 teams, each team shares a board | first team to clear (scored like Race) |

Also in the same screen:
- **Challenges** (async): tap the gold target by a friend, play one board,
  and they get the same board to beat your score whenever they like (kept on
  the relay as retained messages, so it waits while they're offline).
- **Play on this phone**: *Take turns* (each player plays the same board,
  pass the phone) and *Tap duel* (players alternate single taps on one board;
  every arrow scores for the tapper, a blocked tap costs a heart and the turn).
- **Same Wi-Fi, no internet** (Android/desktop app only): one phone hosts,
  others find it by UDP broadcast and connect over TCP (`lan_link.gd`); every
  online mode works the same way.

Matches are 3 rounds. Scoring lives in `game/scripts/mp/race_rules.gd`.
Transport: MQTT over secure WebSocket to a free public broker
(`broker.emqx.io`, fallback `broker.hivemq.com`), no account, all behind the
`Online` autoload (`game/scripts/mp/online.gd`) so it can move to our own
server later. Tests: `godot --headless --path game -- --mptest` (offline,
every mode vs bots); with `--broker ws://... --role host|guest` two copies
play each other through a real broker.

## Replays and clips

Every game records its moves (`game/scripts/replay.gd`). After a level, on
the lose screen, or from Pause ("Clip this moment") the clip screen plays the
game back on its own board (`replay_stage.gd`, `replay_studio.gd`): whole level
or the last 10 seconds, with switches for taps, mistakes, timer, hints, sound
and skipping long pauses. Web records a real video in the browser
(MediaRecorder, MP4 where supported, else WebM, with game audio); Android and
desktop make a GIF with the Rust encoder (`core/src/gif.rs`, `GifWriter` in the
GDExtension) saved to Pictures/Arrow Bloom. A replay link (`#r-...`, about 100
characters) carries the moves, so anyone can watch it in the browser.

## Build and test

```bash
cargo test -p arrow_core                          # generator/solver tests
cargo run -p arrow_core --release --bin levelgen -- pack 300 game/levels/levels.json
cargo build -p arrow_gdext --release && cp target/release/libarrow_gdext.so game/bin/
godot --headless --path game -- --smoke           # plays all 300 levels automatically
godot --headless --path game --export-release Web ../build/web/index.html
cargo build -p arrow_web --release --target wasm32-unknown-unknown
cp target/wasm32-unknown-unknown/release/arrow_web.wasm build/web/arrow_core.wasm
python3 tools/split_wasm.py build/web             # adds the wasm loader; packs files for Claude artifact hosting
python3 tools/pwa/prepare.py build/web local      # offline web app: service worker, install, updates
godot --headless --path game -- --tester-test     # feedback, what's new
python3 server/tests/test_feedback.py             # feedback server module (needs: pip install lupa)
```

Godot 4.7.1 was used. Web export uses the no-threads template, so no special
server headers are needed. Web links: `#level-12`, `#daily`, `#c-482193` (challenge).

## Web app, beta and friend testing

The web build is an installable app (PWA): players can add it to their home
screen, and it plays offline after the first visit. `tools/pwa/` holds the
service worker and `pwa.js` (updates, install button, feedback text box).

- **Two links, one site.** Every push to main updates the **beta** at
  `/arrow-bloom/beta/`. The main link (**stable**) only changes when someone
  promotes: Actions > Build > Run workflow, tick "Promote". The two builds are
  kept as `web.zip` on the `web-beta` and `web-stable` pre-releases, and
  `tools/pwa/site.py` puts them together for GitHub Pages. The beta installs as
  its own app ("Arrow Bloom Beta", gold BETA band on the icon).
- **Updates.** The game checks for a new build on start, every 15 minutes and
  when it comes back to the screen. A new build downloads in the background;
  a green "New version ready" bar on the home screen applies it, and a build
  that finished downloading while the game was closed is applied on the next start.
- **What's new.** After an update to a new version, returning players see the
  notes for it from `game/whats_new.json` (newest first). Add an entry when you
  bump `config/version` in `game/project.godot`.
- **Feedback.** Pause menu or More > Send feedback: a note plus an optional
  1-5 star rating for the level, with level, version, channel and device.
  Notes are kept on the device. With no game server yet, Send opens the phone's
  share sheet (or copies the text) so testers can send it in any chat. Once
  `SERVER_URL` is set in `game/scripts/net/backend.gd`, notes go to the
  `feedback` RPC (`server/modules/feedback.lua`, Nakama console > Storage >
  `feedback`), and notes kept from before are uploaded on the next sync.

## Android build (on your computer)

The cloud workspace can't download the Android SDK, so build the APK locally:
1. Install Android Studio (gives SDK + emulator) and Godot 4.7 with export templates.
2. Godot: Editor Settings > Export > Android: set the SDK path (Java 17+ is bundled with Android Studio).
3. Optional Rust on Android: `rustup target add aarch64-linux-android x86_64-linux-android`,
   `cargo install cargo-ndk`, then `cargo ndk -t arm64-v8a -o game/bin/android build -p arrow_gdext --release`.
   Without it the APK still plays the 300-level pack.
4. Project > Export > Android (preset included) > Export Project, or start an emulator and press the Android one-click deploy button.

## Testing without a phone

1. **Web build in a phone browser** (fastest): open the published page on any phone.
2. **Desktop browser device mode**: Chrome DevTools, toggle device toolbar, pick a phone, touch is emulated.
3. **Godot editor**: the project is portrait 720x1280 with mouse-as-touch, so Run (F5) behaves like a phone.
4. **Android emulator** (free): Android Studio, Device Manager, create a Pixel device, then in Godot use Remote Debug / one-click deploy, or install an exported APK with `adb install`.
5. **iOS Simulator**: needs a Mac with Xcode; export the Xcode project from Godot.

## Not in this MVP yet

Round 3 added simulated-player bots (`core/src/bots.rs`) that feed the
difficulty score and cap the casual-bot fail rate per stage, themes (light,
dark, high contrast free; Ocean, Sunset, Forest for coins), boosters (Magnet,
X-ray), an on-device analytics log with a Stats screen (`game/scripts/analytics.gd`,
sender disabled) and an interstitial placeholder every 3rd level from 15.

Ads and purchases are stubs (no SDK, nothing charged). Next: real ad/IAP SDKs,
self-hosted analytics sender, level editor and store builds.
