#!/usr/bin/env bash
# test_windows_links.sh — links the tools write use `/` on Windows too.
#
# WHY (field-found 2026-12-23): `relative_to()` and `relpath()` give `a\b.md` on Windows, and that
# went into the link target as is. Such a link is dead on the web and in Obsidian. On macOS and
# Linux the separator is already `/`, so no other lane here can see it.
#
# HOW: the real tools run with only the path calls answering as they do on Windows. This simulates
# the separator; it is not a Windows run.
#
# Lanes
#   C1  CONTROL — the simulation does produce a backslash (else every lane below is empty)
#   W1  index link · W2 not-read index link · W3 llms.txt link · W4 not-read llms.txt link
#   W5  normalizer: [[note]], [[note|alias]] and ![[note]]
#   N1  CONTROL — the same files come out byte-identical without the simulation
set -u
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
pass=0; fail=0
_t(){ if [ "$2" = "$3" ]; then echo "✅ $1"; pass=$((pass+1)); else echo "❌ $1 — got [$3] want [$2]"; fail=$((fail+1)); fi; }
b=$(mktemp -d)
cat > "$b/as_windows.py" <<'PY'
import os, pathlib, runpy, sys
_rel, _relpath = pathlib.Path.relative_to, os.path.relpath
pathlib.Path.relative_to = lambda self, *a, **k: pathlib.PureWindowsPath(_rel(self, *a, **k))
os.path.relpath = lambda *a, **k: _relpath(*a, **k).replace("/", "\\")
os.sep = "\\"
if sys.argv[1] == "control":
    print(f"{pathlib.Path('/w/a/n.md').relative_to('/w')} {os.path.relpath('/w/a/n.md', '/w/b')}")
else:
    sys.argv = sys.argv[1:]
    sys.path.insert(0, os.path.dirname(sys.argv[0]))
    runpy.run_path(sys.argv[0], run_name="__main__")
PY
mk(){
  mkdir -p "$1/signals/deep" "$1/notes"
  printf -- '---\ntype: index\ntitle: T\n---\n# Home\n' > "$1/INDEX.md"
  printf -- '---\ntype: note\ndescription: good\n---\nx\n' > "$1/signals/deep/good_2026-01-02.md"
  printf 'bad \377\376 bytes\n' > "$1/signals/deep/bad_2026-01-01.md"
  printf -- '---\ntype: note\ndescription: src\n---\n[[good_2026-01-02]] [[good_2026-01-02|alias]] ![[good_2026-01-02]]\n' > "$1/notes/src_2026-01-03.md"
}
mk "$b/win/wiki"; mk "$b/nix/wiki"
(cd "$b/win/wiki" && python3 "$b/as_windows.py" "$REPO/bin/fw_normalize.py" notes/src_2026-01-03.md
 python3 "$b/as_windows.py" "$REPO/bin/fw.py" sync --write) >"$b/win.log" 2>&1
(cd "$b/nix/wiki" && python3 "$REPO/bin/fw_normalize.py" notes/src_2026-01-03.md
 python3 "$REPO/bin/fw.py" sync --write) >"$b/nix.log" 2>&1
has(){ grep -cF -- "$2" "$1"; }
_t "C1 the simulation yields backslashes" 'a\n.md ..\a\n.md' "$(python3 "$b/as_windows.py" control)"
W="$b/win/wiki"
_t "W1 index link"             1 "$(has "$W/INDEX.md" '[good_2026-01-02](signals/deep/good_2026-01-02.md)')"
_t "W2 not-read index link"    1 "$(has "$W/INDEX.md" '[bad_2026-01-01](signals/deep/bad_2026-01-01.md)')"
_t "W3 llms.txt link"          1 "$(has "$W/llms.txt" '[good_2026-01-02](signals/deep/good_2026-01-02.md)')"
_t "W4 not-read llms.txt link" 1 "$(has "$W/llms.txt" '[bad_2026-01-01](signals/deep/bad_2026-01-01.md)')"
L='(../signals/deep/good_2026-01-02.md)'
_t "W5 normalizer links" "[good_2026-01-02]$L [alias]$L [good_2026-01-02]$L" "$(tail -1 "$W/notes/src_2026-01-03.md")"
diff -r "$b/win/wiki" "$b/nix/wiki" >/dev/null; _t "N1 same output with and without the simulation" 0 $?
[ "$fail" -eq 0 ] || { echo "--- log"; tail -5 "$b/win.log"; }
echo "-- windows link lanes: $pass passed · $fail failed --"; [ "$fail" -eq 0 ]
