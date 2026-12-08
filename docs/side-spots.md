# Side spots on the level map

Optional places that branch off the level map and are opened with coins. They give coins somewhere to go (a coin sink) without ever locking the main path.

| Spot | Where | Price (coins) | What you get |
| --- | --- | --- | --- |
| Treasure | every album, off level 20k + 7 | 300 + 25 per album, max 500 | One special board. Clearing it pays 1.25x the price back plus 1 hint, once. |
| Bloom garden | every album, off level 20k + 14 | 450 + 50 per album, max 800 | 4 themed boards (Rose Garden, Jasmine Garden, ...). Finishing pays 25% of the price, blooms the garden on the map, and some gardens give an arrow skin. |
| Event garden | beside the player, inside its dates | set per garden | Like a garden, with its own name, colour, dates and reward. |
| Sponsored garden | beside the player, when allowed | set per garden (can be 0) | Like an event garden, paid for by a partner and labelled "Sponsored". |
| Shortcut | on a Hard or Super hard level after 2 losses | 300 / 450 | Skips the level. It stays on the map with a skip badge and can be played later for its stars. |

One level pays about 20 coins (see docs/economy.md), so the band is about 15 to 40 levels of play.

## Rules

1. The main path never needs a spot. A shortcut is only offered after losing a tough level twice.
2. Every price is printed on the map before tapping. The panel shows the price, the reward and the player's coins, and one button spends them (the confirm step). Short of coins, it says how many more are needed and links to the shop.
3. Rewards are fixed numbers, never random.
4. Coins are never taken back. A garden's reward is paid once.
5. Sponsored gardens go through the shared Sponsors gate (revenue work): adults with a known age only, sponsors switched on, editions with sponsors. Turning sponsors off hides the garden and keeps every normal reward. Without the Sponsors module the garden never shows.

## Data

Everything lives in `game/side_spots.json`: hooks (`every`, `offset`), prices, rewards, the 15 bloom themes and `special_gardens`. Spots hang off levels by rule, so generated levels past the hand-made albums get them too.

A special garden:

```json
{"id": "lantern_2027", "kind": "event", "enabled": false, "name": "Lantern Garden",
 "color": "#F2A900", "petals": 8, "start": "2027-02-17", "end": "2027-03-19",
 "price": 500, "boards": 5, "reward": {"coins": 150, "hints": 2}, "sponsor": ""}
```

For a sponsored garden set `"kind": "sponsored"` and `"sponsor"` to a campaign id whose `placements` include `"garden"`. New names need an entry in `game/i18n/ar.json` (the side spots test checks this).

## Code

- `game/scripts/side_spots.gd` (`SideSpots`): placement, prices, states, buying, boards (seeded, the same every time), rewards, shortcut, cloud merge.
- `game/scripts/map_view.gd`: draws spots and the skip badge, `spot_tapped` signal.
- `game/scripts/main.gd`: `_spot_tap` panel, `_buy_spot`, mode `"side"` (`_start_side`).
- Save: `Save.data["side_spots"]`, merged between devices (`SideSpots.merge`).
- Tests: `godot --headless --path game -- --side-test` (also part of `--smoke`). Screenshots: `godot --path game --resolution 720x1440 -- --side-shots <dir> [--lang ar]`.
