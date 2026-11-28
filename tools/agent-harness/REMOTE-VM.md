# Remote agent host over SSH (plan)

Status: design only, nothing is built. The first step, keeping the local VM on another drive, shipped as
Computer → Virtual machine → Storage (see "VM storage" in README).

## Headline

Run Hermes on a Linux machine the user already has (a home server, a cloud VM) instead of the local
Virtualization VM, and connect it to this Mac with one SSH connection that carries two tunnels: the guest's
`127.0.0.1:8080` back to Dictator's model proxy, and Dictator's agent link to the host's `127.0.0.1:8642`.
Everything else in Dictator (Telegram link, keys, journal, memory, the proxy and its policy) stays on the Mac.

## What runs where

| Piece | Local VM today | Remote host |
|---|---|---|
| Hermes gateway, tools, `~/work` | Debian VM on this Mac | Debian/Ubuntu host over SSH, as a dedicated `hermes` user |
| Model proxy (keys, limits, model rewrite) | Dictator on the Mac, reached by vsock at guest `127.0.0.1:8080` | unchanged; reached by `ssh -R 127.0.0.1:8080:<proxy>` |
| Agent link (`/v1/chat`, health) | Dictator → vsock port 8642 | Dictator → `ssh -L <local port>:127.0.0.1:8642` (or an SSH direct-tcpip channel) |
| Provisioning | cloud-init seed + `harness-provision` in the VM | the same `harness-provision` script run once over SSH (`sudo` needed for packages and systemd units) |
| Mac tools (Mac MCP, scripts, screenshots, local files) | on the Mac, called through the host | unchanged; they already run on the Mac side |

## How it connects

- Transport: the system `/usr/bin/ssh` as a child process (`-N -o ExitOnForwardFailure=yes -o ServerAliveInterval=15`),
  supervised like the VM: start, health check through the agent link, restart with backoff, journal its stderr.
  This reuses the user's `~/.ssh/config`, agents and known_hosts; a built-in SSH stack is not worth it.
- The proxy currently listens on vsock. For SSH it also listens on a random `127.0.0.1` port (or a Unix socket that
  `ssh -R` forwards), with the same per-boot `agentAPIKey` so nothing else on the Mac can use it.
- `AgentLink.connect` already takes a socket factory (vsock today); a TCP factory to the forwarded local port is the
  only change there.
- Health: the existing `/health` probe and the incident machinery cover "host unreachable"; a dropped SSH session is
  treated like a VM that stopped.

## Keys and trust

- Dictator never stores the SSH private key; it uses whatever `ssh` would use (agent, `~/.ssh/config`). Setup shows
  the host key fingerprint on first connect and refuses to continue on a mismatch later (`StrictHostKeyChecking=yes`).
- Model API keys stay on the Mac as today: the remote host only ever sees the proxy, never the provider keys.
- The remote `hermes` user gets the per-boot agent API key in an env file readable only by that user.

## What changes for the user

- The agent's VM isolation is gone: it has whatever access its Unix user has on that host. Setup must say so plainly.
- Internet access, disk size, CPU and memory are the host's; the Computer page shows them read-only.
- "Reset the VM" becomes "reinstall the agent" (wipe `~hermes`), no snapshot/restore of a base disk.
- Plugins that install system packages need `sudo` on the host; the toolbox install runs once at setup.
- Voice/Whisper and other heavy plugins run on the host's CPU/GPU (could be faster on a real server).

## Not in the first version

- Several hosts, or switching between the local VM and a host with running tasks.
- Hosts without systemd, non-Linux hosts, or Windows/WSL.
- Exposing anything on the host beyond `127.0.0.1` (no public ports at all).

## Effort

About 3–4 days: SSH supervisor and setup UI (1.5), proxy TCP listener + agent link TCP factory (0.5),
provisioning over SSH with sudo prompts and the host checks (1), docs, incidents and tests with a local
container over SSH (1).
