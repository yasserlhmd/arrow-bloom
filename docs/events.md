# Weekly events and the sticker book

Built from the premium-games review (Dec 2026, items 4 and 5). Version 0.11.19.

## Weekly events (`game/events.json`, `game/scripts/weekly_events.gd`)

One calendar file runs every event. Weeks start on Monday in the player's
local time and are counted from `epoch`.

| Kind | When (default) | How it moves | Rewards |
|---|---|---|---|
| Stamp card | even weeks, Mon to Sun | 1 stamp per new level, +1 if flawless, 2 for the daily puzzle | 1 sticker at 5, 2 stickers + 1 hint at 10 |
| Picture pieces | odd weeks, Mon to Sun | 1 piece per new level, 2 for Hard, 3 for Super hard, 1 for the daily; fixed order | 3 stickers + 1 hint at 9 |
| Sprint race | every Fri to Sun | Tap Start: clear 6 main-path levels in 60 minutes against 4 bots; up to 3 races a weekend | 1st: 3 stickers + 1 hint, 2nd: 2, 3rd to 5th: 1 |

- Weekly entries: `weeks` = all, even or odd; `from_day`..`to_day` (0 = Monday).
  Dated one-offs go in `dated` with `start`/`end` (inclusive) and `enabled`.
- Only NEW levels and the first daily clear of the day count. Replaying old
  levels never moves an event or gives stickers.
- Rivals are bots and always say so. Their finish times are fixed by the
  race seed (bands in `bots`), so they never change while you play. Your
  place = 1 + bots that finished before you.
- Rewards are stickers and hints, never coins (no coin inflation from stacked
  events). `events_test.gd` fails if any event pays coins.
- Home: the reward strip "event" entry (`HomeUI.strip_provide`) shows the
  running race with its time left, then "start", then the card or picture.
  Modes has a Weekly events card.
- Save: `Save.data.events[<id>-<first day>]`; ended events are pruned.

## Sticker book (`game/stickers.json`, `game/scripts/stickers.gd`)

- 4 sets of 9 (First blooms, Arrow tricks, Treasures, Play time). Stickers
  drop from the first two unfinished sets.
- Earned only: event rewards and 1 sticker every 5 new levels. Never in the
  shop, an offer or a paid pack (fairness rule; the test checks balance.json,
  store.gd and offers.gd).
- Never more than 2 duplicates in a row while stickers are missing.
- Spares: swap 3 spares for any missing sticker you pick.
- A finished set pays +100 coins and 1 hint once; the full book pays 300.
- Gifting spares to friends needs accounts on the game server (Phase B):
  `Stickers.gift()` is a stub and the book button says it is coming.
- Cloud: `got` counts and `used` spares only grow, merged by max in
  `Stickers.merge` and in `server/modules/cloud.lua`.

## Tests and screenshots

- `godot --headless --path game -- --events-test` (also part of `--smoke`).
- `godot --path game --resolution 720x1440 -- --events-shots <dir> [--lang ar]`
  (needs a display; `xvfb-run` works).
