# Arrow Bloom economy model

Full revenue design, business model canvas and market research: [Arrow Bloom revenue design](https://claude.ai/artifact/4QbAW2gFjzwavPhDkLKiVK). Process map 14 in the process maps shows the flow.

## One file for every number

`game/balance.json` holds every price, reward, cap, product, price tier and country group, plus the planning model. The game reads it through the `Balance` autoload (`game/scripts/balance.gd`); `tools/economy_sim.py` reads the same file in CI. Tuning never needs a code change.

## Currencies and entitlements

- **Coins** are the only currency. There is no premium currency.
- Everything paid is an **entitlement** (no ads, Plus, pass track, themes, albums, edition switches) or coins. Stores, ad networks, redeem codes and build editions only grant entitlements; the game only reads them.

| Coins come from | Coins go to |
| --- | --- |
| Level wins (base, flawless bonus, 1 coin per 15 cells, coin arrows, combos) | Hints, magnets, X-rays, undo |
| Daily puzzle and streak milestones | Continues (+1 heart) |
| Daily gift, Academy daily drill, events | Streak freezes |
| Rewarded ads (capped at 20 a day) | Themes and album packs |
| Season pass, Plus daily bonus, coin packs | Event entry |

## Balance target

A free player who plays daily affords about one to three hints a day from play alone; coin packs save time and never unlock anything coins can't. The simulation checks this for three player types (casual, regular, fan).

The first run of the simulation found casual free players earning about 5 hints a day and ending 60 days with over 10,000 coins, so purchases had no reason to exist (the audit's "economy has no pressure"). Version 0.9.1 retunes rewards and prices to about 2 hints a day for a casual player.

## Fairness rules (checked in CI)

1. Rewarded ads are optional; short ads start at level 15, at most every 3 levels and 2+ minutes apart, never after a loss.
2. No boosters in competitive modes.
3. No paid random rewards.
4. Under 13: no personalised ads, no offers. School edition: no ads, no purchases.
5. Coins are never taken back.
6. Bigger coin packs give more coins per dollar; yearly Plus costs under 60% of 12 months; Remove Ads costs less than a month of Plus.
7. One price table: products use tiers T1 to T10, country groups scale them (Gulf 1.2x, low-income markets 0.35x), rounded to .99 price points.

## Simulation

```
python3 tools/economy_sim.py            # report
python3 tools/economy_sim.py --check    # fail on a broken rule (CI)
```

The revenue model runs low, mid and high scenarios for all streams. Mid reaches about $1M a year at 35,000 daily players. Replace the assumptions in `model` with real numbers once analytics (A7) and the server (B1) are live.

The social-proof line ("N players solved this today") needs real player counts, so it moves to A7 with B1.
