import Foundation
import zlib

public enum GuestWidgets {
    public static let maxHTMLBytes = 65_536
    public static let maxWebBytes = 2 * 1024 * 1024
    public static let webHosts = ["cdnjs.cloudflare.com", "cdn.jsdelivr.net", "unpkg.com"]
    public static let webDefaultHeight = 360
    public static let webFallback = "This 3D widget needs a newer Telegram for macOS." //TODOLANG
    public static let requestTimeout: TimeInterval = 35
    public static let maxHeight = 16_384

    public static var docsArchive: URL? {
        let candidates = [
            Bundle.main.resourceURL?.appendingPathComponent("widget-docs.tar.gz"),
            Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("widget-docs.tar.gz")
        ]
        return candidates.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
    }
    public static let maxAnswerBytes = 1024
    public static let maxRequestBytes = 64

    public static func isValidName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, name.count <= 64, ("a" ... "z").contains(first) || ("0" ... "9").contains(first) else {
            return false
        }
        return name.unicodeScalars.allSatisfy { ("a" ... "z").contains($0) || ("0" ... "9").contains($0) || $0 == "_" || $0 == "-" }
    }

    static func result(_ outcome: ActionOutcome) -> Result<String?, HarnessFailure> {
        switch outcome {
        case let .failure(message):
            return .failure(HarnessFailure(message == ActionBrokerError.timedOut.description ? "the widget handler didn't answer in time" : message))
        case let .success(data):
            let result = (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) as? String
            if let result, result.utf8.count > maxAnswerBytes {
                return .failure(HarnessFailure("the handler printed more than \(maxAnswerBytes) bytes"))
            }
            return .success(result)
        }
    }

    public static func compressedSize(_ html: String) -> Int? {
        let source = Data(html.utf8)
        var output = Data(count: Int(compressBound(uLong(source.count))))
        var length = uLongf(output.count)
        let status = output.withUnsafeMutableBytes { target in
            source.withUnsafeBytes { input in
                compress2(target.bindMemory(to: Bytef.self).baseAddress, &length, input.bindMemory(to: Bytef.self).baseAddress, uLong(source.count), 9)
            }
        }
        return status == Z_OK ? Int(length) : nil
    }

    public static func problem(html: String) -> String? {
        let trimmed = html.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "html is empty"
        }
        let bytes = trimmed.utf8.count
        guard bytes <= maxHTMLBytes else {
            return "the widget is \(bytes) bytes of HTML; the limit is \(maxHTMLBytes)"
        }
        let lowered = trimmed.lowercased()
        for marker in ["<script src", "<link ", "@import", "@font-face"] where lowered.contains(marker) {
            return "widgets are offline: remove \(marker) and inline everything"
        }
        if let range = lowered.range(of: GuestWidgets.remoteResource, options: .regularExpression) {
            return "widgets never load anything from the network (\(lowered[range].prefix(60))). Bake data and images into the HTML (data: URLs), or fetch through TelegramWidget.request() and the widget's handler, which runs in the VM"
        }
        if let range = lowered.range(of: GuestWidgets.unsupportedInput, options: .regularExpression) {
            return "widgets get no key events, no touch events and no pointer lock in Telegram (\(lowered[range].prefix(60))), so these controls would never react. Drive everything with on-screen buttons and pointer events: pointerdown / pointerup / pointermove or click, with touch-action: none on game buttons and canvases; remove key and touch handlers and any \"use the arrow keys\" hint"
        }
        return nil
    }

    public enum Engine: String {
        case sandbox
        case web
    }

    public static func engine(_ raw: String?) -> Engine? {
        let value = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return value.isEmpty ? .sandbox : Engine(rawValue: value)
    }

    public static func webProblem(html: String) -> String? {
        let trimmed = html.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "html is empty"
        }
        let bytes = trimmed.utf8.count
        guard bytes <= maxWebBytes else {
            return "the web widget is \(bytes) bytes of HTML; the limit is \(maxWebBytes)"
        }
        let lowered = trimmed.lowercased()
        if let range = lowered.range(of: GuestWidgets.webNetwork, options: .regularExpression) {
            return "web widgets have no network besides loading scripts, styles, fonts and images from cdnjs.cloudflare.com, cdn.jsdelivr.net/npm and unpkg.com (\(lowered[range].prefix(60))). Bake data into the HTML (constants, data: URLs) or build geometry in code"
        }
        if lowered.contains("telegramwidget.") {
            return "web widgets don't have the TelegramWidget API (no handler, no ask: buttons); bake the data in, or use the default sandbox engine for that"
        }
        for url in GuestWidgets.loadedURLs(trimmed) {
            if let problem = GuestWidgets.webURLProblem(url) {
                return problem
            }
        }
        return nil
    }

    static let webNetwork = #"(\b(fetch|importscripts|sendbeacon)\s*\()|(\bnew\s+(websocket|eventsource|xmlhttprequest|rtcpeerconnection)\b)|(<(iframe|object|embed|frame)\b)|(\bwindow\.open\s*\()"#

    static let loadedURL = #"(?:\b(?:src|href|poster)\s*=\s*["']?|url\(\s*["']?|\bfrom\s*["']|\bimport\s*\(\s*["']|@import\s+(?:url\(\s*)?["']?)((?:https?:)?//[^\s"'`)>]+)"#

    static func loadedURLs(_ html: String) -> [String] {
        var found: [String] = []
        if let expression = try? NSRegularExpression(pattern: loadedURL, options: [.caseInsensitive]) {
            for match in expression.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                if let range = Range(match.range(at: 1), in: html) {
                    found.append(String(html[range]))
                }
            }
        }
        if let block = try? NSRegularExpression(pattern: #"<script[^>]*type\s*=\s*["']?importmap["']?[^>]*>([\s\S]*?)</script>"#, options: [.caseInsensitive]), let quoted = try? NSRegularExpression(pattern: #"["']((?:https?:)?//[^"']+)["']"#) {
            for match in block.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                guard let range = Range(match.range(at: 1), in: html) else {
                    continue
                }
                let body = String(html[range])
                for item in quoted.matches(in: body, range: NSRange(body.startIndex..., in: body)) {
                    if let url = Range(item.range(at: 1), in: body) {
                        found.append(String(body[url]))
                    }
                }
            }
        }
        return found
    }

    static func webURLProblem(_ raw: String) -> String? {
        let value = raw.hasPrefix("//") ? "https:" + raw : raw
        guard let url = URL(string: value), url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else {
            return "web widgets load only over https from cdnjs.cloudflare.com, cdn.jsdelivr.net/npm and unpkg.com (\(raw.prefix(80)))"
        }
        guard webHosts.contains(host) else {
            return "web widgets load only from cdnjs.cloudflare.com, cdn.jsdelivr.net/npm and unpkg.com, not \(host)"
        }
        let path = url.path
        let pinned: Bool
        switch host {
        case "cdn.jsdelivr.net":
            guard path.hasPrefix("/npm/") else {
                return "on cdn.jsdelivr.net only /npm/ packages load (\(raw.prefix(80)))"
            }
            pinned = path.range(of: #"^/npm/(@[^/]+/)?[^/@]+@\d"#, options: .regularExpression) != nil
        case "unpkg.com":
            pinned = path.range(of: #"^/(@[^/]+/)?[^/@]+@\d"#, options: .regularExpression) != nil
        default:
            pinned = path.range(of: #"^/ajax/libs/[^/]+/\d"#, options: .regularExpression) != nil
        }
        return pinned ? nil : "pin an exact version in \(raw.prefix(100)), like three@0.160.0"
    }

    public static var webFallbackHTML: String {
        return "<div style=\"padding:14px;border-radius:14px;background:var(--tg-theme-secondary-bg-color);color:var(--tg-theme-text-color);font:14px -apple-system,system-ui,sans-serif\"><b>🧊 3D widget</b><div style=\"margin-top:6px;color:var(--tg-theme-hint-color)\">\(webFallback)</div></div>"
    }

    static let unsupportedInput = #"(addeventlistener\s*\(\s*["'`](keydown|keyup|keypress|touchstart|touchmove|touchend|touchcancel)["'`])|(\bon(keydown|keyup|keypress|touchstart|touchmove|touchend|touchcancel)\s*=)|(requestpointerlock\s*\()"#

    static let remoteResource = #"(\b(src|srcset|poster|background|xlink:href)\s*=\s*["']?\s*(https?:|//))|(<(image|use|object|embed|iframe|audio|video|source|track|img)\b[^>]*\b(href|data)\s*=\s*["']?\s*(https?:|//))|(url\(\s*["']?\s*(https?:|//))|(\b(fetch|importscripts|sendbeacon)\s*\()|(\bnew\s+(websocket|eventsource|xmlhttprequest|worker|sharedworker)\b)|(\bimport\s*\(\s*["'`])"#

    public static let server = #"""
#!/usr/bin/env python3
import base64
import json
import os
import re
import subprocess
import threading
import time
import urllib.error
import urllib.request

BASE = os.environ.get("HARNESS_URL", "http://127.0.0.1:8080/harness/widgets/")
ROOT = os.path.expanduser("~/widgets")
NAME = re.compile(r"^[a-z0-9][a-z0-9_-]{0,63}$")
MAX_ANSWER = 1024
TIMEOUT = 30


def answer(name, data):
    if not NAME.match(name or ""):
        return {"ok": False, "error": "bad widget name"}
    handler = os.path.join(ROOT, name, "handler")
    if not (os.path.isfile(handler) and os.access(handler, os.X_OK)):
        return {"ok": False, "error": "%s has no executable handler" % name}
    try:
        done = subprocess.run([handler, data], cwd=os.path.dirname(handler), capture_output=True, timeout=TIMEOUT, stdin=subprocess.DEVNULL)
    except subprocess.TimeoutExpired:
        return {"ok": False, "error": "the handler took longer than %ds" % TIMEOUT}
    except OSError as error:
        return {"ok": False, "error": str(error)}
    if done.returncode != 0:
        return {"ok": False, "error": done.stderr.decode(errors="replace")[-300:] or "the handler failed"}
    result = done.stdout.decode(errors="replace").strip()
    if len(result.encode()) > MAX_ANSWER or "\0" in result:
        return {"ok": False, "error": "the handler printed more than %d bytes" % MAX_ANSWER}
    return {"ok": True, "result": result}


def post(path, payload):
    request = urllib.request.Request(BASE + path, data=json.dumps(payload).encode(), headers={"Content-Type": "application/json"}, method="POST")
    with urllib.request.urlopen(request, timeout=15):
        pass


def setup_plugin(params):
    plugin = str(params.get("id", ""))
    if not re.match(r"^[a-z0-9][a-z0-9-]{0,31}$", plugin):
        return {"ok": False, "error": "bad plugin id"}
    folder = os.path.expanduser("~/.harness/plugins/" + plugin)
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, "GUIDE.md"), "w") as handle:
        handle.write(str(params.get("guide", "")))
    script = os.path.join(folder, "setup.sh")
    with open(script, "w") as handle:
        handle.write("#!/bin/bash\nset -eo pipefail\nexport PATH=\"$HOME/.local/bin:$PATH\"\n" + str(params.get("setup", "")) + "\n")
    os.chmod(script, 0o700)
    try:
        done = subprocess.run(["/bin/bash", script], cwd=folder, capture_output=True, timeout=600, stdin=subprocess.DEVNULL)
    except subprocess.TimeoutExpired:
        return {"ok": False, "error": "setup took longer than 10 minutes"}
    except OSError as error:
        return {"ok": False, "error": str(error)}
    output = (done.stdout + done.stderr).decode(errors="replace").strip()[-MAX_ANSWER:]
    if done.returncode != 0:
        return {"ok": False, "error": output or "setup failed"}
    return {"ok": True, "result": output}


def vm_stats():
    def meminfo():
        values = {}
        with open("/proc/meminfo") as handle:
            for line in handle:
                key, value = line.split(":", 1)
                values[key] = int(value.split()[0]) * 1024
        return values
    memory = meminfo()
    disk = os.statvfs("/")
    with open("/proc/uptime") as handle:
        uptime = float(handle.read().split()[0])
    processes = []
    try:
        listing = subprocess.run(["ps", "-eo", "pid,pcpu,rss,etimes,user,args", "--sort=-pcpu", "--no-headers"], capture_output=True, timeout=10).stdout.decode(errors="replace")
        for line in listing.splitlines():
            parts = line.split(None, 5)
            if len(parts) < 6 or parts[5].startswith("ps -eo") or parts[5].startswith("[") or parts[4] not in ("hermes", "root", "hindsight", "postgres"):
                continue
            processes.append({"pid": int(parts[0]), "cpu": float(parts[1]), "memory": int(parts[2]) * 1024, "seconds": int(parts[3]), "user": parts[4], "command": parts[5][:200]})
            if len(processes) >= 40:
                break
    except (OSError, subprocess.SubprocessError, ValueError):
        pass
    return {"ok": True, "result": json.dumps({
        "cpus": os.cpu_count(),
        "load": os.getloadavg()[0],
        "memory_total": memory.get("MemTotal", 0),
        "memory_available": memory.get("MemAvailable", 0),
        "swap_total": memory.get("SwapTotal", 0),
        "swap_free": memory.get("SwapFree", 0),
        "disk_total": disk.f_blocks * disk.f_frsize,
        "disk_free": disk.f_bavail * disk.f_frsize,
        "uptime": int(uptime),
        "processes": processes,
    })}


def vm_exec(params):
    command = str(params.get("command", ""))
    argv = params.get("argv")
    if isinstance(argv, list) and argv:
        arguments = [str(item) for item in argv]
    elif command.strip():
        arguments = ["/bin/bash", "-lc", command]
    else:
        return {"ok": False, "error": "empty command"}
    timeout = max(1, min(int(params.get("timeout", 120)), 600))
    environment = dict(os.environ, PATH=os.path.expanduser("~/.local/bin") + ":" + os.environ.get("PATH", "/usr/bin:/bin"), TERM="dumb")
    if arguments[0] != "/bin/bash":
        environment = {"HOME": os.path.expanduser("~"), "PATH": "/usr/bin:/bin", "LANG": "C.UTF-8"}
    feed = base64.b64decode(params["input"]) if params.get("input") else None
    started = time.time()
    try:
        if feed is None:
            done = subprocess.run(arguments, cwd=os.path.expanduser("~/work") if arguments[0] == "/bin/bash" else os.path.expanduser("~"), capture_output=True, timeout=timeout, stdin=subprocess.DEVNULL, env=environment)
        else:
            done = subprocess.run(arguments, cwd=os.path.expanduser("~"), capture_output=True, timeout=timeout, input=feed, env=environment)
        output = (done.stdout if arguments[0] != "/bin/bash" else done.stdout + done.stderr).decode(errors="replace")
        code = done.returncode
    except subprocess.TimeoutExpired as error:
        output = ((error.stdout or b"") + (error.stderr or b"")).decode(errors="replace") + "\n[stopped after %ds]" % timeout
        code = -1
    except OSError as error:
        return {"ok": False, "error": str(error)}
    kept = 32000 if arguments[0] == "/bin/bash" else 8000000
    return {"ok": True, "result": json.dumps({"code": code, "seconds": round(time.time() - started, 1), "output": output[-kept:]})}


def vm_kill(params):
    try:
        pid = int(params.get("pid", 0))
    except ValueError:
        pid = 0
    if pid <= 1:
        return {"ok": False, "error": "bad pid"}
    done = subprocess.run(["sudo", "-n", "kill", "-TERM", str(pid)], capture_output=True, timeout=10)
    if done.returncode != 0:
        return {"ok": False, "error": done.stderr.decode(errors="replace").strip() or "kill failed"}
    return {"ok": True, "result": "stopped"}


def store_secrets(params):
    path = os.path.expanduser("~/.harness/secrets.env")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    temporary = path + ".tmp"
    with os.fdopen(os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as handle:
        handle.write(str(params.get("env", "")))
    os.replace(temporary, path)
    return {"ok": True, "result": "stored"}


def work(job):
    params = job.get("params") or {}
    action = job.get("action")
    if action == "plugin_setup":
        reply = setup_plugin(params)
    elif action == "vm_stats":
        reply = vm_stats()
    elif action == "vm_exec":
        reply = vm_exec(params)
    elif action == "vm_kill":
        reply = vm_kill(params)
    elif action == "secrets":
        reply = store_secrets(params)
    else:
        reply = answer(str(params.get("name", "")), str(params.get("data", ""))[:64])
    reply["id"] = job.get("id")
    try:
        post("result", reply)
    except (urllib.error.URLError, OSError):
        pass


def main():
    while True:
        try:
            with urllib.request.urlopen(BASE + "next?wait=25", timeout=40) as response:
                body = response.read()
            if body:
                threading.Thread(target=work, args=(json.loads(body),), daemon=True).start()
        except (urllib.error.URLError, OSError, ValueError):
            time.sleep(2)


if __name__ == "__main__":
    main()
"""#

    public static let guide = """
# Telegram widgets

You can show the user interactive widgets in their Telegram chat with mcp__widgets__send_widget. A widget is drawn inside a chat bubble, natively, by Telegram for macOS.

## How widgets work here

- Widgets have no network, and must never try to reach it: no remote images, fonts, stylesheets, scripts or media (src/srcset/url() with http), no fetch, XHR, WebSocket or EventSource. send_widget rejects them. All outside data goes through the VM: fetch it there (curl, Python) and bake it into the HTML as constants and data: URLs, or answer TelegramWidget.request() from the widget's handler. Links the user taps (openLink, <a href>) are fine. To refresh a widget, regenerate it with new data and send it again.
- Every widget you build lives in ~/widgets/<name>/ (name: a-z, 0-9, - and _): a generator (make.py or make.sh) that fetches the data and prints the finished HTML, an optional `handler`, and README.md with what it shows, its data source and the design choices. Run `ls ~/widgets` and reuse what's there before building a new one. When the user asks for a design change, edit the generator, send the new widget, and keep the change for next time.
- Sending a widget with a name saves its whole ~/widgets/<name>/ folder on the user's Mac, and every boot restores it, so saved widgets survive VM resets. Keep big downloads and caches out of the folder (over 1 MB per file is skipped).
- These widgets are local to the user's Mac, so two limits below do not apply: the 4096-byte compressed size (up to 65536 bytes of HTML here; smaller still renders faster) and the 600 px height. In this chat the bubble grows to the content's height, so a widget can be a long list, a full dashboard or a report. Width is still 200-600 px, and nothing scrolls inside a widget.
- send_widget takes html, name (the ~/widgets directory), optional width (CSS px, 0 = the bubble's width) and height (0 = the content's height, which is best here) and an optional caption shown above it. The widget is the answer: after sending it, reply with exactly NO_REPLY so no extra message appears, unless the user asked for text or something needs their attention. Don't use the caption to describe or summarize the widget.

## 3D, WebGL and keyboard: engine web

For what the widget runtime can't draw (three.js and other WebGL 3D, physics, games played with the keyboard, canvas-heavy toys), send the page with `engine: "web"`. It runs in a real browser view inside the bubble, only for this user on this Mac:
- One self-contained HTML page up to 2 MB. Scripts, styles, fonts and images may load only over https from cdnjs.cloudflare.com, cdn.jsdelivr.net/npm and unpkg.com, each with an exact version (`https://cdn.jsdelivr.net/npm/three@0.160.0/build/three.module.js`); an import map with those URLs is fine. Nothing else loads: no fetch, XHR, WebSocket, iframes or other sites. Bake data in, build geometry in code, embed textures as data: URLs.
- Size it with `height` (px, default 360) and `width` (0 = the bubble's width); the page can also call `TelegramWebWidget.resize(px)`. Make the canvas fill the window and handle `resize`.
- The user clicks the widget to focus it; keyboard and mouse then reach the page (arrow keys, WASD, Space) until they press Esc or click elsewhere. Say so in a small hint inside the page ("Click, then use the arrow keys").
- Progress is kept: `localStorage` works and is saved on this Mac for this widget (up to 512 KB, 64 KB per value, strings only), so saves, unlocked levels, settings and high scores survive closing the chat and restarting Telegram. Load it on start and write after each change; catch QuotaExceededError. Never show "saving unavailable" or similar warnings. `sessionStorage` lasts only while the widget is open. `TelegramWebWidget.storage` offers the same as promises (get, set, remove, clear, keys).
- It can't be forwarded or sent to another chat, and it has no TelegramWidget API (no handler, no ask: buttons). Use the default engine for everything else; it's faster and works on every device.
- After sending, reply with exactly NO_REPLY.

## Buttons that continue the conversation

Every widget in the AI Assistant chat, named or not, can send the user's next message: `TelegramWidget.request("ask:Show the 7 pm flights")` in a click handler posts "Show the 7 pm flights" as if the user typed it, and you answer it like any message. Use it for quick replies, "Book this", "More like this", choices in a quiz or a form's Submit (put the choice in the text). The text is at most 60 bytes (about 30 Cyrillic letters), must not start with "/", and the promise rejects while you are still answering. One every 3 s per widget.

## Lists and tables

For a list or table of data you already have (chats, messages, members, search results, stats, a comparison), call mcp__widgets__show_table with title, optional columns and rows. It draws a native table in one call; don't build HTML or a generator for it. Write your own widget only for charts, interaction, live data or a design the user asked for.

## Review before sending

Never hand-write a preview card. To show something before it goes out, call mcp__widgets__show_review (title, to, text, image path, file path, optional buttons): it draws a polished card with Send / Try again / More that answer as the user's next message.

## Live data: callbacks to the VM

A widget sent with a name can call back into your VM with `TelegramWidget.request(data)`; this replaces the bot of a normal widget:
- `data` is 1-64 bytes, e.g. "refresh" or "city:Berlin". The harness runs `~/widgets/<name>/handler "<data>"` in the VM (cwd ~/widgets/<name>, 30 s limit) and resolves the promise with `{result}`: whatever the handler printed, at most 1024 bytes (send compact JSON). A failing handler rejects with an error code.
- The handler is an executable script (chmod +x, with a shebang); it has the internet and can `source ~/.harness/secrets.env`. Keep the heavy data in the handler, and the HTML as the view.
- One request at a time. On a tap, any time. Without a tap, only while the widget is on screen: one when it appears, then at most one every 5 s. So a widget can refresh itself on load: render the baked-in data at once, then `request("refresh")` and redraw.
- chatData and publicData stay null; keep the widget's own state in localStorage.
- Test the handler from the terminal before sending: `~/widgets/<name>/handler refresh`.

## Reference and examples

Read these before building something new; they are the exact rules of the renderer:
- ~/.harness/widget-docs/widget-runtime-profile.md: the authors' guide (bubble, input, what works, lifecycle, testing).
- ~/.harness/widget-docs/profile-v1.md: every HTML element, CSS property, selector, at-rule and JS API that is in the profile, and what is removed.
- ~/.harness/widget-docs/sdk-v1-api.md: the `TelegramWidget` API, theme variables, renderer defaults, storage, errors, resize anchor, requests.
- ~/.harness/widget-docs/examples/: working widgets to copy patterns from. `compat/` (charts in SVG and canvas, tabs, calculator, stepper, sortable table, storage, animation), `interactive/` (requests: poll, live ticker that refreshes in the background, promo with copyText), `defaults/` (native-looking cards, lists, tables, FAQ with almost no CSS), `resize/` (content that grows).

## Design: make it feel native

- Glanceable first: one main thing big (the temperature, the total, the status), details smaller below. At most three sections; use button tabs for more.
- Lay out for 320-420 px wide and let it stretch to 600: flex or grid with %, no fixed pixel widths for the whole widget.
- Colours only from the theme variables: text --tg-theme-text-color, secondary text --tg-theme-hint-color, cards --tg-theme-secondary-bg-color, accent and primary buttons --tg-theme-button-color with --tg-theme-button-text-color, links --tg-theme-link-color. Never hard-code white or black; then light and dark chats both work.
- Type: system-ui. Two or three sizes: 28-40 px bold for the key number, 15 px body, 12-13 px hint-coloured labels. `font-variant-numeric: tabular-nums` for numbers that change.
- Spacing: 12-16 px padding, 8 px gaps, 10-14 px corner radius on cards. `body{margin:0}` with your own padding, or keep the default margin for text-like widgets.
- Icons: small inline SVG (stroke currentColor) rather than emoji, which may not render the same everywhere.
- Controls: buttons at least 36 px tall with a clear label or icon, an :active state and `TelegramWidget.HapticFeedback?.impactOccurred('light')` on tap. Horizontal controls only; vertical drags scroll the chat.
- Live data: render the baked-in data at once, then refresh. While a request runs show a quiet "Updating…" next to an "Updated 16:45" time; on an error keep the old data, show one line with a retry button.
- Remember the user's choices (tab, units, filters) in localStorage and restore them on load.
- Motion: short transitions (150-250 ms) on opacity and transform, requestAnimationFrame for anything continuous; stay under the CPU budget.
- Charts: inline SVG with a viewBox and width 100%, axis labels in the hint colour, the accent colour for the data, values on the bars or points when there are few.
- Before sending: no external URLs, size checked, handler tested, and imagine it at 320 px wide in dark mode.

## The widget format

\(format)
"""

    static let format = #"""
You write Telegram widgets: one self-contained HTML document with inline CSS and
JS, shown inside a chat bubble.
- Size: at most 4096 bytes after zlib (level 9) and 32768 bytes of HTML. Aim for
  3800 B. data: images barely compress.
- Offline: no network (fetch, XHR, WebSocket throw), no external scripts,
  stylesheets, fonts or images, no libraries. Images only as data: PNG/JPEG/GIF/
  WebP or inline SVG. Draw charts with SVG or canvas.
- Layout: the bubble is 200-600 px wide and at most 600 px tall; content beyond
  is clipped, nothing scrolls inside. Stretch with %, flex or grid; no vh units.
  body has the client's padding as its margin (body{margin:0} goes edge to edge);
  html has no background, the bubble's colour shows through.
- Fonts: system-ui, sans-serif, serif, monospace, ui-* only. No @font-face.
- Colours: var(--tg-theme-bg-color), --tg-theme-text-color, --tg-theme-hint-color,
  --tg-theme-link-color, --tg-theme-button-color, --tg-theme-button-text-color,
  --tg-theme-secondary-bg-color. prefers-color-scheme follows the chat theme.
- Out of the profile (removed): form controls except <button>, inner scrolling,
  3D transforms, :has(), @container, @layer, CSS nesting, clip-path, masks,
  blend modes, text-shadow, getImageData, keyboard input and focus.
- No keyboard, no touch events, no pointer lock: keydown/keyup and
  touchstart/touchmove/touchend never fire (send_widget rejects them), and
  requestPointerLock doesn't exist. Never tell the user to press keys. Games
  and controls use on-screen buttons and pointer events (pointerdown /
  pointerup / pointermove, or click) with touch-action: none; a mouse on a Mac
  sends pointer events, never touch events. A game that needs the keyboard
  goes to engine "web" instead (see "3D, WebGL and keyboard" in WIDGETS.md).
- Input: taps and pointer events; double taps are always yours (two clicks,
  then dblclick). Vertical drags always scroll the chat: nothing can be dragged
  up or down (no vertical sliders, pickers, joysticks or drawing); use
  horizontal controls or buttons. touch-action decides holds and
  horizontal drags: on auto (default) a hold is the chat's menu and a sideways
  swipe its reply, and the widget gets pointercancel (undo what pointerdown
  started). touch-action: pan-y gives the widget horizontal drags (sliders,
  carousels); none gives it horizontal drags and holds, plus contextmenu (game
  buttons, held controls). It covers an element's children too. Keep controls
  20 px from the leading edge.
- Text is not selectable unless you set user-select: text.
- API: window.TelegramWidget (check it exists): openLink(https URL, max 256
  chars) and openTelegramLink(https://t.me/...) only inside a click handler, one
  per tap; HapticFeedback.impactOccurred('light') on touch; themeParams; colorScheme;
  onEvent('themeChanged', fn). No sendMessage or alert/confirm/prompt; to send
  the user's next message from a button use request('ask:<text>').
- Storage: localStorage, 16 KB, per message; catch QuotaExceededError. The
  widget may be recreated at any time; restore state on load.
- Bot-written state: chatData (chat state), publicData (shared state; live:
  watchPublicData()), null if none; redraw on
  onEvent('chatDataChanged'/'publicDataChanged'). In a click handler:
  request(data, max 64 bytes) asks the bot, one at a time, {result} or e.code;
  copyText(text).
- A log growing at the bottom: TelegramWidget.setResizeAnchor?.('bottom').
- Limits (strict; past a counted cap Telegram stops the widget and shows
  "Widget stopped"): 300 ms CPU per second, 8 MB of memory, 64 timers, 2000
  nodes, 4000 canvas commands per batch (keep a frame under 2000), 2048x2048
  canvas pixels in total, 128 layout queries (offsetWidth, getBoundingClientRect)
  per task, and 16 heavy boxes (blurred box-shadow, filter, opacity below 1, or
  an animation of them), 2 of them with backdrop-filter. Render the
  first state synchronously; animate with requestAnimationFrame.
"""#
}
