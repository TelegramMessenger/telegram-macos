import CryptoKit
import Foundation

public struct HarnessPlugin {
    public let id: String
    public let name: String
    public let summary: String
    public let detail: String
    public let capability: String
    public let symbol: String
    public let downloadMB: Int
    public let version: Int
    public let minimumMemoryMB: UInt64
    public let installScript: String
    public var previousSignatures: Set<String> = []
    public var aptFirst: String?
    public var guide: String = ""

    public var json: [String: Any] {
        ["id": id, "name": name, "summary": summary, "capability": capability, "downloadMB": downloadMB]
    }
}

public enum HarnessPlugins {
    public static let whisperPort: UInt32 = 8643
    public static let whisperModelBytes: Int64 = 148_000_000
    public static let maximumAudioBytes = 25 * 1024 * 1024

    public static let all: [HarnessPlugin] = [toolbox(), memory, whisper, speech, office, devkit, browser, search, desktop, tinyasr()]
    public static let defaults = [toolboxId, memoryId]

    public static func plugin(id: String) -> HarnessPlugin? {
        all.first { $0.id == id }
    }

    public static func signature(_ plugin: HarnessPlugin) -> String {
        let digest = SHA256.hash(data: Data((String(plugin.version) + plugin.installScript).utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    public static func isCurrent(_ plugin: HarnessPlugin, installed signature: String?) -> Bool {
        guard let signature else { return false }
        return signature == self.signature(plugin) || plugin.previousSignatures.contains(signature)
    }

    public static let toolboxId = "toolbox"
    static let toolboxVersion = 1
    static let toolboxApt = [
        "python-is-python3", "python3-pip", "python3-venv", "python3-requests", "python3-bs4", "python3-lxml", "python3-html5lib",
        "python3-pil", "python3-numpy", "python3-pandas", "python3-matplotlib", "python3-yaml", "python3-openpyxl", "python3-docx",
        "python3-pypdf", "python3-dateutil", "python3-tz", "python3-markdown", "jq", "ripgrep", "fd-find", "sqlite3", "ffmpeg",
        "imagemagick", "poppler-utils", "tesseract-ocr", "tesseract-ocr-eng", "tesseract-ocr-rus", "zip", "p7zip-full", "file",
        "bc", "less", "tree", "rsync", "fonts-dejavu-core"
    ]
    static let toolboxPip = ["yt-dlp", "markdownify"]

    public static func toolbox(extras: ToolboxExtras = ToolboxExtras()) -> HarnessPlugin {
        let apt = toolboxApt + extras.apt.filter { !toolboxApt.contains($0) }
        let pip = toolboxPip + extras.pip.filter { !toolboxPip.contains($0) }
        return HarnessPlugin(
            id: toolboxId,
            name: "Toolbox",
            summary: "Python, media and document tools, ready offline.",
            detail: "Preinstalls python (as python3) with requests, BeautifulSoup, lxml, Pillow, numpy, pandas, matplotlib and document libraries, plus ffmpeg, ImageMagick, poppler, Tesseract OCR, jq and ripgrep, into the VM's base snapshot. Installs on its own, survives resets, and adds the packages the agent asks for with install_packages.",
            capability: "toolbox",
            symbol: "wrench.and.screwdriver",
            downloadMB: 350,
            version: toolboxVersion,
            minimumMemoryMB: 0,
            installScript: """
            report "plugin toolbox: installing system packages"
            export DEBIAN_FRONTEND=noninteractive
            missing=""
            if ! apt-get install -y --no-install-recommends \(apt.joined(separator: " ")) >>"$LOG" 2>&1; then
              for package in \(apt.joined(separator: " ")); do
                apt-get install -y --no-install-recommends "$package" >>"$LOG" 2>&1 || missing="$missing $package"
              done
            fi
            printf '[global]\\nbreak-system-packages = true\\n' > /etc/pip.conf
            report "plugin toolbox: installing python packages"
            if ! python3 -m pip install --no-cache-dir --disable-pip-version-check \(pip.map(GuestScripts.shellQuote).joined(separator: " ")) >>"$LOG" 2>&1; then
              for package in \(pip.map(GuestScripts.shellQuote).joined(separator: " ")); do
                python3 -m pip install --no-cache-dir --disable-pip-version-check "$package" >>"$LOG" 2>&1 || missing="$missing $package"
              done
            fi
            [ -z "$missing" ] || report "plugin toolbox: could not install$missing"
            command -v python >/dev/null || ln -sf /usr/bin/python3 /usr/local/bin/python
            command -v fd >/dev/null || { command -v fdfind >/dev/null && ln -sf "$(command -v fdfind)" /usr/local/bin/fd; }
            report "plugin toolbox: $(python --version 2>&1), ffmpeg $(ffmpeg -version 2>/dev/null | head -n 1 | cut -d' ' -f3)"
            """
        )
    }

    static let whisperServer = #"""
import json
import os
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

import av
import numpy
from faster_whisper import WhisperModel

MODEL = WhisperModel(os.environ.get("WHISPER_MODEL", "base"), device="cpu", compute_type="int8",
                     download_root="/opt/harness-whisper/models", local_files_only=True)
LOCK = threading.Lock()
LIMIT = 25 * 1024 * 1024
try:
    from faster_whisper.tokenizer import _LANGUAGE_CODES as CODES
except Exception:
    CODES = None


def candidates(query):
    raw = parse_qs(query).get("languages", [""])[0]
    result = []
    for code in raw.split(","):
        code = code.strip().lower()
        if code and code.isalpha() and (CODES is None or code in CODES) and code not in result:
            result.append(code)
    return result


def run(audio, languages):
    forced = languages[0] if len(languages) == 1 else None
    segments, info = MODEL.transcribe(audio, beam_size=1, vad_filter=True, language=forced)
    if len(languages) > 1 and info.language not in languages:
        probabilities = dict(info.all_language_probs or [])
        best = max(languages, key=lambda code: probabilities.get(code, 0.0))
        segments, info = MODEL.transcribe(audio, beam_size=1, vad_filter=True, language=best)
    return " ".join(segment.text.strip() for segment in segments).strip(), info.language


def decode(path):
    chunks = []
    resampler = av.audio.resampler.AudioResampler(format="s16", layout="mono", rate=16000)
    with av.open(path) as container:
        for frame in container.decode(container.streams.audio[0]):
            for output in resampler.resample(frame):
                chunks.append(output.to_ndarray().reshape(-1))
    for output in resampler.resample(None):
        chunks.append(output.to_ndarray().reshape(-1))
    if not chunks:
        return numpy.zeros(0, dtype=numpy.float32)
    return numpy.concatenate(chunks).astype(numpy.float32) / 32768.0


class Handler(BaseHTTPRequestHandler):
    def reply(self, status, payload):
        body = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/health":
            self.reply(200, {"ok": True})
        else:
            self.reply(404, {"error": "not found"})

    def do_POST(self):
        url = urlparse(self.path)
        if url.path != "/transcribe":
            return self.reply(404, {"error": "not found"})
        length = int(self.headers.get("Content-Length") or 0)
        if length <= 0 or length > LIMIT:
            return self.reply(413, {"error": "audio must be between 1 byte and 25 MB"})
        data = self.rfile.read(length)
        with tempfile.NamedTemporaryFile(suffix=".audio") as handle:
            handle.write(data)
            handle.flush()
            try:
                audio = decode(handle.name)
                with LOCK:
                    text, language = run(audio, candidates(url.query))
            except Exception as error:
                return self.reply(422, {"error": "could not decode the audio: %s" % error})
        self.reply(200, {"text": text, "language": language})

    def log_message(self, *args):
        pass


ThreadingHTTPServer(("127.0.0.1", 8643), Handler).serve_forever()
"""#

    static let whisper = HarnessPlugin(
        id: "whisper",
        name: "Whisper",
        summary: "Understands voice messages.",
        detail: "Installs faster-whisper with the multilingual base model inside the VM. Voice messages you send to the assistant are transcribed on this Mac, offline, and the text goes to the agent.",
        capability: "voice",
        symbol: "waveform",
        downloadMB: 250,
        version: 3,
        minimumMemoryMB: 4096,
        installScript: """
        progress() { report "plugin whisper: \(PluginInstallProgress.marker) $*"; }
        watcher=""
        watch_size() {
          ( last=-1; while sleep 1; do size=$(du -sb "$2" 2>/dev/null | cut -f1); size=${size:-0}; if [ "$size" != "$last" ]; then progress "stage=$1 bytes=$size${3:+ total=$3}"; last=$size; fi; done ) &
          watcher=$!
        }
        stop_watch() { if [ -n "$watcher" ]; then kill "$watcher" 2>/dev/null; wait "$watcher" 2>/dev/null; watcher=""; fi; }
        report "plugin whisper: installing python packages"
        progress "stage=environment"
        apt-get install -y python3-venv >>"$LOG" 2>&1 || fail "python3-venv"
        rm -rf /opt/harness-whisper
        python3 -m venv /opt/harness-whisper >>"$LOG" 2>&1 || fail "venv"
        progress "stage=pip"
        watch_size pip /opt/harness-whisper
        /opt/harness-whisper/bin/pip install --no-cache-dir --disable-pip-version-check faster-whisper >>"$LOG" 2>&1 || { stop_watch; fail "pip install faster-whisper"; }
        stop_watch
        report "plugin whisper: downloading the speech model"
        progress "stage=model bytes=0 total=\(whisperModelBytes)"
        mkdir -p /opt/harness-whisper/models
        watch_size model /opt/harness-whisper/models \(whisperModelBytes)
        HF_HUB_DISABLE_TELEMETRY=1 /opt/harness-whisper/bin/python -c "from faster_whisper import WhisperModel; WhisperModel('base', device='cpu', compute_type='int8', download_root='/opt/harness-whisper/models')" >>"$LOG" 2>&1 || { stop_watch; fail "model download"; }
        stop_watch
        progress "stage=service"
        cat > /opt/harness-whisper/server.py <<'HARNESS_WHISPER_SERVER'
        \(whisperServer)
        HARNESS_WHISPER_SERVER
        cat > /etc/systemd/system/harness-whisper.service <<'HARNESS_UNIT'
        [Unit]
        Description=Agent harness Whisper transcription service
        [Service]
        User=nobody
        Environment=HF_HUB_OFFLINE=1
        MemoryMax=1200M
        ExecStart=/opt/harness-whisper/bin/python /opt/harness-whisper/server.py
        Restart=always
        RestartSec=2
        [Install]
        WantedBy=multi-user.target
        HARNESS_UNIT
        cat > /etc/systemd/system/harness-whisper-listener.service <<'HARNESS_UNIT'
        [Unit]
        Description=Expose Whisper to the host over vsock
        [Service]
        ExecStartPre=-/sbin/modprobe vmw_vsock_virtio_transport
        ExecStart=/usr/bin/socat VSOCK-LISTEN:\(whisperPort),reuseaddr,fork TCP:127.0.0.1:\(whisperPort)
        Restart=always
        RestartSec=1
        [Install]
        WantedBy=multi-user.target
        HARNESS_UNIT
        chmod -R a+rX /opt/harness-whisper
        systemctl daemon-reload
        systemctl enable harness-whisper.service harness-whisper-listener.service >>"$LOG" 2>&1 || fail "enable services"
        systemctl start harness-whisper.service
        ready=0
        for attempt in $(seq 1 90); do
          if curl -fsS --max-time 2 http://127.0.0.1:\(whisperPort)/health >/dev/null 2>&1; then ready=1; break; fi
          sleep 1
        done
        [ "$ready" = 1 ] || { journalctl -u harness-whisper.service -n 30 --no-pager >>"$LOG"; fail "whisper service did not start"; }
        report "plugin whisper: transcription service ready"
        """
    )

    public static let desktopId = "desktop"
    public static let desktopMarker = "/var/lib/harness/desktop"
    public static let computerUseMarker = "/var/lib/harness/computer-use"
    public static let desktopWidth = 1440
    public static let desktopHeight = 900

    static let desktopApt = [
        "linux-image-arm64", "xserver-xorg-core", "xserver-xorg-input-libinput", "x11-xserver-utils", "xinit", "lightdm", "lightdm-gtk-greeter",
        "xfce4", "xfce4-terminal", "xfce4-taskmanager", "thunar", "mousepad", "ristretto", "dbus-x11", "at-spi2-core", "adwaita-icon-theme",
        "fonts-dejavu", "fonts-noto-core", "fonts-noto-color-emoji", "chromium", "xdotool", "wmctrl", "scrot", "xclip"
    ]

    static let desktop = HarnessPlugin(
        id: desktopId,
        name: "Desktop",
        summary: "A light Linux desktop you can watch and take over.",
        detail: "Installs an XFCE desktop with Chromium, a file manager and a terminal. Open it on the Computer page to see what the agent is doing and use it yourself. The agent can work in real apps and websites on it.",
        capability: "desktop",
        symbol: "display",
        downloadMB: 700,
        version: 1,
        minimumMemoryMB: 4096,
        installScript: """
        report "plugin desktop: installing the desktop"
        export DEBIAN_FRONTEND=noninteractive
        apt-get install -y --no-install-recommends \(desktopApt.joined(separator: " ")) >>"$LOG" 2>&1 || fail "desktop packages"
        mkdir -p /etc/lightdm/lightdm.conf.d /var/lib/harness /etc/systemd/system/hermes-gateway.service.d /etc/xdg/autostart
        printf '[Seat:*]\\nautologin-user=hermes\\nautologin-user-timeout=0\\nautologin-session=xfce\\nuser-session=xfce\\n' > /etc/lightdm/lightdm.conf.d/50-harness.conf
        printf '[Service]\\nEnvironment=DISPLAY=:0\\nEnvironment=XAUTHORITY=/home/hermes/.Xauthority\\n' > /etc/systemd/system/hermes-gateway.service.d/50-harness-desktop.conf
        printf '[Desktop Entry]\\nType=Application\\nName=Keep the screen on\\nExec=sh -c "xset s off -dpms s noblank"\\n' > /etc/xdg/autostart/harness-screen-on.desktop
        rm -f /etc/xdg/autostart/xfce4-power-manager.desktop /etc/xdg/autostart/light-locker.desktop /etc/xdg/autostart/xscreensaver.desktop
        systemctl set-default graphical.target >>"$LOG" 2>&1 || fail "graphical target"
        systemctl enable lightdm.service >>"$LOG" 2>&1 || true
        report "plugin desktop: switching to a kernel with screen and input drivers"
        generic=$(ls /boot/vmlinuz-*-arm64 2>/dev/null | grep -v cloud | sed 's|/boot/vmlinuz-||' | sort -V | tail -n 1)
        [ -n "$generic" ] || fail "no desktop kernel"
        update-grub >>"$LOG" 2>&1 || fail "update-grub"
        menu=$(grep -o "gnulinux-advanced-[0-9a-fA-F-]*" /boot/grub/grub.cfg | head -n 1)
        entry=$(grep -o "gnulinux-$generic-advanced-[0-9a-fA-F-]*" /boot/grub/grub.cfg | head -n 1)
        [ -n "$menu" ] && [ -n "$entry" ] || fail "kernel menu entry for $generic"
        printf 'GRUB_DEFAULT="%s>%s"\\n' "$menu" "$entry" > /etc/default/grub.d/97-harness-desktop.cfg
        update-grub >>"$LOG" 2>&1 || fail "update-grub"
        report "plugin desktop: setting up computer use for the agent"
        rm -f \(computerUseMarker)
        if timeout 900 su - hermes -c '/home/hermes/.local/bin/hermes computer-use install' </dev/null >>"$LOG" 2>&1; then
          touch \(computerUseMarker)
          report "plugin desktop: computer use ready"
        else
          report "plugin desktop: built-in computer use isn't available on this VM; the agent drives the desktop with xdotool and screenshots instead"
        fi
        touch \(desktopMarker)
        report "plugin desktop: ready with kernel $generic"
        """
    )

    public static func bootScript(internet: Bool, whisper: Bool, desktop: Bool = false) -> String? {
        var script = (internet ? internetScript + EgressGuest.bootScript : "#!/bin/bash\n") + GuestGuardian.bootScript + diskScript + GuestMemory.zramScript + GuestHealth.bootScript + gatewayTimeoutScript + memoryTuningScript
        if desktop {
            script += desktopBootScript
        }
        if whisper {
            script += """
            if [ -d /opt/harness-whisper ]; then
            cat > /opt/harness-whisper/server.py.new <<'HARNESS_WHISPER_SERVER'
            \(whisperServer)
            HARNESS_WHISPER_SERVER
            if ! cmp -s /opt/harness-whisper/server.py.new /opt/harness-whisper/server.py; then
            mv /opt/harness-whisper/server.py.new /opt/harness-whisper/server.py
            chmod a+r /opt/harness-whisper/server.py
            systemctl restart harness-whisper.service
            echo "whisper: transcription service updated" | /usr/local/bin/harness-log
            else
            rm -f /opt/harness-whisper/server.py.new
            fi
            fi

            """
        }
        return script
    }

    public static let gatewayTimeoutScript = """
    mkdir -p /etc/systemd/system/hermes-gateway.service.d
    printf '[Service]\\nTimeoutStartSec=300\\n' > /etc/systemd/system/hermes-gateway.service.d/timeout.conf
    systemctl daemon-reload

    """

    public static let desktopBootScript = """
    if [ -f \(desktopMarker) ]; then
    if [ -e /dev/dri/card0 ]; then echo "desktop: screen ready on kernel $(uname -r)" | /usr/local/bin/harness-log; else echo "desktop: no screen device on kernel $(uname -r); the desktop can't show" | /usr/local/bin/harness-log; fi
    fi

    """

    public static let diskScript = """
    if [ ! -f /etc/default/grub.d/98-harness-fsck.cfg ]; then
    printf 'GRUB_CMDLINE_LINUX_DEFAULT="$GRUB_CMDLINE_LINUX_DEFAULT fsck.repair=yes"\\n' > /etc/default/grub.d/98-harness-fsck.cfg
    update-grub >/var/log/harness-grub.log 2>&1 && echo "disk: boot checks now repair the disk fully" | /usr/local/bin/harness-log
    fi
    dmesg | grep -E "EXT4-fs (error|warning)|I/O error|Out of memory|Killed process" | tail -n 5 | sed 's/^/kernel at boot: /' | /usr/local/bin/harness-log
    systemctl stop harness-disk-watch.service >/dev/null 2>&1 || true
    systemd-run --unit=harness-disk-watch --quiet /bin/bash -c 'dmesg -w -l err,crit,alert,emerg,warn | grep --line-buffered -E "EXT4-fs|I/O error|Buffer I/O|blk_update_request|Out of memory|oom-kill|Killed process|hung_task|blocked for more than" | while IFS= read -r line; do echo "disk: $line" | /usr/local/bin/harness-log; done' || true

    """

    public static let internetScript = """
    #!/bin/bash
    mkdir -p /etc/systemd/network
    printf '[Match]\\nName=en*\\n\\n[Network]\\nDHCP=yes\\n' > /etc/systemd/network/99-harness-internet.network
    systemctl restart systemd-networkd >/dev/null 2>&1 || true
    echo "internet: DHCP requested on the NAT device" | /usr/local/bin/harness-log

    """

    static func parallelJobs(_ plugins: [HarnessPlugin], stagger: Bool = false, reportsDone: Bool = false) -> String {
        return plugins.map { plugin in
            let job = """
            (
              LOG=/var/log/harness-plugin-\(plugin.id).log
              fail() { tail -n 30 "$LOG" | /usr/local/bin/harness-log; report "plugin \(plugin.id): failed: $1"; exit 1; }
            \(plugin.installScript)
            )
            """
            guard reportsDone else {
                return job + " &\npids+=($!)"
            }
            return """
            (
            \(job)
            status=$?
            if [ "$status" = 0 ]; then
              mkdir -p \(addonMarkers) && touch \(addonMarkers)/\(plugin.id)
              report "plugin \(plugin.id): installed"
            fi
            exit "$status"
            ) &
            pids+=($!)
            """
        }.joined(separator: stagger ? "\nsleep 1\n" : "\n")
    }

    static func setupOrder(_ plugins: [HarnessPlugin]) -> [HarnessPlugin] {
        return plugins.filter { $0.id != toolboxId } + plugins.filter { $0.id == toolboxId }
    }

    static func aptFirst(_ plugins: [HarnessPlugin]) -> String {
        guard plugins.count > 1 else { return "" }
        return plugins.compactMap { plugin in
            plugin.aptFirst.map { snippet in
                """
                ( LOG=/var/log/harness-plugin-\(plugin.id).log
                \(snippet)
                ) || true
                """
            }
        }.joined(separator: "\n")
    }

    static let fastDpkg = """
    { mkdir -p /etc/dpkg/dpkg.cfg.d && echo force-unsafe-io > /etc/dpkg/dpkg.cfg.d/harness-setup; } 2>/dev/null
    mandb_auto=0
    [ -e /var/lib/man-db/auto-update ] && mandb_auto=1 && rm -f /var/lib/man-db/auto-update
    """

    static let restoreDpkg = """
    rm -f /etc/dpkg/dpkg.cfg.d/harness-setup 2>/dev/null
    [ "$mandb_auto" = 1 ] && touch /var/lib/man-db/auto-update
    """

    public static func setupScript(together plugins: [HarnessPlugin]) -> String {
        let ordered = setupOrder(plugins)
        return """
        #!/bin/bash
        set -uo pipefail
        report() { echo "$*"; echo "$*" | /usr/local/bin/harness-log; }
        export DEBIAN_FRONTEND=noninteractive
        \(fastDpkg)
        \(aptFirst(ordered))
        apt-get() { flock /run/harness-apt.lock apt-get "$@"; }
        pids=()
        \(parallelJobs(ordered, stagger: true, reportsDone: true))
        for pid in "${pids[@]}"; do
          wait "$pid"
        done
        unset -f apt-get
        \(restoreDpkg)

        """
    }

    public static func maintenanceScript(together plugins: [HarnessPlugin]) -> String {
        let ordered = setupOrder(plugins)
        let ids = ordered.map(\.id).joined(separator: " ")
        let jobs = parallelJobs(ordered, stagger: true)
        return """
        #!/bin/bash
        set -uo pipefail
        LOG=/var/log/harness-plugins.log
        report() { echo "$*"; echo "$*" | /usr/local/bin/harness-log; }
        fail() { tail -n 30 "$LOG" | /usr/local/bin/harness-log; report "\(GuestScripts.provisionFailed) \(ids): $1"; sync; poweroff; exit 1; }
        report "plugins: waiting for the network"
        online=0
        for attempt in $(seq 1 3); do
          if getent hosts deb.debian.org >/dev/null 2>&1; then online=1; break; fi
          sleep 1
        done
        if [ "$online" != 1 ]; then
          mkdir -p /etc/systemd/network
          printf '[Match]\\nName=en*\\n\\n[Network]\\nDHCP=yes\\n' > /etc/systemd/network/99-harness-maintenance.network
          systemctl restart systemd-networkd >>"$LOG" 2>&1 || true
          for attempt in $(seq 1 120); do
            if getent hosts deb.debian.org >/dev/null 2>&1; then online=1; break; fi
            sleep 0.5
          done
          rm -f /etc/systemd/network/99-harness-maintenance.network
        fi
        [ "$online" = 1 ] || fail "no network"
        apt-get update >>"$LOG" 2>&1 || fail "apt-get update"
        \(fastDpkg)
        \(aptFirst(ordered))
        apt-get() { flock /run/harness-apt.lock apt-get "$@"; }
        pids=()
        \(jobs)
        ids=(\(ids))
        failed=""
        for index in "${!pids[@]}"; do
          wait "${pids[$index]}" || failed="$failed ${ids[$index]}"
        done
        unset -f apt-get
        \(restoreDpkg)
        if [ -n "$failed" ]; then
          report "\(GuestScripts.provisionFailed)$failed"
          sync
          poweroff
          exit 1
        fi
        mkdir -p \(addonMarkers)
        for id in "${ids[@]}"; do touch \(addonMarkers)/$id; done
        apt-get clean
        report "\(GuestScripts.provisionSucceeded) \(ids)"
        sync
        poweroff

        """
    }

    public static func maintenanceScript(for plugin: HarnessPlugin) -> String {
        return """
        #!/bin/bash
        set -uo pipefail
        LOG=/var/log/harness-plugin-\(plugin.id).log
        report() { echo "$*"; echo "$*" | /usr/local/bin/harness-log; }
        fail() { tail -n 30 "$LOG" | /usr/local/bin/harness-log; report "\(GuestScripts.provisionFailed) \(plugin.id): $1"; sync; poweroff; exit 1; }
        report "plugin \(plugin.id): waiting for the network"
        online=0
        for attempt in $(seq 1 3); do
          if getent hosts deb.debian.org >/dev/null 2>&1; then online=1; break; fi
          sleep 1
        done
        if [ "$online" != 1 ]; then
          mkdir -p /etc/systemd/network
          printf '[Match]\\nName=en*\\n\\n[Network]\\nDHCP=yes\\n' > /etc/systemd/network/99-harness-maintenance.network
          systemctl restart systemd-networkd >>"$LOG" 2>&1 || true
          for attempt in $(seq 1 120); do
            if getent hosts deb.debian.org >/dev/null 2>&1; then online=1; break; fi
            sleep 0.5
          done
          rm -f /etc/systemd/network/99-harness-maintenance.network
        fi
        [ "$online" = 1 ] || fail "no network"
        apt-get update >>"$LOG" 2>&1 || fail "apt-get update"
        \(fastDpkg)
        \(plugin.installScript)
        \(restoreDpkg)
        mkdir -p \(addonMarkers) && touch \(addonMarkers)/\(plugin.id)
        apt-get clean
        report "\(GuestScripts.provisionSucceeded) \(plugin.id)"
        sync
        poweroff

        """
    }
}

public struct PluginStore: Equatable {
    public struct Record: Codable, Equatable {
        public var version: Int
        public var installedAt: Date
        public var signature: String?
    }

    public var installed: [String: Record] = [:]

    public init() {
    }

    public static func load(from url: URL) -> PluginStore {
        var store = PluginStore()
        store.installed = StateFile.load([String: Record].self, from: url, dates: true) ?? [:]
        return store
    }

    public func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(installed).write(to: url, options: .atomic)
    }

    public func isInstalled(_ id: String) -> Bool {
        installed[id] != nil
    }

    public var capabilities: [String] {
        HarnessPlugins.all.filter { isInstalled($0.id) }.map(\.capability)
    }

    public var minimumMemoryMB: UInt64 {
        HarnessPlugins.all.filter { isInstalled($0.id) }.map(\.minimumMemoryMB).max() ?? 0
    }
}

public struct HarnessFailure: Error, Equatable, CustomStringConvertible, LocalizedError {
    public let message: String
    public var retryable = false
    private let translation: String?

    public var localizedMessage: String { translation ?? CoreL10n.diagnostic(message) }
    public var localizedText: CoreL10n.Message { CoreL10n.Message(english: message, localized: localizedMessage) }
    public var errorDescription: String? { localizedMessage }

    public init(_ message: String, retryable: Bool = false) {
        self.message = message
        self.retryable = retryable
        self.translation = nil
    }

    public init(_ message: CoreL10n.Message, retryable: Bool = false) {
        self.message = message.english
        self.translation = message.localized
        self.retryable = retryable
    }

    public init(_ error: Error, retryable: Bool = false) {
        if let failure = error as? HarnessFailure {
            self.init(failure.localizedText, retryable: retryable)
        } else {
            self.init(CoreL10n.Message(english: "\(error)", localized: HarnessMessage.text(error)), retryable: retryable)
        }
    }

    public static func == (lhs: HarnessFailure, rhs: HarnessFailure) -> Bool {
        lhs.message == rhs.message && lhs.retryable == rhs.retryable
    }

    public var description: String { message }
}

public struct HarnessTranscript: Equatable {
    public let text: String
    public let language: String?

    public init(text: String, language: String? = nil) {
        self.text = text
        self.language = language
    }
}

public enum PluginClient {
    public static func transcribe(audio: Data, languages: [String] = [], timeout seconds: TimeInterval = 180, connect: () throws -> Int32) -> Result<HarnessTranscript, HarnessFailure> {
        guard !audio.isEmpty, audio.count <= HarnessPlugins.maximumAudioBytes else {
            return .failure(HarnessFailure("The voice message is empty or too long."))
        }
        let fd: Int32
        do {
            fd = try connect()
        } catch {
            return .failure(HarnessFailure("Whisper isn't running in the VM yet."))
        }
        defer { close(fd) }
        var timeout = timeval(tv_sec: max(Int(seconds.rounded(.up)), 1), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let codes = languages.filter { !$0.isEmpty && $0.allSatisfy { $0.isLetter && $0.isASCII } }
        let path = codes.isEmpty ? "/transcribe" : "/transcribe?languages=" + codes.joined(separator: ",")
        let head = "POST \(path) HTTP/1.1\r\nHost: 127.0.0.1:\(HarnessPlugins.whisperPort)\r\nContent-Type: application/octet-stream\r\nContent-Length: \(audio.count)\r\nConnection: close\r\n\r\n"
        let writer = SocketWriter(fd: fd)
        writer.write(Data(head.utf8))
        writer.write(audio)
        guard !writer.failed else {
            return .failure(HarnessFailure("Couldn't send the audio to Whisper."))
        }
        guard let response = try? HTTPRequestReader(source: FileDescriptorSource(fd: fd)).readResponse() else {
            return .failure(HarnessFailure("Whisper didn't answer."))
        }
        let object = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any]
        guard response.status == 200, let text = object?["text"] as? String else {
            return .failure(HarnessFailure(object?["error"] as? String ?? "Whisper failed (\(response.status))."))
        }
        return .success(HarnessTranscript(text: text, language: object?["language"] as? String))
    }
}

public struct ToolboxExtras: Codable, Equatable {
    public var apt: [String] = []
    public var pip: [String] = []

    public init(apt: [String] = [], pip: [String] = []) {
        self.apt = apt
        self.pip = pip
    }

    public static func load(from url: URL) -> ToolboxExtras {
        return StateFile.load(ToolboxExtras.self, from: url) ?? ToolboxExtras()
    }

    public func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    static let aptName = try! NSRegularExpression(pattern: "^[a-z0-9][a-z0-9.+-]{0,62}$")
    static let pipName = try! NSRegularExpression(pattern: "^[A-Za-z0-9][A-Za-z0-9._-]{0,62}(\\[[A-Za-z0-9,._-]+\\])?([=<>!~]=?[A-Za-z0-9.*+-]{1,30})?$")

    public static func valid(_ name: String, pip: Bool) -> Bool {
        let regex = pip ? pipName : aptName
        return regex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
    }
}
