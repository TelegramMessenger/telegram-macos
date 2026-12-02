#!/bin/bash
# Keeps the machine's warm worktree slots (tools/wt-warm.sh) and base binary store current with origin/loom.
#
#   tools/cache-refresh.sh [--labs "loom-bench screen-lab component-lab"] [--slots <n>] [--no-tests]
#
# For every free slot (all of them by default, at most --slots): check out origin/loom, rebuild the labs incrementally in Release and
# packages/Loom with its tests in Debug, niced (LAB_NICE, 10) at LAB_JOBS (4) jobs, then store the lab binaries of that commit under
# bin/<sha>/ once. Leased slots are skipped. One run at a time per machine (refresh.lock); a second run exits at once, so it is safe
# from a loop, cron or launchd (e.g. `while :; do tools/cache-refresh.sh; sleep 1800; done`). Log: <cache>/refresh.log.
# TM_REFRESH_REV=<rev> builds that commit instead of origin/loom (to try a lab change before it lands). Keeps the newest ${TM_BIN_KEEP:-12} binary sets.
set -u
HERE="$(cd "$(dirname "$0")/.." && pwd -P)"
COMMON="$(git -C "$HERE" rev-parse --path-format=absolute --git-common-dir)"
APP="${TELEGRAMMACOS_MAIN:-$(dirname "$COMMON")}"
CACHE="${TM_CACHE:-$(dirname "$APP")/tm-cache-$(scutil --get LocalHostName 2>/dev/null || hostname -s)}"
SLOTS="$CACHE/slots"
WARM="$HERE/tools/wt-warm.sh"
LABS="loom-bench screen-lab component-lab"
LIMIT=999
TESTS=1
export LAB_NICE="${LAB_NICE:-10}" LAB_JOBS="${LAB_JOBS:-4}"
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=diff.ignoreSubmodules GIT_CONFIG_VALUE_0=all
while [ $# -gt 0 ]; do
  case "$1" in
    --labs) LABS="$2"; shift ;;
    --slots) LIMIT="$2"; shift ;;
    --no-tests) TESTS=0 ;;
    *) echo "usage: tools/cache-refresh.sh [--labs \"<lab>...\"] [--slots <n>] [--no-tests]"; exit 2 ;;
  esac
  shift
done
mkdir -p "$SLOTS" "$CACHE/bin"
LOG="$CACHE/refresh.log"
log() { echo "$(date '+%F %T') [$$] $*" | tee -a "$LOG"; }

if ! mkdir "$CACHE/refresh.lock" 2>/dev/null; then
  p=$(cat "$CACHE/refresh.lock/pid" 2>/dev/null)
  if [ -n "$p" ] && kill -0 "$p" 2>/dev/null; then echo "cache-refresh: already running (pid $p)"; exit 0; fi
  rm -rf "$CACHE/refresh.lock"; mkdir "$CACHE/refresh.lock" || exit 0
fi
echo $$ > "$CACHE/refresh.lock/pid"
SLOT=""
cleanup() { [ -n "$SLOT" ] && "$WARM" --free-slot "$SLOT"; rm -rf "$CACHE/refresh.lock"; }
trap cleanup EXIT
trap 'exit 1' INT TERM

git -C "$APP" fetch -q --no-recurse-submodules origin loom || { log "fetch failed"; exit 1; }
SHA=$(git -C "$APP" rev-parse "${TM_REFRESH_REV:-origin/loom}")
log "refresh to ${SHA:0:10} (labs: $LABS; nice $LAB_NICE, $LAB_JOBS jobs; load $(sysctl -n vm.loadavg | awk '{print $2}'))"

build_policy=(/usr/sbin/taskpolicy -c background)

build_lab() {
  local wt="$1" lab="$2"
  if [ -x "$wt/tools/$lab/build.sh" ]; then
    (cd "$wt" && "${build_policy[@]}" "tools/$lab/build.sh")
  else
    (cd "$wt" && "${build_policy[@]}" nice -n "$LAB_NICE" swift build -c release -j "$LAB_JOBS" --package-path "tools/$lab")
  fi
}

bin_dir() {
  local wt="$1" lab="$2"
  if [ "$lab" = "screen-lab" ]; then (cd "$wt" && "${build_policy[@]}" tools/screen-lab/build.sh --show-bin-path 2>/dev/null | tail -1)
  else (cd "$wt" && "${build_policy[@]}" swift build -c release --package-path "tools/$lab" --show-bin-path 2>/dev/null | tail -1); fi
}

exe_name() { case "$1" in loom-lab) echo LoomLab ;; *) echo "$1" ;; esac; }

store() {
  local wt="$1" dest="$CACHE/bin/$SHA"
  [ -d "$dest" ] && return 0
  local tmp="$CACHE/bin/.tmp-$$"
  rm -rf "${tmp:?}"; mkdir -p "$tmp/src/packages"
  local lab
  for lab in $LABS; do
    local dir exe; dir=$(bin_dir "$wt" "$lab"); exe=$(exe_name "$lab")
    [ -x "$dir/$exe" ] || { log "no $lab binary in $dir"; rm -rf "${tmp:?}"; return 1; }
    mkdir -p "$tmp/$lab"
    cp -c -p "$dir/$exe" "$tmp/$lab/$lab"
    for b in "$dir"/*.bundle; do [ -e "$b" ] && cp -c -R -p "$b" "$tmp/$lab/"; done
  done
  for p in "$wt"/packages/*/Sources; do
    local name; name=$(basename "$(dirname "$p")")
    mkdir -p "$tmp/src/packages/$name" && cp -c -R -p "$p" "$tmp/src/packages/$name/"
  done
  mkdir -p "$tmp/src/Telegram-Mac" "$tmp/src/Resources" "$tmp/src/tools"
  cp -c -R -p "$wt/Telegram-Mac/en.lproj" "$wt/Telegram-Mac/Assets.xcassets" "$tmp/src/Telegram-Mac/" 2>/dev/null
  cp -c -R -p "$wt/Resources/tgs" "$tmp/src/Resources/" 2>/dev/null
  for t in screen-lab component-lab loom-lab; do mkdir -p "$tmp/src/tools/$t" && cp -c -R -p "$wt/tools/$t/Sources" "$tmp/src/tools/$t/" 2>/dev/null; done
  [ -d "$wt/tools/loom-lab/demos" ] && cp -c -R -p "$wt/tools/loom-lab/demos" "$tmp/src/tools/loom-lab/"
  echo "$SHA" > "$tmp/sha"
  mv "$tmp" "$dest" && echo "$SHA" > "$CACHE/bin/latest.tmp" && mv "$CACHE/bin/latest.tmp" "$CACHE/bin/latest"
  log "stored base binaries for ${SHA:0:10} ($(du -sh "$dest" | cut -f1) apparent; APFS clones)"
}

done_slots=0
[ -e "$SLOTS/1/.git" ] || { SLOT=$("$WARM" --take-slot "refresh $$") && "$WARM" --free-slot "$SLOT"; SLOT=""; }
for n in $(ls "$SLOTS" | grep -E '^[0-9]+$' | sort -n); do
  [ "$done_slots" -ge "$LIMIT" ] && break
  SLOT=$("$WARM" --take-slot "refresh $$" "$n") || { log "slot $n is leased; skipped"; SLOT=""; continue; }
  wt="$SLOTS/$n"
  t0=$(date +%s)
  "$WARM" --reset-slot "$n" "$SHA" || { log "slot $n: checkout failed"; "$WARM" --free-slot "$n"; SLOT=""; continue; }
  ok=1
  for lab in $LABS; do
    if build_lab "$wt" "$lab" > "$CACHE/refresh-slot$n-$lab.log" 2>&1; then :; else ok=0; log "slot $n: $lab build failed: $(grep -m2 'error:' "$CACHE/refresh-slot$n-$lab.log" | cut -c1-200 | tr '\n' ' ')"; fi
  done
  if [ "$TESTS" = 1 ]; then
    (cd "$wt" && "${build_policy[@]}" nice -n "$LAB_NICE" swift build --build-tests -j "$LAB_JOBS" --package-path packages/Loom) > "$CACHE/refresh-slot$n-loom-tests.log" 2>&1 || log "slot $n: packages/Loom Debug test build failed"
    (cd "$wt" && "${build_policy[@]}" nice -n "$LAB_NICE" swift build --build-tests -j "$LAB_JOBS" --package-path packages/LoomTelegram) > "$CACHE/refresh-slot$n-loom-telegram-tests.log" 2>&1 || log "slot $n: packages/LoomTelegram Debug test build failed"
  fi
  [ "$ok" = 1 ] && store "$wt"
  log "slot $n warm at ${SHA:0:10} in $(( $(date +%s) - t0 )) s"
  "$WARM" --free-slot "$n"; SLOT=""
  done_slots=$((done_slots + 1))
done

ls -t "$CACHE/bin" | grep -E '^[0-9a-f]{40}$' | tail -n +"$(( ${TM_BIN_KEEP:-12} + 1 ))" | while read -r old; do
  [ "$old" = "$(cat "$CACHE/bin/latest" 2>/dev/null)" ] || rm -rf "${CACHE:?}/bin/${old:?}"
done
log "done ($done_slots slots)"
