---
id: github
name: GitHub
summary: Clones, pushes and uses the GitHub API with the user's token.
secrets:
  GITHUB_TOKEN: A GitHub personal access token: github.com/settings/tokens.
---

# GitHub
git clone/pull/push over https://github.com/... authenticate automatically.
REST API:

    github-api GET /user/repos
    github-api POST /repos/OWNER/REPO/issues -d '{"title":"Bug","body":"..."}'

Ask the user before pushing, opening pull requests or changing anything on GitHub.

## Setup

```bash setup
git config --global credential.https://github.com.helper '!f() { [ -f "$HOME/.harness/secrets.env" ] && . "$HOME/.harness/secrets.env"; echo username=x-access-token; echo "password=$GITHUB_TOKEN"; }; f'
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/github-api" <<'HARNESS_PLUGIN_HELPER'
#!/bin/sh
[ -f "$HOME/.harness/secrets.env" ] && . "$HOME/.harness/secrets.env"
[ -n "$GITHUB_TOKEN" ] || { echo "GITHUB_TOKEN is not set; ask the user with request_secret" >&2; exit 1; }
method="$1"; path="$2"; shift 2
exec curl -fsS -X "$method" -H "Authorization: Bearer $GITHUB_TOKEN" -H "Accept: application/vnd.github+json" "https://api.github.com$path" "$@"
HARNESS_PLUGIN_HELPER
chmod +x "$HOME/.local/bin/github-api"
if [ ! -x "$HOME/.harness/plugins/github/gh/bin/gh" ]; then
  case "$(uname -m)" in aarch64|arm64) arch=arm64 ;; *) arch=amd64 ;; esac
  mkdir -p "$HOME/.harness/plugins/github/gh"
  curl -fsSL "https://github.com/cli/cli/releases/download/v2.63.2/gh_2.63.2_linux_$arch.tar.gz" | tar -xz -C "$HOME/.harness/plugins/github/gh" --strip-components=1
fi
"$HOME/.harness/plugins/github/gh/bin/gh" --version
```
