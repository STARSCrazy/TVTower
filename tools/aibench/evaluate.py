#!/usr/bin/env python3
"""Evaluate TVTower AI benchmark CSVs (see README.md).

Usage:
  python tools/aibench/evaluate.py <csv...> [--days 14,28] [--group script,skill,styles] [--per-metric]
  python tools/aibench/evaluate.py --selftest

--per-metric (two groups only): the paired per-game difference of every
score z-metric (and its weighted share of the score) and of raw values
(money, credit, reach, contracts, outages, ...), to see which metric
decides the score.

Per game (run) and checkpoint day every metric is turned into a z-score
among the players of that game (the opponents are the reference):

  score = 0.30 z(netWorth) + 0.20 z(primeShare) + 0.10 z(totalShare)
        + 0.15 z(image) + 0.10 z(reach) + 0.15 z(bettyLove)
        - 1 per bankruptcy (up to that day)

Players are grouped (default: script, skill, styles). Within a game the
scores of a group's players are averaged first, so every game is one
sample (players of one game are not independent). The table shows the
mean over games with a 95 % confidence interval (Student t). When exactly
two groups meet in every game, their paired per-game difference is
printed too - that is the number to judge "A is stronger than B".

Invalid runs are left out and counted in the output. Rule: a run counts
only if it ended normally (exit code 0, no timeout) and reached its target
day - a crashed or hung run is dropped completely, even if its CSV covers
the evaluated day (a crash may come from the AI's own state, so its early
days are not trusted either). The validity comes from runs.csv next to the
CSV (written by run_series.ps1; older files without a "valid" column:
exitCode 0 and timedOut 0). In addition a game is skipped at a day for
which it has fewer than 4 player rows.
"""

import argparse
import csv
import math
import os
import sys
from collections import defaultdict

WEIGHTS = {
    "netWorth": 0.30,
    "primeShare": 0.20,
    "totalShare": 0.10,
    "image": 0.15,
    "reach": 0.10,
    "bettyLove": 0.15,
}
BANKRUPTCY_PENALTY = 1.0
PLAYERS = 4

# two-sided 95 % quantiles of Student's t distribution
T_975 = {1: 12.706, 2: 4.303, 3: 3.182, 4: 2.776, 5: 2.571, 6: 2.447, 7: 2.365,
         8: 2.306, 9: 2.262, 10: 2.228, 11: 2.201, 12: 2.179, 13: 2.160, 14: 2.145,
         15: 2.131, 16: 2.120, 17: 2.110, 18: 2.101, 19: 2.093, 20: 2.086, 21: 2.080,
         22: 2.074, 23: 2.069, 24: 2.064, 25: 2.060, 26: 2.056, 27: 2.052, 28: 2.048,
         29: 2.045, 30: 2.042, 40: 2.021, 60: 2.000, 120: 1.980}


def t_quantile(df):
    if df < 1:
        return float("nan")
    if df in T_975:
        return T_975[df]
    keys = sorted(T_975)
    if df > keys[-1]:
        return 1.960
    lower = max(k for k in keys if k < df)
    upper = min(k for k in keys if k > df)
    # interpolate linearly in 1/df
    f = (1 / lower - 1 / df) / (1 / lower - 1 / upper)
    return T_975[lower] + f * (T_975[upper] - T_975[lower])


def z_scores(values):
    """z-scores with the population standard deviation; all 0 if no spread"""
    n = len(values)
    if n == 0:
        return []
    mean = sum(values) / n
    std = math.sqrt(sum((v - mean) ** 2 for v in values) / n)
    if std == 0:
        return [0.0] * n
    return [(v - mean) / std for v in values]


def mean_ci(samples):
    """mean and half width of the 95 % confidence interval"""
    n = len(samples)
    if n == 0:
        return float("nan"), float("nan")
    mean = sum(samples) / n
    if n < 2:
        return mean, float("nan")
    var = sum((s - mean) ** 2 for s in samples) / (n - 1)
    return mean, t_quantile(n - 1) * math.sqrt(var / n)


def game_scores(rows):
    """rows: the players of one game at one day -> list of scores"""
    z = {key: z_scores([float(r[key]) for r in rows]) for key in WEIGHTS}
    scores = []
    for i, r in enumerate(rows):
        s = sum(WEIGHTS[key] * z[key][i] for key in WEIGHTS)
        s -= BANKRUPTCY_PENALTY * int(r.get("bankruptcies") or 0)
        scores.append(s)
    return scores


def run_validity(runs_csv):
    """runs.csv of run_series.ps1 -> {run: (valid, reason)}; {} if missing"""
    if not os.path.exists(runs_csv):
        return {}
    result = {}
    with open(runs_csv, newline="", encoding="utf-8-sig") as f:
        for r in csv.DictReader(f):
            if r.get("valid") not in (None, ""):
                valid = r["valid"].strip() == "1"
                reason = r.get("reason") or ""
            else:
                exit_code = (r.get("exitCode") or "").strip()
                timed_out = (r.get("timedOut") or "0").strip() == "1"
                valid = exit_code == "0" and not timed_out
                reason = "timeout" if timed_out else f"exit {exit_code or '?'}"
            # a later line for the same run (re-run) wins
            result[r["run"].strip()] = (valid, "" if valid else reason)
    return result


def load(files):
    """rows of all files without the runs that runs.csv (next to each file)
    marks invalid. Returns rows and the excluded runs (file, run, reason)."""
    rows = []
    excluded = []
    for index, path in enumerate(files):
        runs = run_validity(os.path.join(os.path.dirname(os.path.abspath(path)), "runs.csv"))
        seen_invalid = set()
        with open(path, newline="", encoding="utf-8-sig") as f:
            for r in csv.DictReader(f):
                valid, reason = runs.get(r["run"].strip(), (True, ""))
                if not valid:
                    if r["run"] not in seen_invalid:
                        seen_invalid.add(r["run"])
                        excluded.append((path, r["run"], reason))
                    continue
                r["_game"] = (index, r["run"])
                rows.append(r)
    return rows, excluded


def evaluate(rows, day, group_keys):
    """returns {group: {...stats...}}, paired difference or None"""
    games = defaultdict(list)
    for r in rows:
        if int(r["day"]) == day:
            games[r["_game"]].append(r)
    # games without all players at this day are not comparable
    incomplete = sorted(g for g, grows in games.items() if len(grows) != PLAYERS)
    for g in incomplete:
        del games[g]

    per_game = defaultdict(dict)  # group -> game -> mean score
    wins = defaultdict(int)
    players = defaultdict(int)
    ranks = defaultdict(list)
    for game, grows in games.items():
        grows.sort(key=lambda r: int(r["player"]))
        scores = game_scores(grows)
        order = sorted(range(len(scores)), key=lambda i: -scores[i])
        collected = defaultdict(list)
        for rank, i in enumerate(order, 1):
            g = tuple(grows[i][k] for k in group_keys)
            collected[g].append(scores[i])
            players[g] += 1
            ranks[g].append(rank)
            if rank == 1:
                wins[g] += 1
        for g, s in collected.items():
            per_game[g][game] = sum(s) / len(s)

    result = {}
    for g, by_game in per_game.items():
        mean, ci = mean_ci(list(by_game.values()))
        result[g] = {"games": len(by_game), "players": players[g], "mean": mean, "ci": ci,
                     "wins": wins[g], "rank": sum(ranks[g]) / len(ranks[g])}

    paired = None
    if len(per_game) == 2:
        a, b = sorted(per_game)
        common = sorted(set(per_game[a]) & set(per_game[b]))
        if common:
            diffs = [per_game[a][game] - per_game[b][game] for game in common]
            mean, ci = mean_ci(diffs)
            paired = {"a": a, "b": b, "games": len(common), "mean": mean, "ci": ci}
    return len(games), result, paired, incomplete


RAW_METRICS = ["netWorth", "money", "credit", "reach", "primeShare", "totalShare", "image", "bettyLove",
               "contractsDone", "contractsFailed", "outageHours", "bankruptcies", "luaErrors", "aiTickMs"]


def per_metric(rows, day, group_keys):
    """paired per-game differences (first group - second) per metric:
    {"z": {metric: (mean, ci)}, "raw": {metric: (mean, ci)}, "a", "b", "games"};
    None unless exactly two groups meet in every game"""
    games = defaultdict(list)
    for r in rows:
        if int(r["day"]) == day:
            games[r["_game"]].append(r)
    zdiff = defaultdict(list)
    rawdiff = defaultdict(list)
    groups = set()
    for game, grows in games.items():
        if len(grows) != PLAYERS:
            continue
        z = {key: z_scores([float(r[key]) for r in grows]) for key in WEIGHTS}
        by_group = defaultdict(list)
        for i, r in enumerate(grows):
            by_group[tuple(r[k] for k in group_keys)].append(i)
        groups.update(by_group)
        if len(by_group) != 2:
            return None
        a, b = sorted(by_group)
        def gmean(values, idx):
            return sum(values[i] for i in idx) / len(idx)
        for key in WEIGHTS:
            zdiff[key].append(gmean(z[key], by_group[a]) - gmean(z[key], by_group[b]))
        for key in RAW_METRICS:
            if key in grows[0] and grows[0][key] not in (None, ""):
                values = [float(r[key]) for r in grows]
                rawdiff[key].append(gmean(values, by_group[a]) - gmean(values, by_group[b]))
    if len(groups) != 2:
        return None
    a, b = sorted(groups)
    return {"a": a, "b": b, "games": len(zdiff[next(iter(WEIGHTS))]),
            "z": {k: mean_ci(v) for k, v in zdiff.items()},
            "raw": {k: mean_ci(v) for k, v in rawdiff.items()}}


def print_per_metric(day, pm):
    if pm is None:
        print(f"  day {day}: --per-metric needs exactly two groups per game")
        return
    a, b = "/".join(pm["a"]), "/".join(pm["b"])
    print(f"  per metric, {a} - {b}, {pm['games']} games:")
    for key, (mean, ci) in pm["z"].items():
        sig = " *" if abs(mean) > ci else ""
        print(f"    z({key:<11}) {mean:+.3f} +- {ci:.3f}  -> score {WEIGHTS[key] * mean:+.3f}{sig}")
    for key, (mean, ci) in pm["raw"].items():
        sig = " *" if abs(mean) > ci else ""
        print(f"    {key:<15} {mean:+.6g} +- {ci:.4g}{sig}")


def print_table(day, game_count, result, paired, group_keys, incomplete=()):
    print(f"\n=== day {day}: {game_count} games ===")
    if incomplete:
        print(f"  skipped {len(incomplete)} games without {PLAYERS} player rows at this day: "
              + ", ".join(f"run {g[1]}" for g in incomplete))
    if not result:
        print("  (no rows for this day)")
        return
    label_width = max(len("/".join(g)) for g in result)
    label_width = max(label_width, len("/".join(group_keys)))
    print(f"  {'/'.join(group_keys):<{label_width}}  games players   score  +-95%CI   wins  avg rank")
    for g in sorted(result, key=lambda g: -result[g]["mean"]):
        s = result[g]
        print(f"  {'/'.join(g):<{label_width}}  {s['games']:5d} {s['players']:7d} {s['mean']:7.3f}  {s['ci']:7.3f}  {s['wins']:5d}  {s['rank']:8.2f}")
    if paired:
        if math.isnan(paired["ci"]):
            verdict = "too few games"
        elif abs(paired["mean"]) > paired["ci"]:
            verdict = "significant"
        else:
            verdict = "not significant"
        print(f"  paired difference {'/'.join(paired['a'])} - {'/'.join(paired['b'])}: "
              f"{paired['mean']:.3f} +- {paired['ci']:.3f} over {paired['games']} games ({verdict})")


def selftest():
    def approx(a, b, eps=1e-6):
        assert abs(a - b) < eps, f"{a} != {b}"

    # z-scores: population std
    z = z_scores([1, 2, 3, 4])
    approx(z[0], -1.5 / math.sqrt(1.25))
    approx(sum(z), 0)
    assert z_scores([5, 5, 5, 5]) == [0, 0, 0, 0]

    # CI with Student t: n = 4, mean 2.5, s = 1.290994
    mean, ci = mean_ci([1, 2, 3, 4])
    approx(mean, 2.5)
    approx(ci, 3.182 * math.sqrt((5 / 3) / 4))
    approx(t_quantile(35), 2.042 + (1 / 30 - 1 / 35) / (1 / 30 - 1 / 40) * (2.021 - 2.042))
    approx(t_quantile(1000), 1.960)

    # score of one game: one player best in everything
    def row(player, script, value, bankrupt=0):
        r = {"run": "1", "day": "14", "player": str(player), "script": script, "skill": "normal",
             "styles": "-", "bankruptcies": str(bankrupt), "_game": (0, "1")}
        for key in WEIGHTS:
            r[key] = str(value)
        return r

    rows = [row(1, "A", 4), row(2, "B", 1), row(3, "A", 3), row(4, "B", 2, bankrupt=1)]
    scores = game_scores(rows)
    zz = z_scores([4, 1, 3, 2])
    approx(scores[0], sum(WEIGHTS.values()) * zz[0])
    approx(scores[3], sum(WEIGHTS.values()) * zz[3] - 1)

    # grouping: per-game group means, wins and paired difference
    rows2 = [dict(r, _game=(0, "2"), run="2") for r in rows]
    game_count, result, paired, incomplete = evaluate(rows + rows2, 14, ["script"])
    assert game_count == 2 and not incomplete
    a = result[("A",)]
    approx(a["mean"], (scores[0] + scores[2]) / 2)
    approx(a["ci"], 0)  # identical games -> no spread
    assert a["wins"] == 2 and a["games"] == 2 and a["players"] == 4
    approx(paired["mean"], (scores[0] + scores[2]) / 2 - (scores[1] + scores[3]) / 2)

    # a game missing a player row at the day is skipped
    game_count, result, paired, incomplete = evaluate(rows + rows2[:3], 14, ["script"])
    assert game_count == 1 and incomplete == [(0, "2")]

    # runs marked invalid in runs.csv are excluded (new and old runs.csv format)
    import tempfile
    with tempfile.TemporaryDirectory() as tmp:
        data = os.path.join(tmp, "series.csv")
        fields = ["run", "day", "player", "script", "skill", "styles", "bankruptcies"] + list(WEIGHTS)
        with open(data, "w", newline="", encoding="utf-8") as f:
            w = csv.DictWriter(f, fieldnames=fields, extrasaction="ignore")
            w.writeheader()
            for run in ("1", "2", "3"):
                for r in rows:
                    w.writerow(dict(r, run=run))
        runs = os.path.join(tmp, "runs.csv")
        with open(runs, "w", encoding="utf-8") as f:
            f.write("run,rotate,seed,exitCode,seconds,errorLines,timedOut,lastDay,valid,reason,config\n")
            f.write("1,0,1,0,80,0,0,14,1,,a.xml\n")
            f.write("2,0,1,-1073741819,40,3,0,6,0,exit -1073741819,b.xml\n")
            f.write("3,0,1,,7200,0,1,9,0,timeout,c.xml\n")
        loaded, excluded = load([data])
        assert {r["run"] for r in loaded} == {"1"}
        assert [(e[1], e[2]) for e in excluded] == [("2", "exit -1073741819"), ("3", "timeout")]
        with open(runs, "w", encoding="utf-8") as f:
            f.write("run,rotate,seed,exitCode,seconds,errorLines,timedOut,config\n")
            f.write("1,0,1,0,80,0,0,a.xml\n2,0,1,-1073741819,40,3,0,b.xml\n3,0,1,,7200,0,1,c.xml\n")
        loaded, excluded = load([data])
        assert {r["run"] for r in loaded} == {"1"} and len(excluded) == 2
    # per metric: A is best in every metric -> positive z differences
    pm = per_metric(rows + rows2, 14, ["script"])
    assert pm["a"] == ("A",) and pm["games"] == 2
    approx(pm["z"]["netWorth"][0], (zz[0] + zz[2]) / 2 - (zz[1] + zz[3]) / 2)
    approx(pm["raw"]["netWorth"][0], (4 + 3) / 2 - (1 + 2) / 2)
    approx(pm["raw"]["bankruptcies"][0], 0 - 0.5)
    # the weighted z differences add up to the score difference
    _, _, paired2, _ = evaluate(rows + rows2, 14, ["script"])
    approx(sum(WEIGHTS[k] * pm["z"][k][0] for k in WEIGHTS) - BANKRUPTCY_PENALTY * pm["raw"]["bankruptcies"][0],
           paired2["mean"])
    print("selftest ok")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("csv", nargs="*")
    parser.add_argument("--days", default="14,28", help="checkpoint days, e.g. 14,28")
    parser.add_argument("--group", default="script,skill,styles", help="CSV columns forming a group")
    parser.add_argument("--selftest", action="store_true")
    parser.add_argument("--per-metric", action="store_true", help="paired difference per metric (two groups)")
    args = parser.parse_args()

    if args.selftest:
        selftest()
        return 0
    if not args.csv:
        parser.error("no CSV given")

    rows, excluded = load(args.csv)
    group_keys = [k.strip() for k in args.group.split(",") if k.strip()]
    print(f"score = " + " + ".join(f"{w:.2f} z({k})" for k, w in WEIGHTS.items()) + " - 1 per bankruptcy")
    print(f"excluded {len(excluded)} invalid runs (crash, timeout or incomplete; see runs.csv)")
    for path, run, reason in excluded:
        print(f"  {os.path.basename(path)} run {run}: {reason}")
    for day in [int(d) for d in args.days.split(",") if d.strip()]:
        game_count, result, paired, incomplete = evaluate(rows, day, group_keys)
        print_table(day, game_count, result, paired, group_keys, incomplete)
        if args.per_metric:
            print_per_metric(day, per_metric(rows, day, group_keys))
    return 0


if __name__ == "__main__":
    sys.exit(main())
