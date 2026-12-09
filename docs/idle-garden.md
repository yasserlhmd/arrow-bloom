# Idle bloom garden (nectar)

Premium-games gap #3, approved by Yaser 2026-12-09.

Bees make **nectar** from the Home album garden while the player is away.

| Rule | Value (balance.json `garden`) |
|---|---|
| Rate | 6 an hour + 1 per decoration |
| Jar (cap) | 8 h, hive upgrades to 10 h (120) and 12 h (300) |
| Decorations | Mushrooms 30, Butterflies 60, Bird bath 100, Lanterns 150, Lily pond 220, Rainbow arch 320 |
| New garden | starts with 1 hour of nectar |

- Collected automatically on the once-a-day welcome card, or any time by tapping the garden on Home (opens the garden sheet).
- Fairness: nectar is its own resource. It never turns into coins, hints or boosters, cannot be bought, and no video or offer speeds it up. A full jar just stops filling. Clock moved back = nothing lost; clock moved forward = at most one full jar.
- Buying a decoration or a bigger hive empties the jar first, so a new bee only counts from then on.
- Save: `Save.data.garden = {nectar, since, hive, decor[], total}` (in `Save.PROGRESS`).
- Code: `game/scripts/nectar.gd` (rules, drawing, sheet), `HomeUI.Garden._draw_strip`, `Welcome._take_nectar`.
- Tests: `godot --headless --path game -- --garden-test` (also in `--smoke`); stills `xvfb-run godot --path game --resolution 540x1170 -- --garden-shots <dir> [--lang ar]`.
