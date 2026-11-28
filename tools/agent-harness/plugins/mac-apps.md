---
id: mac-apps
name: Mac apps
summary: Sees and operates apps on this Mac through their accessibility tree (agent-desktop).
kind: mcp
command: teleharness mac-control-mcp
---

Runs agent-desktop by Vercel Labs (Apache-2.0), which is built into Dictator and on by default, so nothing is
downloaded. The first time the agent looks at an app, Dictator asks you to turn it on under Privacy & Security →
Accessibility (Device Control and Data Access on macOS 27), opens that page, and the agent continues once it's on. Looking at apps runs freely; every click, typing, launch, clipboard or
notification action asks first unless you set it to Allow. Physical mouse input stays off: the agent works through
Accessibility, and Dictator's own cursor shows where it clicks and types (turn it off in this plugin's settings).
