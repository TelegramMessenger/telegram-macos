import Foundation

extension HarnessPlugins {
    public static let addonMarkers = "/var/lib/harness/addons"
    public static let browserToolMarker = "/var/lib/harness/browser-tool"

    public static let speechId = "speech"
    public static let officeId = "office"
    public static let devkitId = "devkit"
    public static let browserId = "browser"
    public static let searchId = "search"

    public static func guide(for id: String) -> String? {
        guard let guide = plugin(id: id)?.guide, !guide.isEmpty else {
            return nil
        }
        return guide
    }

    static let speechVoices: [(String, String)] = [
        ("en", "en_US-lessac-medium"), ("ru", "ru_RU-irina-medium"), ("uk", "uk_UA-ukrainian_tts-medium"), ("de", "de_DE-thorsten-medium"),
        ("es", "es_ES-davefx-medium"), ("fr", "fr_FR-siwis-medium"), ("it", "it_IT-paola-medium"), ("pt", "pt_BR-faber-medium"),
        ("pl", "pl_PL-gosia-medium"), ("tr", "tr_TR-dfki-medium"), ("nl", "nl_NL-mls-medium"), ("zh", "zh_CN-huayan-medium")
    ]

    static let speakScript = #"""
#!/opt/harness-voice/bin/python
import argparse
import os
import subprocess
import sys
import tempfile
import time
import urllib.request
import wave

VOICES = {__VOICES__}
SYSTEM_DIR = "/opt/harness-voice/voices"
USER_DIR = os.path.expanduser("~/.local/share/harness-voices")
BASE = "https://huggingface.co/rhasspy/piper-voices/resolve/main/"


def guess_language(text):
    for char in text:
        code = ord(char)
        if 0x400 <= code <= 0x4FF:
            return "uk" if any(c in text for c in "іїєґІЇЄҐ") else "ru"
        if 0x4E00 <= code <= 0x9FFF:
            return "zh"
    return "en"


def find(name):
    for folder in (SYSTEM_DIR, USER_DIR):
        path = os.path.join(folder, name + ".onnx")
        if os.path.isfile(path) and os.path.isfile(path + ".json"):
            return path
    return None


def download(name):
    parts = name.split("-")
    if len(parts) != 3 or "_" not in parts[0]:
        raise SystemExit("speak: %s is not a Piper voice name like en_US-lessac-medium" % name)
    code, speaker, quality = parts
    url = "%s%s/%s/%s/%s/%s" % (BASE, code.split("_")[0], code, speaker, quality, name)
    folder = SYSTEM_DIR if os.access(SYSTEM_DIR, os.W_OK) else USER_DIR
    os.makedirs(folder, exist_ok=True)
    for suffix in (".onnx.json", ".onnx"):
        target = os.path.join(folder, name + suffix)
        try:
            urllib.request.urlretrieve(url + suffix, target + ".part")
        except Exception as error:
            raise SystemExit("speak: couldn't download the voice %s (%s)" % (name, error))
        os.replace(target + ".part", target)
    return os.path.join(folder, name + ".onnx")


def model(voice, language):
    name = voice or VOICES.get(language)
    if not name:
        raise SystemExit("speak: no default voice for %s; pass --voice with a Piper voice name (see https://rhasspy.github.io/piper-samples/)" % language)
    return find(name) or download(name)


def synthesize(path, text, speed, wav_path):
    from piper import PiperVoice
    voice = PiperVoice.load(path)
    with wave.open(wav_path, "wb") as wav:
        if hasattr(voice, "synthesize_wav"):
            config = None
            if speed != 1.0:
                try:
                    from piper import SynthesisConfig
                    config = SynthesisConfig(length_scale=1.0 / speed)
                except Exception:
                    config = None
            voice.synthesize_wav(text, wav, syn_config=config)
        else:
            voice.synthesize(text, wav, length_scale=1.0 / speed)


def main():
    parser = argparse.ArgumentParser(prog="speak", description="Turn text into a Telegram voice message (.ogg Opus) with Piper, offline.")
    parser.add_argument("text", nargs="*", help="text to say; read from stdin when left out")
    parser.add_argument("-l", "--language", help="language code: " + ", ".join(sorted(VOICES)) + " (guessed from the text when left out)")
    parser.add_argument("-v", "--voice", help="a Piper voice name, e.g. en_GB-alan-medium; downloaded on first use")
    parser.add_argument("-o", "--output", help="output .ogg path (default ~/work/voice/voice-<time>.ogg)")
    parser.add_argument("-s", "--speed", type=float, default=1.0, help="0.5 to 2.0")
    parser.add_argument("--prepare", nargs="*", metavar="LANGUAGE", help="download the default voices for these languages and exit")
    arguments = parser.parse_args()
    if arguments.prepare is not None:
        for language in arguments.prepare:
            print(model(None, language))
        return
    text = " ".join(arguments.text).strip() or sys.stdin.read().strip()
    if not text:
        raise SystemExit("speak: no text")
    language = (arguments.language or guess_language(text)).lower().split("_")[0].split("-")[0]
    path = model(arguments.voice, language)
    output = os.path.expanduser(arguments.output or "~/work/voice/voice-%d.ogg" % int(time.time()))
    if not output.endswith((".ogg", ".oga", ".opus")):
        output += ".ogg"
    os.makedirs(os.path.dirname(os.path.abspath(output)), exist_ok=True)
    speed = min(max(arguments.speed, 0.5), 2.0)
    with tempfile.TemporaryDirectory() as folder:
        wav_path = os.path.join(folder, "speech.wav")
        synthesize(path, text, speed, wav_path)
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", wav_path, "-c:a", "libopus", "-b:a", "32k", "-ar", "48000", "-ac", "1", "-application", "voip", output], check=True)
    print(output)


if __name__ == "__main__":
    main()
"""#

    static var speech: HarnessPlugin {
        let voices = "{" + speechVoices.map { "\"\($0.0)\": \"\($0.1)\"" }.joined(separator: ", ") + "}"
        return HarnessPlugin(
            id: speechId,
            name: "Voice Replies",
            summary: "The agent answers with real voice messages.",
            detail: "Installs Piper, a fast offline text-to-speech engine, with English and Russian voices; 10 more languages download on first use. Ask for a voice reply and it arrives in the chat as a voice message you can play. Nothing leaves this Mac.",
            capability: "speech",
            symbol: "waveform.and.mic",
            downloadMB: 200,
            version: 1,
            minimumMemoryMB: 0,
            installScript: """
            report "plugin speech: installing Piper"
            export DEBIAN_FRONTEND=noninteractive
            apt-get install -y --no-install-recommends python3-venv ffmpeg >>"$LOG" 2>&1 || fail "packages"
            python3 -m venv /opt/harness-voice >>"$LOG" 2>&1 || fail "venv"
            /opt/harness-voice/bin/pip install --no-cache-dir --disable-pip-version-check piper-tts >>"$LOG" 2>&1 || fail "pip install piper-tts"
            mkdir -p /opt/harness-voice/voices
            cat > /usr/local/bin/speak <<'HARNESS_SPEAK'
            \(speakScript.replacingOccurrences(of: "{__VOICES__}", with: voices))
            HARNESS_SPEAK
            chmod 755 /usr/local/bin/speak
            report "plugin speech: downloading English and Russian voices"
            /usr/local/bin/speak --prepare en ru >>"$LOG" 2>&1 || fail "voices"
            chmod -R a+rX /opt/harness-voice
            su - hermes -c 'speak -o /tmp/harness-speech-test.ogg "Voice replies are ready."' >>"$LOG" 2>&1 || fail "test voice"
            [ -s /tmp/harness-speech-test.ogg ] || fail "test voice is empty"
            rm -f /tmp/harness-speech-test.ogg
            report "plugin speech: ready"
            """,
            guide: """

            Voice replies:
            - You can answer with a real Telegram voice message. Do it when the user asks ("say it", "answer by voice", "read it to me", "send a voice note"), or when they told you they prefer voice. Otherwise answer in text.
            - Run `speak -l <language> "text"` in the terminal (or pipe text into it); it prints the path of an .ogg file. Then call mcp__widgets__send_file with that path and voice true. After it, reply with exactly NO_REPLY unless something needs a text answer.
            - Write the text for listening: short sentences, no Markdown, links, emoji, tables or code; spell out numbers and symbols the way they are said. Keep it under about a minute unless asked for more.
            - Languages: \(speechVoices.map(\.0).joined(separator: ", ")); -l picks the voice (Cyrillic and Chinese are guessed). Other Piper voices: -v <name>, e.g. en_GB-alan-medium. -s 1.2 speaks faster.

            """
        )
    }

    static let officeApt = [
        "libreoffice-writer-nogui", "libreoffice-calc-nogui", "libreoffice-impress-nogui", "libreoffice-draw-nogui",
        "fonts-liberation", "fonts-crosextra-carlito", "fonts-crosextra-caladea", "fonts-noto-core", "fonts-dejavu", "poppler-utils", "python3-pip"
    ]

    static var office: HarnessPlugin {
        HarnessPlugin(
            id: officeId,
            name: "Office",
            summary: "Word, Excel and PowerPoint files, finished as PDFs.",
            detail: "Installs LibreOffice without a screen, with fonts that match Microsoft Office. The agent can open, convert and print .docx, .xlsx and .pptx files, send you finished PDFs and look at each page to check its own work.",
            capability: "office",
            symbol: "doc.richtext",
            downloadMB: 450,
            version: 1,
            minimumMemoryMB: 0,
            installScript: """
            report "plugin office: installing LibreOffice"
            export DEBIAN_FRONTEND=noninteractive
            missing=""
            if ! apt-get install -y --no-install-recommends \(officeApt.joined(separator: " ")) >>"$LOG" 2>&1; then
              for package in \(officeApt.joined(separator: " ")); do
                apt-get install -y --no-install-recommends "$package" >>"$LOG" 2>&1 || missing="$missing $package"
              done
            fi
            command -v soffice >/dev/null || fail "LibreOffice did not install"
            python3 -m pip install --no-cache-dir --disable-pip-version-check --break-system-packages python-pptx python-docx openpyxl >>"$LOG" 2>&1 || missing="$missing python-pptx"
            [ -z "$missing" ] || report "plugin office: could not install$missing"
            report "plugin office: testing a conversion"
            rm -rf /tmp/harness-office-test && mkdir -p /tmp/harness-office-test && chmod 777 /tmp/harness-office-test
            printf 'Office is ready.\\n' > /tmp/harness-office-test/test.txt
            su - hermes -c 'cd /tmp/harness-office-test && timeout 300 soffice --headless --convert-to pdf --outdir /tmp/harness-office-test /tmp/harness-office-test/test.txt' >>"$LOG" 2>&1 || true
            [ -s /tmp/harness-office-test/test.pdf ] || fail "test conversion"
            rm -rf /tmp/harness-office-test
            report "plugin office: $(soffice --version 2>/dev/null | head -n 1)"
            """,
            guide: """

            Office files:
            - LibreOffice is installed without a screen. Convert with `soffice --headless --convert-to pdf --outdir <dir> <file>` (also docx, xlsx, pptx, odt, png); one conversion at a time, it can take 10 to 30 seconds.
            - Make documents with python-docx, openpyxl and python-pptx, or write HTML or Markdown and convert it. Before sending a document you made, convert it to PDF, render pages with `pdftoppm -png -r 70 -f 1 -l 3 file.pdf /tmp/page` and look at them with vision_analyze to catch layout problems.
            - Send the user a PDF unless they asked for the editable file; send both when they will edit it.

            """
        )
    }

    static let devkitApt = ["git", "gh", "nodejs", "npm", "build-essential", "pkg-config", "python3-dev", "python3-pip", "python3-venv", "cmake", "unzip", "curl"]

    static var devkit: HarnessPlugin {
        HarnessPlugin(
            id: devkitId,
            name: "Developer Kit",
            summary: "Node.js, git, GitHub CLI and build tools.",
            detail: "Installs Node.js with npm, git, the GitHub CLI, uv and the C and C++ build tools. The agent can clone and build projects, run JavaScript tools and npm or uvx MCP servers, and work with your GitHub repositories once you give it a token.",
            capability: "devkit",
            symbol: "chevron.left.forwardslash.chevron.right",
            downloadMB: 250,
            version: 1,
            minimumMemoryMB: 0,
            installScript: """
            report "plugin devkit: installing developer tools"
            export DEBIAN_FRONTEND=noninteractive
            missing=""
            if ! apt-get install -y --no-install-recommends \(devkitApt.joined(separator: " ")) >>"$LOG" 2>&1; then
              for package in \(devkitApt.joined(separator: " ")); do
                apt-get install -y --no-install-recommends "$package" >>"$LOG" 2>&1 || missing="$missing $package"
              done
            fi
            command -v node >/dev/null && command -v git >/dev/null || fail "node and git did not install"
            python3 -m pip install --no-cache-dir --disable-pip-version-check --break-system-packages uv >>"$LOG" 2>&1 || missing="$missing uv"
            su - hermes -c 'npm config set prefix "$HOME/.local" && mkdir -p "$HOME/.local/bin"' >>"$LOG" 2>&1 || missing="$missing npm-prefix"
            [ -z "$missing" ] || report "plugin devkit: could not install$missing"
            report "plugin devkit: node $(node --version 2>/dev/null), npm $(npm --version 2>/dev/null), $(git --version 2>/dev/null), gh $(gh --version 2>/dev/null | head -n 1 | cut -d' ' -f3)"
            """,
            guide: """

            Developer kit:
            - Node.js with npm and npx, git, the GitHub CLI (gh), uv and uvx, and C/C++ build tools are installed. `npm install -g` installs into ~/.local without sudo.
            - Work in ~/work/<project>. For GitHub, ask for GH_TOKEN with mcp__secrets__request_secret (a fine-grained token from https://github.com/settings/tokens), then `source ~/.harness/secrets.env` and use gh or git over https; never print the token.

            """
        )
    }

    static let browserApt = ["chromium", "fonts-liberation", "fonts-noto-core", "fonts-noto-color-emoji", "python3-pip"]

    static let webpageScript = #"""
#!/usr/bin/env python3
import argparse
import json
import os
import sys

from playwright.sync_api import sync_playwright


def main():
    parser = argparse.ArgumentParser(prog="webpage", description="Open a page in headless Chromium after its JavaScript runs.")
    parser.add_argument("url")
    parser.add_argument("--text", action="store_true", help="print the page's visible text (the default)")
    parser.add_argument("--links", action="store_true", help="print the page's links as JSON")
    parser.add_argument("--html", metavar="PATH", help="save the rendered HTML")
    parser.add_argument("--screenshot", metavar="PATH", help="save a PNG screenshot")
    parser.add_argument("--full", action="store_true", help="screenshot the whole page, not just the first screen")
    parser.add_argument("--pdf", metavar="PATH", help="save the page as a PDF")
    parser.add_argument("--wait", type=int, default=1500, help="extra milliseconds to wait after loading")
    parser.add_argument("--width", type=int, default=1280)
    parser.add_argument("--height", type=int, default=900)
    parser.add_argument("--mobile", action="store_true", help="open it as a phone")
    arguments = parser.parse_args()
    url = arguments.url if "://" in arguments.url else "https://" + arguments.url
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch(executable_path="/usr/bin/chromium", args=["--disable-dev-shm-usage"])
        options = {"viewport": {"width": 390, "height": 844}, "is_mobile": True, "has_touch": True, "device_scale_factor": 3} if arguments.mobile else {"viewport": {"width": arguments.width, "height": arguments.height}}
        page = browser.new_context(**options).new_page()
        try:
            page.goto(url, wait_until="networkidle", timeout=45000)
        except Exception:
            page.goto(url, wait_until="load", timeout=45000)
        page.wait_for_timeout(arguments.wait)
        if arguments.html:
            with open(os.path.expanduser(arguments.html), "w") as handle:
                handle.write(page.content())
            print(arguments.html)
        if arguments.screenshot:
            page.screenshot(path=os.path.expanduser(arguments.screenshot), full_page=arguments.full)
            print(arguments.screenshot)
        if arguments.pdf:
            page.pdf(path=os.path.expanduser(arguments.pdf), print_background=True)
            print(arguments.pdf)
        if arguments.links:
            links = page.eval_on_selector_all("a[href]", "items => items.map(a => ({text: a.innerText.trim().slice(0, 120), href: a.href}))")
            print(json.dumps(links, ensure_ascii=False, indent=1))
        if arguments.text or not (arguments.html or arguments.screenshot or arguments.pdf or arguments.links):
            print(page.title())
            print(page.inner_text("body"))
        browser.close()


if __name__ == "__main__":
    main()
"""#

    static var browser: HarnessPlugin {
        HarnessPlugin(
            id: browserId,
            name: "Web Browser",
            summary: "A headless browser for sites that need JavaScript.",
            detail: "Installs Chromium with Playwright and turns on the agent's built-in browser tools. The agent can read pages that load with JavaScript, click through sites, fill forms and save pages as screenshots or PDFs, without the Desktop and with much less memory.",
            capability: "browser",
            symbol: "safari",
            downloadMB: 300,
            version: 1,
            minimumMemoryMB: 0,
            installScript: """
            report "plugin browser: installing Chromium and Playwright"
            export DEBIAN_FRONTEND=noninteractive
            apt-get install -y --no-install-recommends \(browserApt.joined(separator: " ")) >>"$LOG" 2>&1 || fail "browser packages"
            python3 -m pip install --no-cache-dir --disable-pip-version-check --break-system-packages playwright >>"$LOG" 2>&1 || fail "pip install playwright"
            cat > /usr/local/bin/webpage <<'HARNESS_WEBPAGE'
            \(webpageScript)
            HARNESS_WEBPAGE
            chmod 755 /usr/local/bin/webpage
            report "plugin browser: testing"
            su - hermes -c 'timeout 120 webpage "data:text/html,<p>ready</p>"' >>"$LOG" 2>&1 || fail "test page"
            report "plugin browser: turning on the agent's browser tools"
            rm -f \(browserToolMarker)
            if timeout 900 su - hermes -c '/home/hermes/.local/bin/hermes pm install chromium' </dev/null >>"$LOG" 2>&1; then
              touch \(browserToolMarker)
              report "plugin browser: browser tools ready"
            else
              report "plugin browser: built-in browser tools aren't available on this VM; the agent uses the webpage command and Playwright instead"
            fi
            report "plugin browser: ready"
            """,
            guide: """

            Web browser:
            - Headless Chromium is installed. For a page that needs JavaScript, a login wall check or a visual look, run `webpage <url>` (visible text), `--links`, `--screenshot shot.png [--full]`, `--pdf page.pdf` or `--mobile`. Try web_extract first; use the browser when it comes back empty or broken.
            - For clicking through a site or filling forms, use your browser tools when you have them; otherwise write a short Playwright (python) script with `chromium.launch(executable_path="/usr/bin/chromium")`.
            - If a site asks for a password, a code, a captcha or a payment, stop and tell the user; never type their secrets into pages.

            """
        )
    }

    static let docsearchScript = #"""
#!/opt/harness-search/bin/python
import argparse
import json
import os
import re
import sqlite3
import subprocess
import sys
import time
import zipfile

os.environ.setdefault("HF_HUB_OFFLINE", "1")
os.environ.setdefault("HF_HUB_DISABLE_TELEMETRY", "1")

import numpy

MODEL_FILE = "/opt/harness-search/model"
CACHE = "/opt/harness-search/models"
DATABASE = os.path.expanduser("~/.harness/search/index.sqlite")
TEXT = {".txt", ".md", ".markdown", ".rst", ".csv", ".tsv", ".json", ".yaml", ".yml", ".toml", ".ini", ".log", ".html", ".htm", ".xml",
        ".py", ".js", ".ts", ".tsx", ".jsx", ".swift", ".go", ".rs", ".java", ".kt", ".c", ".h", ".cpp", ".m", ".sh", ".sql", ".tex", ".srt", ".vtt", ".eml"}
DOCUMENTS = {".pdf", ".docx", ".pptx", ".xlsx", ".odt", ".ods", ".odp", ".epub"}
SKIP = {"node_modules", "__pycache__", "venv", "site-packages", "dist", "build"}
LARGEST = 30 * 1024 * 1024
SIZE = 1200
OVERLAP = 150


def connect():
    os.makedirs(os.path.dirname(DATABASE), exist_ok=True)
    database = sqlite3.connect(DATABASE)
    database.execute("create table if not exists files (path text primary key, mtime real, size integer)")
    database.execute("create table if not exists chunks (id integer primary key, path text, page integer, start integer, body text, vector blob)")
    database.execute("create index if not exists chunks_path on chunks(path)")
    database.execute("create table if not exists roots (path text primary key)")
    return database


def embedder():
    from fastembed import TextEmbedding
    name = open(MODEL_FILE).read().strip()
    try:
        return TextEmbedding(model_name=name, cache_dir=CACHE, local_files_only=True)
    except TypeError:
        return TextEmbedding(model_name=name, cache_dir=CACHE)


def strip_tags(markup):
    markup = re.sub(r"(?is)<(script|style)[^>]*>.*?</\1>", " ", markup)
    markup = re.sub(r"(?i)</(w:p|a:p|p|div|li|tr|h[1-6]|text:p|br)\s*>", "\n", markup)
    markup = re.sub(r"<[^>]+>", " ", markup)
    for entity, char in (("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", '"'), ("&#39;", "'"), ("&nbsp;", " ")):
        markup = markup.replace(entity, char)
    return markup


def extract(path, extension):
    if extension in TEXT:
        with open(path, "rb") as handle:
            text = handle.read(LARGEST).decode("utf-8", "ignore")
        return strip_tags(text) if extension in (".html", ".htm", ".xml") else text
    if extension == ".pdf":
        return subprocess.run(["pdftotext", "-layout", path, "-"], capture_output=True, timeout=180).stdout.decode("utf-8", "ignore")
    with zipfile.ZipFile(path) as archive:
        names = archive.namelist()
        if extension == ".docx":
            members = [n for n in names if n == "word/document.xml"]
        elif extension == ".pptx":
            members = sorted((n for n in names if re.match(r"ppt/slides/slide\d+\.xml$", n)), key=lambda n: int(re.findall(r"\d+", n)[-1]))
        elif extension == ".xlsx":
            members = [n for n in names if n == "xl/sharedStrings.xml" or n.startswith("xl/worksheets/sheet")]
        elif extension == ".epub":
            members = [n for n in names if n.endswith((".xhtml", ".html", ".htm"))]
        else:
            members = [n for n in names if n == "content.xml"]
        return "\f".join(strip_tags(archive.read(n).decode("utf-8", "ignore")) for n in members)


def chunks(text):
    text = re.sub(r"[ \t]+", " ", text)
    result = []
    start = 0
    while start < len(text) and len(result) < 3000:
        end = min(len(text), start + SIZE)
        if end < len(text):
            space = text.rfind(" ", start + SIZE // 2, end)
            end = space if space > 0 else end
        body = text[start:end].strip()
        if len(body) > 20:
            result.append((text.count("\f", 0, start) + 1, start, body))
        if end >= len(text):
            break
        start = max(end - OVERLAP, start + 1)
    return result


def walk(root):
    for folder, folders, files in os.walk(root):
        folders[:] = [f for f in folders if not f.startswith(".") and f not in SKIP]
        for name in files:
            extension = os.path.splitext(name)[1].lower()
            if not name.startswith(".") and (extension in TEXT or extension in DOCUMENTS):
                yield os.path.join(folder, name), extension


def index(arguments):
    database = connect()
    roots = [os.path.realpath(os.path.expanduser(p)) for p in arguments.folders]
    for root in roots:
        if not os.path.isdir(root):
            raise SystemExit("docsearch: no folder at %s" % root)
        database.execute("insert or ignore into roots values (?)", (root,))
    roots = roots or [r for (r,) in database.execute("select path from roots")]
    if not roots:
        raise SystemExit("docsearch: give a folder to index, e.g. docsearch index ~/uploads ~/mac-files")
    model = None
    seen, added, failed = set(), 0, []
    began = time.time()
    for root in roots:
        for path, extension in walk(root):
            seen.add(path)
            try:
                status = os.stat(path)
            except OSError:
                continue
            if status.st_size > LARGEST:
                continue
            row = database.execute("select mtime, size from files where path = ?", (path,)).fetchone()
            if row and row[0] == status.st_mtime and row[1] == status.st_size:
                continue
            try:
                pieces = chunks(extract(path, extension))
            except Exception as error:
                failed.append("%s (%s)" % (path, error))
                continue
            database.execute("delete from chunks where path = ?", (path,))
            if pieces:
                model = model or embedder()
                vectors = list(model.embed([p[2] for p in pieces], batch_size=32))
                for (page, start, body), vector in zip(pieces, vectors):
                    vector = numpy.asarray(vector, dtype=numpy.float32)
                    vector /= (numpy.linalg.norm(vector) or 1.0)
                    database.execute("insert into chunks (path, page, start, body, vector) values (?, ?, ?, ?, ?)", (path, page, start, body, vector.tobytes()))
            database.execute("insert or replace into files values (?, ?, ?)", (path, status.st_mtime, status.st_size))
            database.commit()
            added += 1
    for (path,) in database.execute("select path from files").fetchall():
        if path not in seen and any(path.startswith(root + os.sep) for root in roots):
            database.execute("delete from files where path = ?", (path,))
            database.execute("delete from chunks where path = ?", (path,))
    database.commit()
    total = database.execute("select count(*) from files").fetchone()[0]
    print(json.dumps({"indexed": added, "files": total, "folders": roots, "seconds": round(time.time() - began), "failed": failed[:10]}, ensure_ascii=False))


def query(arguments):
    database = connect()
    rows = database.execute("select path, page, body, vector from chunks").fetchall()
    if not rows:
        raise SystemExit("docsearch: the index is empty; run docsearch index <folder> first")
    text = " ".join(arguments.words)
    model = embedder()
    embed = getattr(model, "query_embed", None) or model.embed
    needle = numpy.asarray(list(embed([text]))[0], dtype=numpy.float32)
    needle /= (numpy.linalg.norm(needle) or 1.0)
    matrix = numpy.frombuffer(b"".join(r[3] for r in rows), dtype=numpy.float32).reshape(len(rows), -1)
    scores = matrix @ needle
    words = [w for w in re.findall(r"\w+", text.lower()) if len(w) > 2]
    if words:
        scores = scores + numpy.array([0.08 * sum(w in r[2].lower() for w in words) / len(words) for r in rows], dtype=numpy.float32)
    results, files = [], {}
    for position in numpy.argsort(-scores):
        path, page, body, _ = rows[position]
        if files.get(path, 0) >= 2:
            continue
        files[path] = files.get(path, 0) + 1
        results.append({"path": path, "page": page if path.lower().endswith((".pdf", ".pptx")) else None, "score": round(float(scores[position]), 3), "text": body[:400]})
        if len(results) >= arguments.limit:
            break
    print(json.dumps(results, ensure_ascii=False, indent=1))


def status(arguments):
    database = connect()
    print(json.dumps({"folders": [r for (r,) in database.execute("select path from roots")], "files": database.execute("select count(*) from files").fetchone()[0], "chunks": database.execute("select count(*) from chunks").fetchone()[0], "model": open(MODEL_FILE).read().strip()}, ensure_ascii=False))


def forget(arguments):
    database = connect()
    for folder in arguments.folders:
        root = os.path.realpath(os.path.expanduser(folder))
        database.execute("delete from roots where path = ?", (root,))
        database.execute("delete from chunks where path like ?", (root + os.sep + "%",))
        database.execute("delete from files where path like ?", (root + os.sep + "%",))
    database.commit()
    status(arguments)


def main():
    parser = argparse.ArgumentParser(prog="docsearch", description="Search documents by meaning, offline.")
    commands = parser.add_subparsers(dest="command", required=True)
    command = commands.add_parser("index", help="add folders to the index or refresh it (only changed files are read)")
    command.add_argument("folders", nargs="*")
    command.set_defaults(run=index)
    command = commands.add_parser("query", help="find the passages that best match a question")
    command.add_argument("words", nargs="+")
    command.add_argument("-n", "--limit", type=int, default=8)
    command.set_defaults(run=query)
    command = commands.add_parser("status", help="indexed folders and counts")
    command.set_defaults(run=status)
    command = commands.add_parser("forget", help="remove folders from the index")
    command.add_argument("folders", nargs="+")
    command.set_defaults(run=forget)
    arguments = parser.parse_args()
    arguments.run(arguments)


if __name__ == "__main__":
    main()
"""#

    static let searchModels = ["sentence-transformers/paraphrase-multilingual-MiniLM-L12-v2", "BAAI/bge-small-en-v1.5"]

    static var search: HarnessPlugin {
        HarnessPlugin(
            id: searchId,
            name: "File Search",
            summary: "Finds things in your documents by meaning.",
            detail: "Installs a small multilingual embedding model and a local index. The agent can search PDFs, Word, Excel and PowerPoint files, notes and code you share with it by what they mean, not just exact words, and quote the right page. Runs offline.",
            capability: "search",
            symbol: "doc.text.magnifyingglass",
            downloadMB: 350,
            version: 1,
            minimumMemoryMB: 0,
            installScript: """
            report "plugin search: installing the search engine"
            export DEBIAN_FRONTEND=noninteractive
            apt-get install -y --no-install-recommends python3-venv poppler-utils >>"$LOG" 2>&1 || fail "packages"
            python3 -m venv /opt/harness-search >>"$LOG" 2>&1 || fail "venv"
            /opt/harness-search/bin/pip install --no-cache-dir --disable-pip-version-check fastembed numpy >>"$LOG" 2>&1 || fail "pip install fastembed"
            report "plugin search: downloading the embedding model"
            mkdir -p /opt/harness-search/models
            HF_HUB_DISABLE_TELEMETRY=1 /opt/harness-search/bin/python - >>"$LOG" 2>&1 <<'HARNESS_MODEL' || fail "embedding model"
            from fastembed import TextEmbedding
            for name in \(searchModels.map { "\"\($0)\"" }.joined(separator: ", ")):
                try:
                    model = TextEmbedding(model_name=name, cache_dir="/opt/harness-search/models")
                    list(model.embed(["ready"]))
                    open("/opt/harness-search/model", "w").write(name)
                    print("model", name)
                    break
                except Exception as error:
                    print("model", name, "failed:", error)
            else:
                raise SystemExit(1)
            HARNESS_MODEL
            cat > /usr/local/bin/docsearch <<'HARNESS_DOCSEARCH'
            \(docsearchScript)
            HARNESS_DOCSEARCH
            chmod 755 /usr/local/bin/docsearch
            chmod -R a+rX /opt/harness-search
            chown -R hermes /opt/harness-search/models
            report "plugin search: testing"
            su - hermes -c 'rm -rf /tmp/harness-search-test && mkdir -p /tmp/harness-search-test && echo "The invoice for the flat is due on Friday." > /tmp/harness-search-test/note.txt && HOME=/tmp/harness-search-test docsearch index /tmp/harness-search-test && HOME=/tmp/harness-search-test docsearch query when is the rent due' >>"$LOG" 2>&1 || fail "test search"
            rm -rf /tmp/harness-search-test
            report "plugin search: ready with $(cat /opt/harness-search/model)"
            """,
            guide: """

            File search:
            - `docsearch index <folder>...` adds folders to a local meaning-based index (PDF, Word, Excel, PowerPoint, text, Markdown, HTML, code); later runs only read changed files, and `docsearch index` alone refreshes every indexed folder. Big folders take minutes: run them in the background.
            - `docsearch query <question>` returns the best passages as JSON with path, page and text; read the file around a hit before answering, and say which file and page it came from. `docsearch status` lists what is indexed; `docsearch forget <folder>` removes one.
            - Index files the user shares with you (~/uploads, ~/mac-files, folders they name) when they ask you to search, remember or answer questions about their documents. For exact words or names, ripgrep (rg) is faster.

            """
        )
    }
}
