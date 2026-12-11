#!/usr/bin/env bash
# test_fw_review.sh — `fw review` lists rule CANDIDATES in changed .md files and never blocks.
#
# WHY
#   A PR content-rule checker has to be deterministic first: rules live in the wiki's own
#   `.fw-review.json` (so a private wiki keeps private token lists in its own repo while this
#   engine stays public), every finding cites a rule doc that must really exist, and the exit
#   code is 0 whenever the tool ran — candidates are input to a judge, not a verdict.
#
# Lanes
#   N1  clean change → 0 findings, exit 0 (control)
#   R1  required line missing → flagged
#   F1  forbidden token → flagged with the right line number
#   P1  a --files path outside the wiki root is skipped (known pair with the same token inside)
#   Q1 L1 D1 O1 U1  non-ASCII names · physical line numbers · config holes · doc outside wiki · unreadable file
#   M1  procedure heading under entries/ → flagged; same heading outside entries/ → NOT flagged
#   G1  rule whose doc is missing → [확인 필요] with the reason
#   C1  malformed config → exit 2
#   X1  no config → exit 0 + "nothing to check"
#   K1  more than 20 findings → capped, "N more not shown"
#   J1  --json carries findings / dropped_regrounding / capped
#
# FW_PATH=<file> points the lanes at another fw.py (used to show they go red on the old one).
# Exit 0 = all lanes.  Exit 1 = a lane failed.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FW="${FW_PATH:-$ROOT/bin/fw.py}"
[ -f "$FW" ] || { echo "FAIL: $FW not found"; exit 1; }

pass=0; fail=0
ok()  { printf '  ✅ %s\n' "$1"; pass=$((pass+1)); }
bad() { printf '  ❌ %s\n' "$1"; fail=$((fail+1)); }

TD="$(mktemp -d)"; trap 'rm -rf "$TD"' EXIT

# mk <name> → a git repo on branch feat (base = main) with a clean committed wiki and the config
mk() {
  local d="$TD/$1"
  mkdir -p "$d/docs" "$d/entries" "$d/topic" "$d/notes"
  ( cd "$d" && git init -q -b main && git config user.email t@example.com && git config user.name "Jane Example" )
  printf '# home\n' > "$d/INDEX.md"
  printf '# rules\n' > "$d/docs/rules.md"
  printf -- '맥락: written for the Example team\n\n# topic\n' > "$d/topic/_index.md"
  printf '# entry\n\nplain fact\n' > "$d/entries/a.md"
  cat > "$d/.fw-review.json" <<'EOF'
{
  "rules": [
    {"id": "R-provenance", "kind": "required_line", "glob": "**/_index.md", "pattern": "^맥락:", "within": 5, "doc": "docs/rules.md"},
    {"id": "F-hostname", "kind": "forbidden_tokens", "glob": "**/*.md", "tokens": ["ACME-HOST-01"], "patterns": ["Jane Example"], "doc": "docs/rules.md"},
    {"id": "M-procedure", "kind": "marker_in_path", "glob": "**/entries/**", "markers": ["^#+ *(절차|Procedure|Prompt|프롬프트)", "^You are"], "doc": "docs/rules.md"}
  ]
}
EOF
  ( cd "$d" && git add -A && git commit -q -m base && git checkout -q -b feat )
  printf '%s' "$d"
}
rev() { ( cd "$1" && shift && python3 "$FW" review --base main "$@" 2>&1 ); }

# N1 control: a clean change
d=$(mk n1); printf 'one more plain fact\n' >> "$d/entries/a.md"; ( cd "$d" && git commit -qam c )
out=$(rev "$d"); rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q '0 finding' && ! printf '%s' "$out" | grep -q 'CANDIDATE'; then
  ok "N1 clean change → 0 findings, exit 0"
else bad "N1 clean change not clean (rc=$rc): $out"; fi

# R1 required line missing
d=$(mk r1); printf '# no provenance here\n' > "$d/topic/_index.md"; ( cd "$d" && git commit -qam c )
out=$(rev "$d"); rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q '\[CANDIDATE\] topic/_index.md:1 · R-provenance'; then
  ok "R1 missing required line flagged, exit 0"
else bad "R1 missing required line not flagged (rc=$rc): $out"; fi

# F1 forbidden token with line number (line 3)
d=$(mk f1); printf 'fine\nstill fine\nsee ACME-HOST-01 for details\n' > "$d/notes/n.md"; ( cd "$d" && git add -A && git commit -qm c )
out=$(rev "$d"); rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q '\[CANDIDATE\] notes/n.md:3 · F-hostname · ACME-HOST-01 · docs/rules.md'; then
  ok "F1 forbidden token flagged at line 3"
else bad "F1 forbidden token not flagged at line 3 (rc=$rc): $out"; fi

# M1 known pair: same heading under entries/ (flag) and outside (no flag)
d=$(mk m1)
printf '# entry\n\n## Procedure\n1. do the thing\n' > "$d/entries/b.md"
printf '# note\n\n## Procedure\n1. do the thing\n' > "$d/notes/p.md"
( cd "$d" && git add -A && git commit -qm c )
out=$(rev "$d"); rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q 'entries/b.md:3 · M-procedure' && ! printf '%s' "$out" | grep -q 'notes/p.md'; then
  ok "M1 procedure heading flagged under entries/, not outside (known pair)"
else bad "M1 known pair wrong (rc=$rc): $out"; fi

# P1 a --files path outside the wiki root is skipped, never read (known pair: the same token inside is flagged)
d=$(mk p1); printf 'ACME-HOST-01\n' > "$TD/outside.md"; printf 'ACME-HOST-01\n' > "$d/notes/in.md"
out=$(rev "$d" --files ../outside.md notes/in.md); rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q 'skipped ../outside.md: outside the wiki root' \
   && printf '%s' "$out" | grep -q 'notes/in.md:1 · F-hostname' && ! printf '%s' "$out" | grep -q '\] ../outside.md'; then
  ok "P1 path outside the wiki root skipped; same token inside still flagged"
else bad "P1 outside path not skipped (rc=$rc): $out"; fi

# Q1 non-ASCII file name from git diff (git C-quotes it without -z) is still reviewed
d=$(mk q1); printf 'ACME-HOST-01\n' > "$d/notes/café.md"; ( cd "$d" && git add -A && git commit -qm c )
out=$(rev "$d"); rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q 'notes/café.md:1 · F-hostname'; then
  ok "Q1 non-ASCII file name reviewed"
else bad "Q1 non-ASCII file name skipped (rc=$rc): $out"; fi

# L1 line numbers are physical lines: U+2028 inside a line and CRLF endings do not shift them
d=$(mk l1); printf 'ok\xe2\x80\xa8more\r\nsecond\r\nACME-HOST-01\r\n' > "$d/notes/l.md"; ( cd "$d" && git add -A && git commit -qm c )
out=$(rev "$d"); rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q 'notes/l.md:3 · F-hostname · ACME-HOST-01 ·'; then
  ok "L1 physical line number (U+2028, CRLF)"
else bad "L1 line number wrong (rc=$rc): $out"; fi

# D1 duplicate rule id and non-string token → exit 2 (config error, never a crash)
d=$(mk d1); printf 'x\n' >> "$d/entries/a.md"; ( cd "$d" && git commit -qam c )
printf '{"rules":[{"id":"x","kind":"required_line","glob":"**/*.md","pattern":"H","doc":"docs/rules.md"},{"id":"x","kind":"forbidden_tokens","glob":"**/*.md","tokens":["B"],"doc":"docs/rules.md"}]}' > "$d/.fw-review.json"
out=$(rev "$d"); rc=$?
printf '{"rules":[{"id":"t","kind":"forbidden_tokens","glob":"**/*.md","tokens":[null],"doc":"docs/rules.md"}]}' > "$d/.fw-review.json"
out2=$(rev "$d"); rc2=$?
if [ "$rc" -eq 2 ] && printf '%s' "$out" | grep -q 'duplicate rule id' && [ "$rc2" -eq 2 ] && printf '%s' "$out2" | grep -q 'non-empty string'; then
  ok "D1 duplicate id and non-string token → exit 2"
else bad "D1 config holes (rc=$rc rc2=$rc2): $out / $out2"; fi

# O1 a rule doc outside the wiki is not grounding (known pair: G1 is the missing-doc side)
d=$(mk o1); printf '# outside rules\n' > "$TD/outside_rules.md"
sed -i.bak 's#docs/rules.md#../outside_rules.md#g' "$d/.fw-review.json"; rm -f "$d/.fw-review.json.bak"
printf 'ACME-HOST-01\n' > "$d/notes/n.md"; ( cd "$d" && git add -A && git commit -qm c )
out=$(rev "$d"); rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q '\[확인 필요\] notes/n.md:1' && ! printf '%s' "$out" | grep -q 'CANDIDATE'; then
  ok "O1 rule doc outside the wiki → [확인 필요]"
else bad "O1 outside doc treated as grounded (rc=$rc): $out"; fi

# U1 an unreadable changed file is skipped with a line, exit 0 (skipped when running as root)
if [ "$(id -u)" -ne 0 ]; then
  d=$(mk u1); printf 'ACME-HOST-01\n' > "$d/notes/u.md"; ( cd "$d" && git add -A && git commit -qm c ); chmod 000 "$d/notes/u.md"
  out=$(rev "$d"); rc=$?; chmod 644 "$d/notes/u.md"
  if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q 'skipped notes/u.md: cannot read'; then
    ok "U1 unreadable file skipped, exit 0"
  else bad "U1 unreadable file (rc=$rc): $out"; fi
fi

# L2 a bare \r is not a line break (git counts \n only), and a final newline adds no empty line
d=$(mk l2); printf 'ok\rBAD\n' > "$d/notes/r.md"; printf 'ok\n' > "$d/notes/e.md"; ( cd "$d" && git add -A && git commit -qm c )
printf '{"rules":[{"id":"B","kind":"forbidden_tokens","glob":"notes/r.md","tokens":["BAD"],"doc":"docs/rules.md"},{"id":"E","kind":"forbidden_tokens","glob":"notes/e.md","patterns":["^$"],"doc":"docs/rules.md"}]}' > "$d/.fw-review.json"
out=$(rev "$d"); rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q 'notes/r.md:1 · B' && ! printf '%s' "$out" | grep -q 'notes/e.md'; then
  ok "L2 bare CR keeps line 1; no phantom line after the final newline"
else bad "L2 line splitting (rc=$rc): $out"; fi

# Q2 a file name holding a CR is still reviewed
d=$(mk q2); printf 'ACME-HOST-01\n' > "$d/notes/a"$'\r'"b.md"; ( cd "$d" && git add -A && git commit -qm c )
out=$(rev "$d"); rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q 'F-hostname'; then
  ok "Q2 file name with CR reviewed"
else bad "Q2 file name with CR skipped (rc=$rc): $out"; fi

# G1 doc missing → 확인 필요 + reason
d=$(mk g1); sed -i.bak 's#docs/rules.md#docs/missing.md#g' "$d/.fw-review.json"; rm -f "$d/.fw-review.json.bak"
printf 'ACME-HOST-01\n' > "$d/notes/n.md"; ( cd "$d" && git add -A && git commit -qm c )
out=$(rev "$d"); rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q '\[확인 필요\] notes/n.md:1' && printf '%s' "$out" | grep -q 'does not exist' && ! printf '%s' "$out" | grep -q 'CANDIDATE'; then
  ok "G1 missing rule doc → [확인 필요] with reason"
else bad "G1 missing doc not downgraded (rc=$rc): $out"; fi

# C1 malformed config (bad JSON, then unknown kind) → exit 2
d=$(mk c1); printf '{ not json' > "$d/.fw-review.json"; printf 'x\n' >> "$d/entries/a.md"; ( cd "$d" && git commit -qam c )
out=$(rev "$d"); rc=$?
printf '{"rules":[{"id":"X","kind":"made_up","glob":"*.md","doc":"docs/rules.md"}]}' > "$d/.fw-review.json"
out2=$(rev "$d"); rc2=$?
if [ "$rc" -eq 2 ] && [ "$rc2" -eq 2 ] && printf '%s' "$out2" | grep -q 'unknown kind'; then
  ok "C1 bad JSON and unknown kind → exit 2 with a reason"
else bad "C1 expected exit 2/2 (rc=$rc rc2=$rc2): $out / $out2"; fi

# X1 no config → exit 0 + message
d=$(mk x1); rm -f "$d/.fw-review.json"
out=$(rev "$d"); rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q 'no .fw-review.json — nothing to check'; then
  ok "X1 no config → exit 0, nothing to check"
else bad "X1 no-config behaviour wrong (rc=$rc): $out"; fi

# K1 cap at 20
d=$(mk k1); : > "$d/notes/many.md"; for i in $(seq 1 25); do echo "ACME-HOST-01 $i" >> "$d/notes/many.md"; done
( cd "$d" && git add -A && git commit -qm c )
out=$(rev "$d"); rc=$?
n=$(printf '%s\n' "$out" | grep -c '^\[CANDIDATE\]')
if [ "$rc" -eq 0 ] && [ "$n" -eq 20 ] && printf '%s' "$out" | grep -q '5 more not shown'; then
  ok "K1 capped at 20, '5 more not shown'"
else bad "K1 cap wrong (rc=$rc shown=$n): $out"; fi

# J1 --json keys
j=$(rev "$d" --json); rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$j" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert len(d["findings"])==20 and d["capped"]==5 and d["dropped_regrounding"]==0, d
'; then
  ok "J1 --json has findings(20) / capped(5) / dropped_regrounding(0)"
else bad "J1 --json wrong (rc=$rc): $j"; fi

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
