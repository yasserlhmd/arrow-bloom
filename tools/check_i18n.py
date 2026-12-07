#!/usr/bin/env python3
"""Fail if a translated string in the game scripts has no entry in a language file,
or if a translation changes the %-placeholders. Run from the repo root."""
import glob, json, re, sys
LIT = re.compile(r'(?:\btr|TranslationServer\.translate)\("((?:[^"\\]|\\.)*)"\)')
PH = re.compile(r'%(?:0?\d+)?[sdf%]')
keys = {}
for f in sorted(glob.glob("game/scripts/**/*.gd", recursive=True)):
    for n, line in enumerate(open(f, encoding="utf-8"), 1):
        for m in LIT.finditer(line):
            keys.setdefault(json.loads('"' + m.group(1) + '"'), f"{f}:{n}")
# Academy lesson text (English source in the lesson file).
for lj in sorted(glob.glob("game/academy/*.json")):
    for s in json.load(open(lj, encoding="utf-8")):
        for k in ("name", "sub", "ex"):
            keys.setdefault(s[k], f"{lj}:{s['id']}")
        for st in s["steps"]:
            keys.setdefault(st["t"], f"{lj}:{s['id']}")
bad = 0
for lf in sorted(glob.glob("game/i18n/*.json")):
    tr = json.load(open(lf, encoding="utf-8"))
    for k, where in keys.items():
        if k.strip() == "":
            continue
        if k not in tr:
            print(f"{lf}: missing {k!r} ({where})"); bad += 1
        elif PH.findall(k) != PH.findall(tr[k]):
            print(f"{lf}: placeholders differ for {k!r}"); bad += 1
print(f"i18n: {len(keys)} strings, {bad} problems")
sys.exit(1 if bad else 0)
