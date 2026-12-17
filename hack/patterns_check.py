#!/usr/bin/env python3
"""Check that docs/patterns.md and labs/ agree.

- Every lab directory (labs/<id>/lab.yml, not starting with "_") must be listed
  in the pattern index.
- Every pattern marked "available" must have a lab directory.
- A lab directory listed as "planned" or "idea" is reported, so the status
  gets updated when the lab lands.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
PATTERNS = ROOT / "docs" / "patterns.md"
# The lab cell is `id` or [`id`](../labs/id/); the pattern cell may be a link.
ROW = re.compile(r"^\|\s*S\d+\s*\|\s*\[?`([a-z0-9-]+)`(?:\]\([^)]*\))?\s*\|[^|]*\|\s*\**([a-z]+)\**\s*\|")

index = {}
for line in PATTERNS.read_text().splitlines():
    m = ROW.match(line)
    if m:
        index[m.group(1)] = m.group(2)

labs = sorted(p.parent.name for p in (ROOT / "labs").glob("*/lab.yml")
              if not p.parent.name.startswith("_"))

errors, notes = [], []
for lab in labs:
    if lab not in index:
        errors.append(f"labs/{lab} is not in the pattern index in docs/patterns.md")
    elif index[lab] != "available":
        notes.append(f"labs/{lab} exists but its pattern is '{index[lab]}'; mark it available once it passes `just cycle` (or `labs verify` on a deployed lab that shares fabric state)")
for lab, status in index.items():
    if status not in ("available", "planned", "idea"):
        errors.append(f"pattern {lab}: unknown status '{status}'")
    if status == "available" and lab not in labs:
        errors.append(f"pattern {lab} is marked available but labs/{lab} doesn't exist")

# Every lab in the index links to its folder, so readers can go straight to it.
text = PATTERNS.read_text()
for lab in labs:
    if lab in index and f"[`{lab}`](../labs/{lab}/)" not in text:
        errors.append(f"pattern index: link {lab} to its lab, as [`{lab}`](../labs/{lab}/)")

for n in notes:
    print(f"note: {n}")
for e in errors:
    print(f"error: {e}")
counts = {s: sum(1 for v in index.values() if v == s) for s in ("available", "planned", "idea")}
print(f"patterns: {len(index)} ({counts['available']} available, {counts['planned']} planned, {counts['idea']} idea); labs: {len(labs)}")
sys.exit(1 if errors else 0)
