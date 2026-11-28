---
id: tunnel
name: Cloudflare Quick Tunnel
summary: Temporary public https link to an app running in the VM, no account needed.
---

# Cloudflare Quick Tunnel
Start the app first, detached so it outlives your command (it must listen on 127.0.0.1 or 0.0.0.0):

    cd ~/my-app && setsid nohup python3 -m http.server 3000 >/tmp/app.log 2>&1 < /dev/null &

Then:

    quick-tunnel 3000        # prints https://<random>.trycloudflare.com
    quick-tunnel list
    quick-tunnel stop 3000   # or: quick-tunnel stop

No account or key. The link is random, temporary and public: anyone with it can open the app, and it stops when the tunnel or the VM stops. Use it for demos and previews; use Vercel, Render or Railway for anything that should stay up. Tell the user it's temporary and stop it when they're done.

## Setup

```bash setup
case "$(uname -m)" in aarch64|arm64) arch=arm64 ;; *) arch=amd64 ;; esac
mkdir -p "$HOME/.harness/plugins/tunnel"
curl -fsSL "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-$arch" -o "$HOME/.harness/plugins/tunnel/cloudflared.tmp"
chmod +x "$HOME/.harness/plugins/tunnel/cloudflared.tmp"
mv "$HOME/.harness/plugins/tunnel/cloudflared.tmp" "$HOME/.harness/plugins/tunnel/cloudflared"
"$HOME/.harness/plugins/tunnel/cloudflared" --version
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/quick-tunnel" <<'HARNESS_PLUGIN_HELPER'
#!/bin/sh
dir="$HOME/.harness/plugins/tunnel"
case "$1" in
  ""|-h|--help)
    echo "usage: quick-tunnel PORT | quick-tunnel list | quick-tunnel stop [PORT]" >&2; exit 1 ;;
  list)
    for pid in "$dir"/*.pid; do [ -f "$pid" ] || continue; port=$(basename "$pid" .pid); kill -0 "$(cat "$pid")" 2>/dev/null && echo "$port $(cat "$dir/$port.url" 2>/dev/null)"; done; exit 0 ;;
  stop)
    for pid in "$dir"/${2:-*}.pid; do [ -f "$pid" ] || continue; kill "$(cat "$pid")" 2>/dev/null; rm -f "$pid" "${pid%.pid}.url"; done; echo stopped; exit 0 ;;
esac
port="$1"
case "$port" in *[!0-9]*) echo "PORT must be a number" >&2; exit 1 ;; esac
if [ -f "$dir/$port.pid" ] && kill -0 "$(cat "$dir/$port.pid")" 2>/dev/null; then cat "$dir/$port.url"; exit 0; fi
log="$dir/$port.log"
: > "$log"
setsid nohup "$dir/cloudflared" tunnel --no-autoupdate --protocol http2 --url "http://127.0.0.1:$port" >"$log" 2>&1 < /dev/null &
echo $! > "$dir/$port.pid"
for attempt in $(seq 1 40); do
  url=$(grep -o 'https://[a-z0-9-]*\.trycloudflare\.com' "$log" | head -n 1)
  if [ -n "$url" ] && grep -q "Registered tunnel connection" "$log"; then echo "$url" > "$dir/$port.url"; echo "$url"; exit 0; fi
  kill -0 "$(cat "$dir/$port.pid")" 2>/dev/null || break
  sleep 1
done
echo "the tunnel didn't start; see $log" >&2
exit 1
HARNESS_PLUGIN_HELPER
chmod +x "$HOME/.local/bin/quick-tunnel"
```
