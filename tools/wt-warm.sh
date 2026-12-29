#!/bin/bash
# Warm worktrees for agents: a per-machine pool of persistent worktrees whose .build dirs stay warm, plus a store of base lab binaries.
#
#   tools/wt-warm.sh <worktree> [<rev>]     lease a warm slot checked out at <rev> and make <worktree> a symlink to it
#                                           (<rev> defaults to the newest commit cache-refresh.sh built, else origin/loom; --latest for origin/loom)
#   tools/wt-warm.sh --release <worktree> [--force]   give the slot back (refuses with uncommitted changes or commits not on origin/loom)
#   tools/wt-warm.sh --list                 slots, their lessees and commits; stored base binaries
#   tools/wt-warm.sh --link <worktree>      only link the main checkout's submodules and ignored build inputs into a worktree
#   tools/wt-warm.sh --bin <tool> [<rev>]   print the stored base binary of <tool> for <rev>
#                                           (default: the merge-base of HEAD and origin/loom in the current directory); exit 1 when absent
#
# Why slots and not copies: SwiftPM and Swift Build key every build step on absolute paths and file identity, so a .build cloned
# into another directory rebuilds from scratch (measured: cp -c -R -p of a warm .build into a new worktree path = a full rebuild).
# A slot keeps one real path for its whole life; `git checkout` rewrites only the files that changed, so each build is incremental.
# Layout: ${TM_CACHE:-../tm-cache-<host>}/slots/<n> (worktrees), slots/<n>.lease, bin/<sha>/<lab>/ (binary + resource bundles),
# bin/<sha>/src (APFS clone of the sources the labs read at run time), bin/latest. Up to ${TM_WARM_SLOTS:-8} slots.
set -u
HERE="$(cd "$(dirname "$0")/.." && pwd -P)"
COMMON="$(git -C "$HERE" rev-parse --path-format=absolute --git-common-dir)"
APP="${TELEGRAMMACOS_MAIN:-$(dirname "$COMMON")}"
PARENT="$(dirname "$APP")"
HOST="$(scutil --get LocalHostName 2>/dev/null || hostname -s)"
CACHE="${TM_CACHE:-$PARENT/tm-cache-$HOST}"
SLOTS="$CACHE/slots"
MAX="${TM_WARM_SLOTS:-8}"
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=diff.ignoreSubmodules GIT_CONFIG_VALUE_0=all
mkdir -p "$SLOTS" "$CACHE/bin"

die() { echo "wt-warm: $*" >&2; exit 1; }

pool_lock() {
  local i p
  for i in $(seq 1 600); do
    if mkdir "$CACHE/pool.lock" 2>/dev/null; then echo $$ > "$CACHE/pool.lock/pid"; return 0; fi
    p=$(cat "$CACHE/pool.lock/pid" 2>/dev/null)
    if [ -n "$p" ] && ! kill -0 "$p" 2>/dev/null; then rm -rf "$CACHE/pool.lock"; continue; fi
    sleep 0.5
  done
  die "pool lock $CACHE/pool.lock is held by ${p:-?}"
}
pool_unlock() { [ "$(cat "$CACHE/pool.lock/pid" 2>/dev/null)" = "$$" ] && rm -rf "$CACHE/pool.lock"; return 0; }

checkout_loom() {
  local wt="$1" path=packages/Loom pin url source=
  local -a config
  pin=$(git -C "$wt" ls-files --stage -- "$path" | awk '$1 == "160000" && $3 == "0" { print $2 }')
  [ -n "$pin" ] || return 0
  url=$(git -C "$wt" config -f .gitmodules --get "submodule.$path.url") || return 1
  config=(-c "submodule.$path.url=$url" -c "submodule.$path.active=true")
  if [ "${LOOM_ENGINE_BUNDLE:-}" ]; then
    source=$(cd "$(dirname "$LOOM_ENGINE_BUNDLE")" && pwd -P)/$(basename "$LOOM_ENGINE_BUNDLE") || return 1
    [ -f "$source" ] || return 1
  elif [ -e "$APP/$path/.git" ] && git -C "$APP/$path" cat-file -e "$pin^{commit}" 2>/dev/null; then
    source="$APP/$path"
  fi
  if [ -n "$source" ]; then
    config+=(-c protocol.file.allow=always -c "url.$source.insteadOf=$url")
  fi
  if [ -L "$wt/$path" ]; then unlink "$wt/$path" || return 1; fi
  git -C "$wt" "${config[@]}" submodule update --checkout -- "$path" &&
    [ -f "$wt/$path/Package.swift" ] &&
    [ "$(git -C "$wt/$path" rev-parse HEAD)" = "$pin" ]
}

shared_inputs() {
  (cd "$APP" && ls -d core-xprojects/*/build submodules/*/SharedHeaders Resources/hls packages/WalletBackupCrypto packages/WalletEngine/*.xcframework packages/WalletEngine/Sources/WalletEngineFFI/WalletEngineFFI.swift 2>/dev/null)
}

link_inputs() {
  local wt="$1" s p
  checkout_loom "$wt" || { echo "wt-warm: could not check out the Loom pin in $wt" >&2; return 1; }
  for s in $(git -C "$wt" config -f .gitmodules --get-regexp 'submodule\..*\.path' | awk '{print $2}'); do
    case "$s" in packages/Loom|tools/agent-harness) continue ;; esac
    if [ -d "${wt:?}/${s:?}" ] && [ ! -L "$wt/$s" ] && [ -z "$(ls -A "$wt/$s" 2>/dev/null)" ]; then rmdir "${wt:?}/${s:?}" && ln -s "$APP/$s" "$wt/$s"; fi
  done
  for p in $(shared_inputs); do
    [ -e "$wt/$p" ] || [ -L "$wt/$p" ] || { mkdir -p "$(dirname "$wt/$p")"; ln -s "$APP/$p" "$wt/$p"; }
  done
}

lessee() { cat "$SLOTS/$1.lease" 2>/dev/null; }

lease_alive() {
  local n="$1" l; l=$(lessee "$n")
  [ -n "$l" ] || return 1
  case "$l" in
    refresh\ *) kill -0 "${l#refresh }" 2>/dev/null ;;
    *) [ -L "$l" ] && [ "$(cd "$l" 2>/dev/null && pwd -P)" = "$(cd "$SLOTS/$n" && pwd -P)" ] ;;
  esac
}

take_slot() {
  local who="$1" only="${2:-}" n
  for n in $(seq 1 "$MAX"); do
    [ -n "$only" ] && [ "$n" != "$only" ] && continue
    [ -e "$SLOTS/$n/.git" ] || continue
    lease_alive "$n" && continue
    echo "$who" > "$SLOTS/$n.lease"; echo "$n"; return 0
  done
  [ -n "$only" ] && return 1
  for n in $(seq 1 "$MAX"); do
    [ -e "$SLOTS/$n/.git" ] && continue
    git -C "$APP" worktree add -q --detach "$SLOTS/$n" origin/loom >/dev/null 2>&1 || continue
    echo "$who" > "$SLOTS/$n.lease"; echo "$n"; return 0
  done
  return 1
}

reset_slot() {
  local slot="$1" rev="$2" key
  local -a submodule_config=(-c submodule.active=packages/Loom)
  git -C "$slot" cherry-pick --abort >/dev/null 2>&1; git -C "$slot" rebase --abort >/dev/null 2>&1; git -C "$slot" am --abort >/dev/null 2>&1
  if [ -e "$slot/packages/Loom/.git" ] && [ ! -L "$slot/packages/Loom" ] &&
     ! git -C "$slot" ls-tree "$rev" -- packages/Loom | grep -q '^160000 '; then
    for key in $(git -C "$slot" config --name-only --get-regexp '^submodule\..*\.active$'); do
      [ "$key" = submodule.packages/Loom.active ] || submodule_config+=(-c "$key=false")
    done
    git -C "$slot" "${submodule_config[@]}" -c submodule.packages/Loom.active=true checkout -q -f --recurse-submodules --detach "$rev" || return 1
  else
    git -C "$slot" checkout -q -f --no-recurse-submodules --detach "$rev" || return 1
  fi
  git -C "$slot" clean -qfd -e .build -e .tc 2>/dev/null
  link_inputs "$slot"
}

warm_rev() {
  local s; s=$(cat "$CACHE/bin/latest" 2>/dev/null)
  if [ -n "$s" ] && git -C "$APP" cat-file -e "$s^{commit}" 2>/dev/null; then echo "$s"; else git -C "$APP" rev-parse origin/loom; fi
}

cmd_lease() {
  local wt="$1" rev="${2:-}"
  [ -e "$wt" ] || [ -L "$wt" ] && die "$wt already exists; pick a new name (a plain worktree can't be warmed in place: its .build would rebuild from scratch)"
  mkdir -p "$(dirname "$wt")"
  wt="$(cd "$(dirname "$wt")" && pwd)/$(basename "$wt")"
  git -C "$APP" fetch -q --no-recurse-submodules origin loom 2>/dev/null
  case "$rev" in ""|--warm) rev=$(warm_rev) ;; --latest) rev=$(git -C "$APP" rev-parse origin/loom) ;; *) rev=$(git -C "$APP" rev-parse --verify -q "$rev^{commit}") || die "unknown revision $2" ;; esac
  pool_lock
  local n; n=$(take_slot "$wt") || { pool_unlock; die "all $MAX slots are leased (tools/wt-warm.sh --list); release one or raise TM_WARM_SLOTS"; }
  ln -s "$SLOTS/$n" "$wt"
  pool_unlock
  local was; was=$(git -C "$SLOTS/$n" rev-parse --short HEAD 2>/dev/null)
  reset_slot "$SLOTS/$n" "$rev" || { rm -f "$wt" "$SLOTS/$n.lease"; die "checkout of $rev in slot $n failed"; }
  echo "$wt -> slot $n ($SLOTS/$n), at $(git -C "$SLOTS/$n" log -1 --format='%h %cr' HEAD), slot was at ${was:-new}"
  [ -d "$CACHE/bin/$rev" ] && echo "base binaries for this commit: $CACHE/bin/$rev/<lab>/<lab>  (tools/wt-warm.sh --bin <lab>)"
  echo "release with: tools/wt-warm.sh --release $wt"
}

cmd_release() {
  local wt="$1" force="${2:-}"
  [ -L "$wt" ] || die "$wt is not a leased worktree link"
  local slot; slot="$(cd "$wt" && pwd -P)"
  case "$slot" in "$(cd "$SLOTS" && pwd -P)"/*) ;; *) die "$wt does not point into $SLOTS" ;; esac
  local n; n="$(basename "$slot")"
  if [ "$force" != "--force" ]; then
    local pending p
    local -a paths=(.)
    pending=$(git -C "$slot" status --porcelain --untracked-files=no --ignore-submodules=all) || die "could not check $wt for uncommitted changes"
    [ -z "$pending" ] || die "$wt has uncommitted changes; land or stash them, or pass --force"
    # The next lease cleans untracked files. Only exempt its retained caches and links we recreate.
    for p in $(shared_inputs); do
      if [ -L "$slot/$p" ] && [ "$(readlink "$slot/$p")" = "$APP/$p" ]; then
        paths+=(":(exclude,literal)$p")
      fi
    done
    pending=$(git -C "$slot" ls-files --others --exclude-standard --exclude=.build --exclude=.tc -- "${paths[@]}") || die "could not check $wt for untracked files"
    [ -z "$pending" ] || die "$wt has untracked files; add or stash them, or pass --force"
    git -C "$APP" fetch -q --no-recurse-submodules origin loom 2>/dev/null
    git -C "$slot" merge-base --is-ancestor HEAD origin/loom 2>/dev/null || die "$wt has commits that are not on origin/loom ($(git -C "$slot" log --oneline origin/loom..HEAD | wc -l | tr -d ' ')); push them first, or pass --force (they stay reachable through the reflog)"
  fi
  pool_lock
  rm -f "$wt" "$SLOTS/$n.lease"
  pool_unlock
  echo "released slot $n"
}

cmd_list() {
  local n
  for n in $(seq 1 "$MAX"); do
    [ -e "$SLOTS/$n/.git" ] || continue
    local state="free"; lease_alive "$n" && state="leased by $(lessee "$n")"
    local sizes; sizes=$(du -sh "$SLOTS/$n"/tools/*/.build "$SLOTS/$n"/packages/Loom/.build 2>/dev/null | awk '{split($2,a,"/"); printf "%s %s, ", a[length(a)-1], $1}')
    echo "slot $n: $(git -C "$SLOTS/$n" log -1 --format='%h %cr' HEAD), $state; warm: ${sizes:-nothing}"
  done
  echo "base binaries (latest $(cut -c1-10 "$CACHE/bin/latest" 2>/dev/null)):"
  ls -t "$CACHE/bin" 2>/dev/null | grep -E '^[0-9a-f]{40}$' | head -10 | while read -r s; do echo "  ${s:0:10} $(ls "$CACHE/bin/$s" | grep -v '^src$' | tr '\n' ' ')"; done
}

cmd_bin() {
  local lab="$1" rev="${2:-}"
  if [ -z "$rev" ]; then rev=$(git merge-base HEAD origin/loom 2>/dev/null) || die "no merge-base with origin/loom here; pass a revision"; fi
  rev=$(git -C "$APP" rev-parse --verify -q "$rev^{commit}") || die "unknown revision"
  local b="$CACHE/bin/$rev/$lab/$lab"
  [ -x "$b" ] || { echo "wt-warm: no stored $lab for ${rev:0:10} (stored: $(ls "$CACHE/bin" | grep -cE '^[0-9a-f]{40}$') commits; tools/cache-refresh.sh builds origin/loom)" >&2; exit 1; }
  echo "$b"
}

case "${1:-}" in
  ""|-h|--help) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  --release) [ $# -ge 2 ] || die "usage: --release <worktree> [--force]"; cmd_release "$2" "${3:-}" ;;
  --list) cmd_list ;;
  --link) [ $# -ge 2 ] || die "usage: --link <worktree>"; link_inputs "$(cd "$2" && pwd -P)" || exit 1; echo "prepared submodules and build inputs in $2" ;;
  --bin) [ $# -ge 2 ] || die "usage: --bin <lab> [<rev>]"; cmd_bin "$2" "${3:-}" ;;
  --take-slot) pool_lock; take_slot "$2" "${3:-}"; r=$?; pool_unlock; exit $r ;;
  --free-slot) pool_lock; rm -f "$SLOTS/$2.lease"; pool_unlock ;;
  --reset-slot) reset_slot "$SLOTS/$2" "$3" ;;
  -*) die "unknown option $1" ;;
  *) cmd_lease "$1" "${2:-}" ;;
esac
