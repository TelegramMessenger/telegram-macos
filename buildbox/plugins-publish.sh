#!/bin/bash
set -euo pipefail

usage="usage: plugins-publish.sh [--commit <telegrammacos commit>] [--source <telegrammacos checkout>]"
source_root=$(cd "$(dirname "$0")/.." && pwd)
commit=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        --commit) commit="${2:?$usage}"; shift 2 ;;
        --source) source_root=$(cd "${2:?$usage}" && pwd); shift 2 ;;
        *) echo "$usage" >&2; exit 64 ;;
    esac
done

work="${LOOM_PLUGINS_WORK:-$HOME/plugins-publish}"
key="${LOOM_PLUGINS_KEY:-$HOME/.credentials/loom-plugins-ed25519/ed25519_private_key.txt}"
secrets="${LOOM_PLUGINS_SECRETS:-$HOME/.credentials/loom-plugins.env}"
remote="${LOOM_PLUGINS_REMOTE:-git@github.com:TelegramMessenger/Loom-plugins.git}"
branch=main
repo="$work/Loom-plugins"
mkdir -p "$work"

if [ ! -f "$key" ]; then
    echo "error: no publisher key at $key" >&2
    exit 1
fi
mode=$(stat -f %Lp "$key")
if [ "$mode" != 600 ] && [ "$mode" != 400 ]; then
    echo "error: $key must be mode 600, it is $mode" >&2
    exit 1
fi

if [ -n "$commit" ]; then
    if ! git -C "$source_root" cat-file -e "$commit^{commit}" 2>/dev/null; then
        git -C "$source_root" fetch --quiet origin "$commit"
    fi
    tree="$work/telegrammacos"
    git -C "$source_root" worktree remove --force "$tree" 2>/dev/null || rm -rf "$tree"
    git -C "$source_root" worktree prune
    git -C "$source_root" worktree add --quiet --detach "$tree" "$commit"
    git -C "$tree" submodule update --init --quiet -- packages/Loom
    source_root="$tree"
fi
echo "plugins-publish: building loom-plugin-publish from $source_root ($(git -C "$source_root" rev-parse --short HEAD 2>/dev/null || echo unversioned))"

swift build -c release --product loom-plugin-publish \
    --package-path "$source_root/packages/LoomPlugins" --scratch-path "$work/build" > "$work/build.log" 2>&1 || {
    tail -60 "$work/build.log"
    exit 1
}
tool="$(swift build -c release --package-path "$source_root/packages/LoomPlugins" --scratch-path "$work/build" --show-bin-path)/loom-plugin-publish"

if [ -d "$repo/.git" ]; then
    git -C "$repo" remote set-url origin "$remote"
else
    git clone --quiet "$remote" "$repo"
fi
if git -C "$repo" ls-remote --exit-code --heads origin "$branch" > /dev/null; then
    git -C "$repo" fetch --quiet origin "$branch"
    git -C "$repo" checkout --quiet -B "$branch" "origin/$branch"
    git -C "$repo" reset --quiet --hard "origin/$branch"
    git -C "$repo" clean -fdxq
else
    echo "plugins-publish: $remote has no $branch yet; the first push carries the local $branch"
    if git -C "$repo" rev-parse --verify --quiet HEAD > /dev/null; then
        git -C "$repo" checkout --quiet -B "$branch"
    else
        git -C "$repo" symbolic-ref HEAD "refs/heads/$branch"
    fi
fi

set -- publish --repo "$repo" --key "$key"
if [ -f "$secrets" ]; then
    set -- "$@" --secrets "$secrets"
fi
report="$work/report.txt"
"$tool" "$@" | tee "$report"

git -C "$repo" add -A -- index.json
if [ -d "$repo/packages" ]; then
    git -C "$repo" add -A -- packages
fi
if ! git -C "$repo" diff --cached --quiet; then
    published=$(sed -n 's/^published //p' "$report" | paste -sd ',' - | sed 's/,/, /g')
    message="Publish ${published:-the signed index}"
    TZ=Asia/Dubai git -C "$repo" -c user.name=tmacos -c user.email= commit --quiet -m "$message"
    echo "plugins-publish: committed \"$message\""
fi

if [ "$(git -C "$repo" rev-parse HEAD 2>/dev/null)" = "$(git -C "$repo" rev-parse --verify --quiet "origin/$branch" || true)" ]; then
    echo "plugins-publish: nothing new to push"
    exit 0
fi
git -C "$repo" push --quiet origin "HEAD:refs/heads/$branch"
git -C "$repo" fetch --quiet origin "$branch"
echo "plugins-publish: pushed $(git -C "$repo" rev-parse --short HEAD) to $remote $branch"
git -C "$repo" log --oneline -5
