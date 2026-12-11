#!/usr/bin/env bash
# test_fact_marks_and_not_read.sh — known-pair lanes for SPEC §8 (fact-line marks) and §5 (not-read).
#
# WHY
#   §8: a wiki that pulls facts from several sources needs three things written down, per line:
#   where a fact came from, where two sources disagree, and what a value was before it changed.
#   fw checks only that each mark carries its parts (a source, a date). It never decides which
#   lines are facts or which side of a disagreement is right, so every positive lane below has a
#   control that must stay silent.
#   §5: a .md fw could not read used to be indexed like an empty file. A missing document then
#   read as a document that says nothing. Now it is listed as ⚠not-read and sync/check/doctor
#   exit non-zero while it remains.
#
# Run against another engine: FW=/path/to/fw.py FWN=/path/to/fw_normalize.py bash this.sh
# (that is how the "red on main" column of the PR was produced).

set -u
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FW="${FW:-$REPO/bin/fw.py}"
FWN="${FWN:-$REPO/bin/fw_normalize.py}"
pass=0; fail=0
_t() { if [ "$2" = "$3" ]; then echo "✅ $1"; pass=$((pass+1)); else echo "❌ $1 — got [$3] want [$2]"; fail=$((fail+1)); fi }
_has() { case "$1" in *"$2"*) echo yes ;; *) echo no ;; esac; }

# ---------------------------------------------------------------- §8 fact-line marks
d=$(mktemp -d)
( cd "$d" && python3 "$FW" init >/dev/null 2>&1 )
mkdir -p "$d/facts"
cat > "$d/facts/price_2026-12-01.md" <<'EOF'
---
type: fact
description: per-fact page, one bullet without a source
provenance: per-fact
---
- Offer price is 44 per share (src: amendment-2 @ 2024-05-13) — WAS: 42 UNTIL 2024-05-13 (src: merger-agreement @ 2024-03-01)
- Closing is expected in Q4
- The filing index lives on a URL with an at-sign (src: https://example.org/@filings/index @ 2024-05-13)
EOF
cat > "$d/facts/ebitda_2026-12-02.md" <<'EOF'
---
type: fact
description: two conflict lines and two history lines, one of each malformed
---
- CONFLICT: adjusted EBITDA 120 (src: analyst-note @ 2024-06-01) vs 98 (src: 10-k-fy2023 @ 2024-02-28)
- CONFLICT: headcount 1,700 per the deck vs 1,750 (src: 10-k-fy2023)
- WAS: 3 board seats UNTIL 2024-05-13 (src: proxy-2023)
- WAS: 5 percent fee until last spring
- A bullet with no source here is fine: this page did not opt in to per-fact provenance.
It was: fine, lowercase "was:" in prose is not the mark.
Quoting the grammar inline is fine too: `CONFLICT: a vs b` and `WAS: x UNTIL y`.
```
- CONFLICT: inside a fence is an example, not a mark
- WAS: neither is this
```
EOF
lint="$(cd "$d" && python3 "$FW" lint 2>&1)"

_t "F1 per-fact page: a bullet without (src: …) is reported"        "yes" "$(_has "$lint" 'price_2026-12-01.md:L7: fact-without-src')"
_t "F2 control — the sourced bullet on that page is not reported"   "no"  "$(_has "$lint" 'price_2026-12-01.md:L6:')"
_t "F3 CONFLICT with one source is reported"                        "yes" "$(_has "$lint" 'ebitda_2026-12-02.md:L6: conflict-needs-two-sources')"
_t "F4 control — CONFLICT with two sources is not reported"         "no"  "$(_has "$lint" 'ebitda_2026-12-02.md:L5:')"
_t "F5 WAS without UNTIL date + src is reported"                    "yes" "$(_has "$lint" 'ebitda_2026-12-02.md:L8: was-needs-UNTIL-date-and-src')"
_t "F6 control — a well-formed WAS is not reported"                 "no"  "$(_has "$lint" 'ebitda_2026-12-02.md:L7:')"
_t "F7 control — no opt-in, so an unsourced bullet is not reported" "no"  "$(_has "$lint" 'ebitda_2026-12-02.md:L9:')"
_t "F8 control — prose, inline code and fences are not marks"       "no"  "$(_has "$lint" 'ebitda_2026-12-02.md:L1')"
_t "F9 open CONFLICT lines are counted (2 real, fenced ones not)"   "yes" "$(_has "$lint" 'open CONFLICT lines: 2')"
_t "F10 fact-line issues counted: 3 in 2 files"                     "yes" "$(_has "$lint" 'fact-line issues: 3 in 2 file(s)')"
( cd "$d" && python3 "$FW" lint >/dev/null 2>&1 ); _t "F11 lint stays report-only (exit 0)" "0" "$?"

# cross-family review R1 (codex) — each case is the reviewer's own failing input, with its control
cat > "$d/facts/edge_2026-12-05.md" <<'EOF'
---
type: fact
description: codex R1 cases
provenance: per-fact # every bullet needs a source
---
- impossible date (src: ledger @ 2026-02-31)
- a URL with an at-sign is a fine ref (src: https://example.org/@team/post @ 2026-01-05)
- WAS: 7 UNTIL 2026-99-01 (src: proxy) and the next clause is fine (src: proxy)
- CONFLICT: a (src: x) vs b (src: y); CONFLICT: c vs d
- this one has no source at all
````
```
CONFLICT: inside a four-backtick fence
````
Inline ``CONFLICT: a ` b`` is code too.
EOF
lint="$(cd "$d" && python3 "$FW" lint 2>&1)"
_t "C1 an impossible calendar date in (src: … @ date) is not a source"  "yes" "$(_has "$lint" 'edge_2026-12-05.md:L6: fact-without-src')"
_t "C2 control — a URL ref containing @ is a source"                    "no"  "$(_has "$lint" 'edge_2026-12-05.md:L7:')"
_t "C2b control — same on a page that plainly opted in"                "no"  "$(_has "$lint" 'price_2026-12-01.md:L8:')"
_t "C3 WAS with an impossible UNTIL date is reported"                   "yes" "$(_has "$lint" 'edge_2026-12-05.md:L8: was-needs-UNTIL-date-and-src')"
_t "C4 the second CONFLICT on a line is checked on its own"             "yes" "$(_has "$lint" 'edge_2026-12-05.md:L9: conflict-needs-two-sources')"
_t "C5 opt-in with a trailing YAML comment still opts in"              "yes" "$(_has "$lint" 'edge_2026-12-05.md:L10: fact-without-src')"
_t "C6 control — four-backtick fence and double-backtick span are code" "nono" "$(_has "$lint" 'edge_2026-12-05.md:L13')$(_has "$lint" 'edge_2026-12-05.md:L15')"
cat > "$d/facts/scalar_2026-12-06.md" <<'EOF'
---
type: fact
description: |
  provenance: per-fact
---
- an indented provenance line belongs to the description, so this page did not opt in
EOF
lint="$(cd "$d" && python3 "$FW" lint 2>&1)"
_t "C7 control — provenance inside a block scalar does not opt in"      "no"  "$(_has "$lint" 'scalar_2026-12-06.md:L6')"

# cross-family review R2 (codex)
cat > "$d/facts/r2_2026-12-07.md" <<'EOF'
---
type: fact
description: codex R2 cases
provenance: per-fact
---
- an at-sign with no ref is not a source (src: @ 2026-01-05)
- a date that is not a date is not a source (src: ledger @ yesterday)
- WAS: 7; WAS: 8 UNTIL 2026-01-05 (src: x) and the fact itself (src: y)
- renamed in the last century (src: registry) WAS: Old Name UNTIL 1999-12-31 (src: registry)
EOF
lint="$(cd "$d" && python3 "$FW" lint 2>&1)"
_t "D1 (src: @ date) with no ref is not a source"                     "yes" "$(_has "$lint" 'r2_2026-12-07.md:L6: fact-without-src')"
_t "D2 (src: ref @ not-a-date) is not a source"                       "yes" "$(_has "$lint" 'r2_2026-12-07.md:L7: fact-without-src')"
_t "D3 a later WAS does not lend its UNTIL/src to an earlier one"     "yes" "$(_has "$lint" 'r2_2026-12-07.md:L8: was-needs-UNTIL-date-and-src')"
_t "D4 control — a real date before 2000 is a valid UNTIL date"       "no"  "$(_has "$lint" 'r2_2026-12-07.md:L9:')"

# ---------------------------------------------------------------- §5 not-read
w=$(mktemp -d)
( cd "$w" && python3 "$FW" init >/dev/null 2>&1 )
mkdir -p "$w/notes"
printf -- '---\ntype: note\ndescription: 한글 설명이 있는 정상 UTF-8 파일\ndate: 2026-12-01\n---\n본문\n' > "$w/notes/ok_2026-12-01.md"
( cd "$w" && python3 "$FW" sync --write >/dev/null 2>&1 ); _t "R0 control — clean wiki: sync --write exits 0" "0" "$?"
( cd "$w" && python3 "$FW" check >/dev/null 2>&1 ); _t "R1 control — clean wiki: check exits 0" "0" "$?"
( cd "$w" && python3 "$FW" doctor >/dev/null 2>&1 ); _t "R2 control — clean wiki: doctor exits 0" "0" "$?"

# a legacy-codepage export (latin-1 é) and a dangling link, both named .md
printf -- '---\ntype: note\ndescription: caf\xe9 export\n---\n' > "$w/notes/export_2026-12-02.md"
ln -s "$w/notes/gone.md" "$w/notes/dangling_2026-12-03.md"
# a UTF-16LE export: ASCII text in UTF-16 is *valid* UTF-8 full of NUL bytes, so only the NUL test catches it
python3 -c "import sys; open(sys.argv[1],'wb').write('---\ntype: note\ndescription: utf16 export\n---\n'.encode('utf-16-le'))" "$w/notes/utf16_2026-12-04.md"
( cd "$w" && python3 "$FW" sync --write >/dev/null 2>&1 ); _t "R3 sync --write exits non-zero while a file is not read" "1" "$?"
idx="$(cat "$w/INDEX.md")"
_t "R4 index lists the undecodable file as ⚠not-read"               "yes" "$(_has "$idx" 'export_2026-12-02.md) (2026-12-02) ⚠not-read(undecodable)')"
_t "R5 index lists the dangling link as ⚠not-read"                  "yes" "$(_has "$idx" 'dangling_2026-12-03.md) (2026-12-03) ⚠not-read(unreadable)')"
_t "R5b index lists a UTF-16 export (NUL bytes) as ⚠not-read"     "yes" "$(_has "$idx" 'utf16_2026-12-04.md) (2026-12-04) ⚠not-read(undecodable)')"
_t "R6 control — the readable UTF-8 file is not marked"             "no"  "$(_has "$(grep 'ok_2026-12-01' "$w/INDEX.md")" 'not-read')"
_t "R7 llms.txt (the agent-read surface) carries it too"            "yes" "$(_has "$(cat "$w/llms.txt")" '[not-read: undecodable]')"
# R1 (codex): the index shows the newest FW_PER_SECTION (default 5) per section; an OLD not-read file
# must not fall off that cut, or the gap vanishes from the very page readers open first.
mkdir -p "$w/old"
for i in 1 2 3 4 5 6; do printf -- '---\ntype: note\ndescription: fresh %s\n---\n' "$i" > "$w/old/fresh_2026-12-1${i}.md"; done
printf -- '---\ntype: note\ndescription: caf\xe9\n---\n' > "$w/old/ancient_2020-01-01.md"
( cd "$w" && python3 "$FW" sync --write >/dev/null 2>&1 )
_t "R5c an old not-read file stays listed past the recency cut"        "yesyes" "$(_has "$(cat "$w/INDEX.md")" 'ancient_2020-01-01.md) (2020-01-01) ⚠not-read')$(_has "$(cat "$w/llms.txt")" 'ancient_2020-01-01')"
_t "R5d control — the oldest readable file still falls off the cut"   "no"  "$(_has "$(cat "$w/INDEX.md")" 'fresh_2026-12-11')"
out="$(cd "$w" && python3 "$FW" check 2>&1)"; rc=$?
_t "R8 check exits 1 although the block matches its regeneration"   "1yes" "${rc}$(_has "$out" 'NOT READ')"
( cd "$w" && python3 "$FW" doctor >/dev/null 2>&1 ); _t "R9 doctor exits 1" "1" "$?"
lint="$(cd "$w" && python3 "$FW" lint 2>&1)"
_t "R10 lint counts not-read, not no-frontmatter"                   "yesyes" "$(_has "$lint" 'not-read: 4')$(_has "$lint" 'no-frontmatter: 0')"

# ---------------------------------------------------------------- normalize: a named input is never silently skipped
n=$(mktemp -d); mkdir -p "$n/knowledge"
printf 'plain\n' > "$n/knowledge/a.md"
( cd "$n" && python3 "$FWN" "$n/knowledge/a.md" >/dev/null 2>&1 ); _t "N0 control — normalize on an existing .md exits 0" "0" "$?"
err="$(cd "$n" && python3 "$FWN" "$n/knowledge/a.md" "$n/knowledge/missing.md" 2>&1 >/dev/null)"; rc=$?
_t "N1 normalize names a missing input and exits 1"                 "1yes" "${rc}$(_has "$err" 'skipped:')"
printf 'a\0b\n' > "$n/knowledge/nul.md"
err="$(cd "$n" && python3 "$FWN" "$n/knowledge/nul.md" 2>&1 >/dev/null)"; rc=$?
_t "N2 normalize names an input holding NUL bytes and exits 1"      "1yes" "${rc}$(_has "$err" 'NUL')"

rm -rf "$d" "$w" "$n"
echo "── $pass passed · $fail failed"
[ "$fail" -eq 0 ]
