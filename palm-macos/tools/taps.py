#!/usr/bin/env python3
"""Summarises a PALM tap recording: the short jolts in each step and how they differ.

Usage: taps.py [recording.csv] [--windows]
Without a file it takes the newest one in ~/Library/Application Support/PALM/recordings.
"""
import csv, glob, math, os, sys

GAP = 5  # readings (about 50 ms) of calm that end a jolt


def norm(v):
    return math.sqrt(sum(x * x for x in v))


def mean(vectors):
    return [sum(c) / len(vectors) for c in zip(*vectors)]


def angle(a, b):
    if not norm(a) or not norm(b):
        return 0.0
    return math.degrees(math.acos(max(-1, min(1, sum(x * y for x, y in zip(a, b)) / norm(a) / norm(b)))))


def read(path):
    with open(path, newline="") as f:
        return [dict(n=int(r["n"]), t=float(r["t"]), step=r["step"], go=r["go"] == "1", held=r["held"] == "1",
                     g=[float(r[k]) for k in ("gx", "gy", "gz")], a=[float(r[k]) for k in ("ax", "ay", "az")])
                for r in csv.DictReader(f)]


def jolts(rows):
    """The jolts of the acting part of each step, with the threshold used."""
    for i, r in enumerate(rows):
        r["d"] = norm([x - y for x, y in zip(r["a"], rows[i - 1]["a"])]) if i else 0.0
    calm = [r for r in rows if r["step"] == "rest" and r["go"]] or rows[:100]
    bias = mean([r["g"] for r in calm])
    noise = sorted(r["d"] for r in calm)[int(0.99 * (len(calm) - 1))]
    threshold = max(0.12, 5 * noise)
    groups = []
    for i, r in enumerate(rows):
        if not r["go"] or r["d"] <= threshold:
            continue
        if groups and i - groups[-1][1] <= GAP and rows[groups[-1][0]]["step"] == r["step"]:
            groups[-1][1] = i
        else:
            groups.append([i, i])
    found = []
    for first, last in groups:
        part = rows[first:last + 1]
        before = [r["a"] for r in rows[max(0, first - 12):max(0, first - 2)]] or [part[0]["a"]]
        after = [r["a"] for r in rows[last + 10:last + 20]] or [part[-1]["a"]]
        quiet = rows[max(0, first - 20):max(0, first - 2)]
        found.append(dict(
            first=first, step=part[0]["step"], t=part[0]["t"], length=last - first + 1,
            peak=max(r["d"] for r in part),
            swing=max(abs(norm(r["a"]) - 1) for r in part),
            gyro=max(norm([x - b for x, b in zip(r["g"], bias)]) for r in part),
            tilt=angle(mean(before), mean(after)),
            quiet=sum(r["d"] for r in quiet) / len(quiet) if quiet else 0.0,
            held=any(r["held"] for r in rows[max(0, first - 20):last + 21])))
    return found, threshold


def spread(values):
    s = sorted(values)
    return "%.2f/%.2f/%.2f" % (s[0], s[len(s) // 2], s[-1])


def report(rows, windows=False):
    found, threshold = jolts(rows)
    out = ["%d readings, %.1f s, threshold %.3f g" % (len(rows), rows[-1]["t"], threshold),
           "columns: t length peak_step_g swing_g gyro_dps tilt_deg calm_before held"]
    for step in dict.fromkeys(r["step"] for r in rows):
        mine = [j for j in found if j["step"] == step]
        out.append("== %s: %d jolts" % (step, len(mine)))
        if not mine:
            continue
        out.append("min/median/max  peak %s  swing %s  gyro %s  tilt %s  length %s  held %d" % (
            spread([j["peak"] for j in mine]), spread([j["swing"] for j in mine]), spread([j["gyro"] for j in mine]),
            spread([j["tilt"] for j in mine]), spread([j["length"] for j in mine]), sum(j["held"] for j in mine)))
        if len(mine) > 1:
            out.append("gaps s: " + " ".join("%.2f" % (b["t"] - a["t"]) for a, b in zip(mine, mine[1:])))
        for j in mine[:30]:
            out.append("%.2f %d %.2f %.2f %.0f %.1f %.3f %d" % (
                j["t"], j["length"], j["peak"], j["swing"], j["gyro"], j["tilt"], j["quiet"], j["held"]))
        if windows:
            for j in mine[:2]:
                out.append("window at %.2f: ax ay az |gyro| held" % j["t"])
                for r in rows[max(0, j["first"] - 3):j["first"] + 14]:
                    out.append("%.3f %.3f %.3f %.0f %d" % (*r["a"], norm(r["g"]), r["held"]))
    return "\n".join(out)


if __name__ == "__main__":
    names = [a for a in sys.argv[1:] if not a.startswith("--")]
    if not names:
        folder = os.path.expanduser("~/Library/Application Support/PALM/recordings")
        names = sorted(glob.glob(os.path.join(folder, "taps-*.csv")))[-1:]
    if not names:
        sys.exit("No recording yet.")
    print(names[0])
    print(report(read(names[0]), windows="--windows" in sys.argv))
