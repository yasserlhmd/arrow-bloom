#!/usr/bin/env python3
"""Arrow Bloom economy simulation (Phase A, step A5).

Reads game/balance.json, the same file the game reads, and:
  1. simulates free players' coin earn-and-spend for 60 days per player type;
  2. runs the revenue model for the low, mid and high scenarios (14 streams);
  3. checks the fairness and pricing rules from the revenue design.

  python3 tools/economy_sim.py            # print the report
  python3 tools/economy_sim.py --check    # also fail (exit 1) when a rule breaks
  python3 tools/economy_sim.py --out build/economy_report.md
"""
import json, random, sys, os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
B = json.load(open(os.path.join(ROOT, "game", "balance.json")))
R, P = B["rewards"], B["prices"]
problems = []


def need(ok, msg):
    if not ok:
        problems.append(msg)


# ---------------------------------------------------------------- 1. free player coins

def win_coins(pt, rng):
    flawless = rng.random() < pt["flawless"]
    c = R["win_base"] + (R["win_flawless"] if flawless else 0)
    c += int(rng.gauss(pt["avg_cells"], pt["avg_cells"] * 0.25)) // R["cells_per_coin"]
    c += int(pt["coin_arrows"] + rng.random()) * R["coin_arrow"]
    c += int(pt["combos"] + rng.random()) * R["combo"]
    return c


def peak_bonus(level):
    """New curve: every 10th level is Super hard, every other 5th is Hard."""
    if level % 10 == 0:
        return R.get("super_hard_bonus", 0)
    if level % 5 == 0:
        return R.get("hard_bonus", 0)
    return 0


def milestone_coins(streak):
    m = B["streak_milestones"].get(str(streak))
    return m[0] if m else 0


def streak_gift(day):
    t = B.get("streak", {}).get("gift", [R["gift"]])
    return t[min(day, len(t)) - 1] + milestone_coins(day)


def sim_player(pt, days=60, seed=1):
    rng = random.Random(seed)
    coins, streak, earned, spent, level = 0, 0, 0, 0, 1
    ad_cap = B["ads"]["rewarded_daily_cap"]
    for d in range(days):
        day = 0
        sink = 0
        for _ in range(pt["levels_per_day"]):
            day += win_coins(pt, rng) + peak_bonus(level)
            # Performance bonus (perf.gd): score around the player's typical level, 0-100.
            perf = min(1.0, max(0.0, rng.gauss(pt.get("perf_score", 0.5), 0.15)))
            day += round(perf * B.get("perf", {}).get("max_coins", 0))
            # Tough boards: some fails end in a paid continue (the rest retry or watch the free ad).
            if level % 10 == 0 and rng.random() < pt.get("continue_super", 0):
                sink += P.get("continue_super_hard", P["continue"])
            elif level % 5 == 0 and rng.random() < pt.get("continue_hard", 0):
                sink += P.get("continue_hard", P["continue"])
            level += 1
        if rng.random() < pt.get("boosters_per_day", 0):
            sink += P["magnet"]
        if rng.random() < pt["daily_puzzle"]:
            day += R["daily_base"] + R["daily_per_streak_day"] * min(streak, R["daily_streak_cap"])
        # Play streak (streak.gd): the gift on open grows with consecutive
        # play days ("gift" = chance the player comes back and plays that day).
        if rng.random() < pt["gift"]:
            streak += 1
            day += streak_gift(streak)
        else:
            streak = 0
        day += min(ad_cap, int(pt["ads_per_day"] + rng.random())) * R["rewarded_ad"]
        coins += day
        earned += day
        if coins >= sink:
            coins -= sink; spent += sink
        want = int(pt["hints_used_per_day"] + rng.random())
        while want > 0 and coins >= P["hint"]:
            coins -= P["hint"]; spent += P["hint"]; want -= 1
    return {"earned_per_day": earned / days, "hints_affordable_per_day": earned / days / P["hint"], "end_coins": coins,
            "coins_per_level": (earned / days) / max(1, pt["levels_per_day"])}


def free_players():
    out = {}
    for name, pt in B["model"]["players"].items():
        runs = [sim_player(pt, seed=s) for s in range(20)]
        out[name] = {k: sum(r[k] for r in runs) / len(runs) for k in runs[0]}
    return out


# ---------------------------------------------------------------- 2. revenue model

def revenue(sc):
    fee = B["model"]["store_fee"]
    tier = B["price_tiers_usd"]
    plus_price = tier[next(p for p in B["products"] if p["id"] == "plus_month")["tier"]]
    pass_price = tier[next(p for p in B["products"] if p["id"] == "pass_season")["tier"]]
    d = sc["dau"] * 365
    s = {
        "Rewarded ads": d * sc["arpdau_rewarded"],
        "Ads between levels": d * sc["arpdau_interstitial"],
        "In-app purchases": d * sc["arpdau_iap"],
        "Bloom Plus": sc["plus_subs"] * plus_price * (1 - fee) * 12,
        "Season pass": sc["pass_buyers_month"] * pass_price * (1 - 0.30) * 12,
        "Brand albums": sc["brand_albums"] * sc["brand_fee"],
        "Carrier bundles": sc["carrier_usd"],
        "Web portals": sc["portal_usd"],
        "Schools": sc["schools"] * sc["school_fee"],
        "Licensing, team events": sc["licensing_usd"],
        "Merch": sc["merch_usd"],
    }
    return s


# ---------------------------------------------------------------- 3. rules

def check_rules(players, scen):
    tiers = B["price_tiers_usd"]
    prods = B["products"]
    for p in prods:
        need(p["tier"] in tiers, f"product {p['id']} has unknown tier {p['tier']}")
        need(p["kind"] in ("consumable", "once", "subscription", "once_per_season"), f"product {p['id']} has unknown kind")
        need(not p.get("grants", {}).get("random"), f"product {p['id']} gives a paid random reward (fairness rule 3)")
    packs = sorted([p for p in prods if p["kind"] == "consumable"], key=lambda p: tiers[p["tier"]])
    per_dollar = [p["grants"]["coins"] / tiers[p["tier"]] for p in packs]
    need(all(a < b for a, b in zip(per_dollar, per_dollar[1:])), "bigger coin packs must give more coins per dollar")
    month = next(p for p in prods if p["id"] == "plus_month"); year = next(p for p in prods if p["id"] == "plus_year")
    need(tiers[year["tier"]] < 12 * tiers[month["tier"]] * 0.6, "yearly Plus should cost under 60% of 12 months")
    need(tiers[next(p for p in prods if p["id"] == "remove_ads")["tier"]] < tiers[month["tier"]], "Remove Ads must cost less than a month of Plus")
    vals = list(tiers.values()); need(vals == sorted(vals), "price tiers must rise")
    # coin prices: bundles cheaper per item than singles, but not by more than 30%
    per = {"hint3": ("hint", 3), "hint10": ("hint", 10), "magnet3": ("magnet", 3), "xray3": ("xray", 3), "slide3": ("slide", 3)}
    for it in B["shop_items"]:
        if it["id"] in per:
            single, n = per[it["id"]]
            unit = it["price"] / n
            need(0.7 * P[single] <= unit < P[single], f"{it['id']} costs {unit:.0f} each vs {P[single]} single: keep bundles 0-30% off")
    need(P["continue"] <= P.get("continue_hard", P["continue"]) <= P.get("continue_super_hard", P["continue"]), "continues cost more on tougher boards")
    need(P.get("continue_hard", 0) > R.get("hard_bonus", 0) * 3, "a Hard continue must cost well over the Hard bonus (no coin loop)")
    a = B["ads"]
    need(a["interstitial_first_level"] >= 10, "no short ads before level 10")
    need(a["interstitial_every_levels"] >= 3, "short ads at most every 3 levels")
    need(a["interstitial_min_seconds"] >= 120, "short ads at least 2 minutes apart")
    need(not a["interstitial_after_loss"], "no short ad right after a loss")
    need(B["offers"]["max_per_day"] <= 1, "at most one offer a day")
    need(B["offers"]["never_under_13"], "no offers to children")
    f = B["fairness"]
    need(not f["competitive_boosters"] and not f["paid_random_rewards"] and not f["take_back_coins"], "fairness switches must stay off")
    need(not B["pass"]["buy_tiers"], "season pass tiers can't be bought")
    seen = {}
    for g, v in B["country_groups"].items():
        for c in v["countries"]:
            need(c not in seen, f"country {c} in two groups ({seen.get(c)}, {g})")
            seen[c] = g
    need(B["country_groups"]["gulf"]["factor"] >= 1.0, "Gulf prices should not be below the US tier")
    # free-player balance target: a daily casual player affords about one hint a day from play alone
    cas = players["casual"]["hints_affordable_per_day"]
    need(1.0 <= cas <= 3.0, f"casual free player affords {cas:.2f} hints a day; target 1 to 3")
    fan = players["fan"]["hints_affordable_per_day"]
    need(fan <= 20, f"fans earn {fan:.1f} hints a day: coins inflate")
    need(players["casual"]["end_coins"] <= 4000, f"casual free player sits on {players['casual']['end_coins']:.0f} coins after 60 days: prices too low")
    need(scen["low"] <= scen["mid"] <= scen["high"], "scenarios must rise low < mid < high")
    t = B["model"]["target_usd"]
    need(0.8 * t <= scen["mid"] <= 1.3 * t, f"mid scenario ${scen['mid']:,.0f} is far from the ${t:,.0f} target")


def main():
    players = free_players()
    streams = {k: revenue(v) for k, v in B["model"]["scenarios"].items()}
    totals = {k: sum(v.values()) for k, v in streams.items()}
    check_rules(players, totals)
    L = ["# Arrow Bloom economy report", "", "Generated by tools/economy_sim.py from game/balance.json.", "",
         "## Free players, 60 days, no purchases", "", "| Player type | Coins earned a day | Hints affordable a day | Coins left after 60 days |", "| --- | --- | --- | --- |"]
    for n, r in players.items():
        L.append(f"| {n} | {r['earned_per_day']:.0f} | {r['hints_affordable_per_day']:.1f} | {r['end_coins']:.0f} |")
    lvl = players["casual"]["coins_per_level"]
    L += ["", "## What things cost, in levels of play", "", f"A casual player earns about {lvl:.0f} coins a level (wins, Hard bonuses, daily puzzle, gift and videos counted in).", "",
          "| Item | Coins | Levels of play |", "| --- | --- | --- |"]
    rows = [(k, v) for k, v in P.items()] + [(i["id"], i["price"]) for i in B["shop_items"]] + [("theme " + k, v) for k, v in B["theme_prices"].items()]
    for k, v in rows:
        L.append(f"| {k} | {v} | {v / lvl:.1f} |")
    L += ["", "## Revenue model, US$ a year", "", "| Stream | Low | Mid | High |", "| --- | --- | --- | --- |"]
    for s in streams["mid"]:
        L.append(f"| {s} | {streams['low'][s]:,.0f} | {streams['mid'][s]:,.0f} | {streams['high'][s]:,.0f} |")
    L.append(f"| **Total** | **{totals['low']:,.0f}** | **{totals['mid']:,.0f}** | **{totals['high']:,.0f}** |")
    core = sum(streams["mid"][k] for k in ("Rewarded ads", "Ads between levels", "In-app purchases", "Bloom Plus", "Season pass"))
    L += ["", f"Core streams are {core / totals['mid']:.0%} of the mid scenario.", "", "## Rule checks", ""]
    L += [f"- FAIL: {p}" for p in problems] or ["- All rules pass."]
    report = "\n".join(L) + "\n"
    if "--out" in sys.argv:
        out = sys.argv[sys.argv.index("--out") + 1]
        os.makedirs(os.path.dirname(out) or ".", exist_ok=True)
        open(out, "w").write(report)
    print(report)
    print(f"ECONOMY problems={len(problems)}")
    if "--check" in sys.argv and problems:
        sys.exit(1)


if __name__ == "__main__":
    main()
