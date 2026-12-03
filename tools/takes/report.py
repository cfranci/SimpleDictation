#!/usr/bin/env python3
"""Scores the archived dictation takes and writes REPORT.md beside them.

Reads ~/Library/Application Support/SimpleDictation/takes/*.json + .wav (written
by TakeArchive.swift when the `archiveTakes` default is on). Standard library
only. Nothing leaves this Mac. Run by hand or from the daily LaunchAgent.

What it flags, per take:
  fragment        under 1.5 s of audio (a released key mid-word; engines invent text)
  trailing-silence more than 2 s of silence at the end (decodes as "Yeah." / "Thank you.")
  sparse          under 1.2 words per second over 8 s+ (long thinking pauses)
  long            over 30 s (crosses an engine window seam)
  no-punct        25+ words with no sentence punctuation
  clipping        samples at full scale (input gain too hot)
  disagree        Whistle and Apple caption differ on 25%+ of words
and across takes:
  stitched        started within 45 s of the previous take ending (one message
                  dictated in several pieces, so capitalisation and joins break)
"""
import array, difflib, glob, json, math, os, re, sys, wave
from collections import Counter
from datetime import datetime, timezone

DIR = os.path.expanduser("~/Library/Application Support/SimpleDictation/takes")

def words(s):
    return re.findall(r"[a-z0-9']+", s.lower())

def audio_stats(path):
    try:
        w = wave.open(path, "rb")
        a = array.array("h"); a.frombytes(w.readframes(w.getnframes())); w.close()
    except Exception:
        return None
    if not a: return None
    fl = 320
    e = []
    for i in range(0, len(a) - fl, fl):
        s = sum(x * x for x in a[i:i + fl]) / fl
        e.append(10 * math.log10(s / (32768.0 ** 2) + 1e-12))
    if not e: return None
    se = sorted(e)
    floor, speech = se[len(se) // 10], se[len(se) * 9 // 10]
    thr = floor + 10
    voiced = [x > thr for x in e]
    # A voiced run must last 0.2 s to count, so a click does not hide a silent tail.
    solid = [i for i in range(len(voiced) - 9) if all(voiced[i:i + 10])]
    last = (solid[-1] + 9) if solid else 0
    first = solid[0] if solid else 0
    return {
        "snr": speech - floor,
        "trail": (len(e) - 1 - last) * 0.02,
        "lead": first * 0.02,
        "speech_ratio": sum(voiced) / len(voiced),
        "clipped": sum(1 for x in a if abs(x) >= 32760),
    }

def main():
    takes = []
    for jp in sorted(glob.glob(os.path.join(DIR, "*.json"))):
        try: m = json.load(open(jp))
        except Exception: continue
        m["_wav"] = jp[:-5] + ".wav"
        m["_name"] = os.path.basename(jp)[:-5]
        try: m["_t"] = datetime.fromisoformat(m["time"].replace("Z", "+00:00"))
        except Exception: m["_t"] = None
        takes.append(m)
    if not takes:
        print("no archived takes in", DIR); return
    rows, flagc, subs = [], Counter(), Counter()
    prev_end = None
    for m in takes:
        sec = float(m.get("seconds", 0))
        raw, cap = m.get("raw", ""), m.get("appleCaption", "")
        rw, cw = words(raw), words(cap)
        st = audio_stats(m["_wav"]) or {}
        flags = []
        if sec < 1.5: flags.append("fragment")
        if st.get("trail", 0) > 2: flags.append("trailing-silence")
        if sec >= 8 and len(rw) / max(sec, 0.1) < 1.2: flags.append("sparse")
        if sec > 30: flags.append("long")
        if len(rw) >= 25 and not re.search(r"[.?!]", raw.strip().rstrip(".?!")): flags.append("no-punct")
        if st.get("clipped", 0) > 20: flags.append("clipping")
        dis = None
        if rw and cw:
            sm = difflib.SequenceMatcher(None, rw, cw, autojunk=False)
            dis = 1 - sm.ratio()
            if dis >= 0.25 and len(rw) >= 4: flags.append("disagree")
            for tag, i1, i2, j1, j2 in sm.get_opcodes():
                if tag == "replace" and (i2 - i1) <= 3 and (j2 - j1) <= 3:
                    subs[(" ".join(rw[i1:i2]), " ".join(cw[j1:j2]))] += 1
        if m["_t"] and prev_end and 0 <= (m["_t"].timestamp() - sec - prev_end) < 45:
            flags.append("stitched")
        if m["_t"]: prev_end = m["_t"].timestamp()
        for f in flags: flagc[f] += 1
        rows.append((m, sec, st, dis, flags))

    total_bytes = sum(os.path.getsize(p) for p in glob.glob(os.path.join(DIR, "*")) if os.path.isfile(p))
    out = []
    out.append("# SimpleDictation take report")
    out.append("")
    out.append(f"Generated {datetime.now(timezone.utc).strftime('%Y-%m-%d %H:%M UTC')}. "
               f"{len(rows)} takes, {total_bytes / 1048576:.1f} MB on disk, "
               f"{sum(r[1] for r in rows) / 60:.1f} minutes of audio.")
    out.append("")
    out.append("## How often each problem shows up")
    out.append("")
    for f, c in flagc.most_common():
        out.append(f"- {f}: {c} of {len(rows)} takes ({100 * c // len(rows)}%)")
    ds = [r[3] for r in rows if r[3] is not None]
    if ds:
        out.append(f"- average Whistle vs Apple caption disagreement: {100 * sum(ds) / len(ds):.0f}% of words")
    out.append("")
    out.append("## Words the two engines keep disagreeing on (Whistle -> Apple caption)")
    out.append("")
    out.append("Neither engine is ground truth. Repeated pairs are candidates for the keyword list or the dictionary.")
    out.append("")
    for (a, b), c in subs.most_common(30):
        if c >= 2 or len(rows) < 40:
            out.append(f"- `{a}` -> `{b}` ({c})")
    out.append("")
    out.append("## Worst takes (most flags, newest first)")
    out.append("")
    worst = sorted(rows, key=lambda r: (-len(r[4]), r[0]["_name"]), reverse=False)[:15]
    for m, sec, st, dis, flags in worst:
        if not flags: continue
        out.append(f"### {m['_name']}  ({sec:.1f}s, {m.get('mic', '?')}, {', '.join(flags)})")
        out.append(f"- Whistle: {m.get('raw', '')}")
        out.append(f"- Apple caption: {m.get('appleCaption', '')}")
        if st: out.append(f"- audio: speech/noise gap {st['snr']:.0f} dB, trailing silence {st['trail']:.1f}s, speech {100 * st['speech_ratio']:.0f}% of the take")
        out.append("")
    path = os.path.join(DIR, "REPORT.md")
    open(path, "w").write("\n".join(out) + "\n")
    os.chmod(path, 0o600)
    print("wrote", path)

if __name__ == "__main__":
    main()
