#!/bin/bash
# tools/parity-batch.sh [options] <target>...  : run many LoomParityLab scenes against one Debug build.
#   target   S-123 (every LoomLabScene_* class in the task's package), a screen id with a packaged scene
#            (settings.autonight), or a built-in scene name (chatautodelete); add :v1,v2 for variants.
#   --app P  the Debug Telegram.app (default $TG_APP)
#   --out D  output directory (default $TMPDIR/parity-batch-<pid>)
#   --day / --night   one theme only (default both)
#   --bundled         use the .loomb built into the app instead of the working tree's .loom files
#   --keep            keep the PNGs of clean runs too
#   -j N              scenes at a time (default 1)
# Each run writes <out>/<scene>/<variant>-<theme>/; the PNGs stay only where something differs.
# The working tree's .loom of every packaged scene is copied into <out>/overrides and the app reads it
# through TG_LOOM_OVERRIDES, so layout changes need no rebuild. New library functions, Swift and lab
# changes do need one.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
COORD=${LOOM_COORD:-$(dirname "$ROOT")/loom-ui-refactoring}
APP=${TG_APP:-}
OUT=""
THEMES="day night"
OVERRIDES=1
KEEP=0
JOBS=1
TARGETS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --app) APP=$2; shift 2 ;;
    --out) OUT=$2; shift 2 ;;
    --day) THEMES="day"; shift ;;
    --night) THEMES="night"; shift ;;
    --bundled) OVERRIDES=0; shift ;;
    --keep) KEEP=1; shift ;;
    -j) JOBS=$2; shift 2 ;;
    -h|--help) sed -n 2,15p "$0"; exit 0 ;;
    *) TARGETS+=("$1"); shift ;;
  esac
done
[ ${#TARGETS[@]} -gt 0 ] || { sed -n 2,15p "$0"; exit 2; }
[ -n "$APP" ] || { echo "parity-batch: pass --app <DerivedData>/Build/Products/Debug/Telegram.app or set TG_APP" >&2; exit 2; }
BIN="$APP/Contents/MacOS/Telegram"
[ -x "$BIN" ] || { echo "parity-batch: no binary at $BIN" >&2; exit 2; }
if ps -axo command | grep -v grep | grep -E "/Build/Products/Debug/Telegram.app/Contents/MacOS/Telegram$" >/dev/null; then
  echo "parity-batch: a Debug Telegram is running; close it first (labs never run next to it)" >&2
  exit 2
fi
OUT=${OUT:-${TMPDIR:-/tmp}/parity-batch-$$}
mkdir -p "$OUT/overrides"
RUNS="$OUT/runs.txt"
: > "$RUNS"

scenes_in() {
  grep -rhoE --include='*.swift' --exclude-dir=.build '@objc\(LoomLabScene_[A-Za-z0-9_]+\)|static let variants = "[^"]*"' "$1" 2>/dev/null | awk '
    /LoomLabScene_/ { if (s != "") print s ":" v; s = $0; sub(/.*LoomLabScene_/, "", s); sub(/\)$/, "", s); v = "default"; next }
    /variants/ { v = $0; sub(/.*= "/, "", v); sub(/"$/, "", v) }
    END { if (s != "") print s ":" v }'
}

loom_file() {
  find "$ROOT/packages" -path "*/Sources/*/Loom/$1.loom" -not -path "*/.build/*" 2>/dev/null | head -1
}

add_scene() {
  local name=$1 variants=$2
  for v in ${variants//,/ }; do
    for t in $THEMES; do echo "$name $v $t" >> "$RUNS"; done
  done
}

for target in "${TARGETS[@]}"; do
  base=${target%%:*}
  explicit=""
  [ "$base" != "$target" ] && explicit=${target#*:}
  if [[ "$base" =~ ^S-[0-9]+$ ]]; then
    path=$(python3 -I -c "import json,sys; print(next((t['path'] for t in json.load(open(sys.argv[1])) if t['id'] == sys.argv[2]), ''))" "$COORD/tasks/tasks.json" "$base")
    [ -n "$path" ] || { echo "parity-batch: $base not in tasks.json" >&2; continue; }
    pkg=$(echo "$path" | cut -d/ -f1-2)
    scene_sources="$ROOT/$pkg/Sources"
    found=$(scenes_in "$scene_sources")
    if [ -z "$found" ]; then
      controller=${path##*/}
      controller=${controller%Controller.swift}
      lab=$(find "$ROOT/packages" -path '*/.build' -prune -o -path "*/Sources/*/${controller}LoomLab.swift" -print)
      if [ -n "$lab" ] && [[ "$lab" != *$'\n'* ]]; then
        scene_sources="$lab"
        found=$(scenes_in "$scene_sources")
      fi
    fi
    [ -n "$found" ] || { echo "parity-batch: no LoomLabScene_* class in $pkg (run loomify first)" >&2; continue; }
    for line in $found; do
      sc=${line%%:*}; vs=${line#*:}
      id=$(grep -rl --include="*.swift" --exclude-dir=.build "LoomLabScene_$sc)" "$scene_sources" | while IFS= read -r file; do grep -oE "\"[a-z0-9_]+\.[a-z0-9_.]+\"" "$file"; done | tr -d '"' | while read -r cand; do [ "${cand//./_}" = "$sc" ] && echo "$cand" && break; done)
      [ -n "$id" ] || id=$(echo "$sc" | sed 's/_/./')
      add_scene "$id" "${explicit:-$vs}"
    done
  elif [[ "$base" == *.* ]]; then
    found=$(scenes_in "$ROOT/packages" | grep "^${base//./_}:" | head -1)
    add_scene "$base" "${explicit:-${found#*:}}"
    [ -n "$found" ] || echo "parity-batch: no LoomLabScene_${base//./_} class found; running it anyway" >&2
  else
    add_scene "$base" "${explicit:-default}"
  fi
done

if [ "$OVERRIDES" = 1 ]; then
  for id in $(awk '{print $1}' "$RUNS" | sort -u); do
    [[ "$id" == *.* ]] || continue
    f=$(loom_file "$id")
    if [ -n "$f" ]; then
      if ! swift run --package-path "$ROOT/packages/LoomTelegramCLI" loomc-telegram "$f" -o "$OUT/overrides/$id.check.loomb" --prelude-telegram > "$OUT/overrides/$id.loomc.txt" 2>&1; then
        echo "parity-batch: $id.loom does not compile:" >&2; tail -5 "$OUT/overrides/$id.loomc.txt" >&2
      fi
      rm -f "$OUT/overrides/$id.check.loomb"
      cp "$f" "$OUT/overrides/$id.loom"
    fi
  done
fi

run_one() {
  local name=$1 variant=$2 theme=$3
  local dir="$OUT/$name/$variant-$theme"
  rm -rf "$dir"; mkdir -p "$dir"
  local env=(TG_ISOLATED_PROFILE=1 TG_LOOM_LAB="$dir" TG_LOOM_LAB_SCENE="$name")
  [ "$variant" != "default" ] && env+=(TG_LOOM_LAB_VARIANT="$variant")
  [ "$theme" = "night" ] && env+=(TG_LOOM_LAB_DARK=1)
  [ "$OVERRIDES" = 1 ] && env+=(TG_LOOM_OVERRIDES="$OUT/overrides")
  env "${env[@]}" "$BIN" > "$dir/stdout.txt" 2>&1 &
  local pid=$!
  local waited=0
  while kill -0 $pid 2>/dev/null; do
    sleep 1; waited=$((waited + 1))
    if [ $waited -ge 120 ]; then kill -9 $pid 2>/dev/null; echo "timeout after 120 s" > "$dir/error.txt"; break; fi
  done
  wait $pid 2>/dev/null
}

if [ "$JOBS" -le 1 ]; then
  while read -r name variant theme; do run_one "$name" "$variant" "$theme"; done < "$RUNS"
else
  while read -r name variant theme; do
    while [ "$(jobs -rp | wc -l)" -ge "$JOBS" ]; do sleep 0.5; done
    run_one "$name" "$variant" "$theme" &
  done < "$RUNS"
  wait
fi

python3 -I - "$OUT" "$RUNS" "$KEEP" <<'EOF'
import os, re, shutil, sys
out, runs, keep = sys.argv[1], sys.argv[2], sys.argv[3] == "1"
rows = []
fail = False
for line in open(runs):
    name, variant, theme = line.split()
    d = os.path.join(out, name, "%s-%s" % (variant, theme))
    def read(f):
        p = os.path.join(d, f)
        return open(p, errors="replace").read() if os.path.exists(p) else ""
    err = read("error.txt").strip().splitlines()
    diff = re.search(r"differing \(delta > 2\) (\d+), max delta (\d+)", read("diff.txt"))
    size = re.search(r"size mismatch (\S+ vs \S+)", read("diff.txt"))
    modal = re.search(r"content rows (\d+-\d+) vs legacy (\d+) px lower: differing \(delta > 2\) (\d+), max delta (\d+)", read("modal.txt"))
    origin = read("origin.txt").strip()
    origin = "override" if origin.startswith("override") else ("REJECTED" if origin.startswith("rejected") else (origin or "-"))
    px = int(diff.group(1)) if diff else None
    mx = int(diff.group(2)) if diff else None
    cpx = int(modal.group(3)) if modal else None
    cmx = int(modal.group(4)) if modal else None
    judged = cpx if cpx is not None else px
    jmax = cmx if cmx is not None else mx
    status = "error" if err or (diff is None and not size) else ("size" if size else ("ok" if judged == 0 else ("aa" if jmax is not None and jmax <= 3 else "DIFF")))
    if status not in ("ok", "aa"):
        fail = True
    shutil.rmtree(os.path.join(d, "offline-account"), ignore_errors=True)
    if status in ("ok", "aa") and not keep:
        for f in ("tgui.png", "loom.png", "diff.png"):
            p = os.path.join(d, f)
            if os.path.exists(p):
                os.remove(p)
    note = err[0][:70] if err else (size.group(1) if size else "")
    rows.append((name, variant, theme, "-" if px is None else str(px), "-" if mx is None else str(mx), "-" if cpx is None else str(cpx), "-" if cmx is None else str(cmx), origin, status, note))
head = ("scene", "variant", "theme", "px>2", "max", "modal px>2", "modal max", "loom", "result", "note")
w = [max(len(r[i]) for r in rows + [head]) for i in range(len(head))]
lines = [" | ".join(c.ljust(w[i]) for i, c in enumerate(head)), "-+-".join("-" * x for x in w)]
lines += [" | ".join(c.ljust(w[i]) for i, c in enumerate(r)) for r in rows]
text = "\n".join(l.rstrip() for l in lines) + "\n"
open(os.path.join(out, "summary.txt"), "w").write(text)
sys.stdout.write(text)
print("results: %s (ok: 0 px over 2/255; aa: only antialiasing, max delta <= 3; diff images kept only for DIFF/error)" % out)
sys.exit(1 if fail else 0)
EOF
