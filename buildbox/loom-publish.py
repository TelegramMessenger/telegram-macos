import argparse
import base64
import datetime
import hashlib
import io
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import time
import zipfile

INDEX_FORMAT = "telegram-loom-index-v1"
UPDATE_FORMAT = "telegram-loom-update-v1"
SOURCES_FORMAT = "telegram-loom-sources-v1"
ABI_FORMAT = "telegram-loom-abi-v1"
SIGNATURE_PREFIX = b"<!-- telegram-loom-signature:\n"
FLAVOURS = ("beta", "stable", "appstore", "alpha")
TAGS = {"beta": "beta", "stable": "stable", "appstore": "appstore", "alpha": "alpha", "release": "stable"}
MAX_ARCHIVE = 16 * 1024 * 1024
MAX_FILES = 1024
MAX_FILE = 2 * 1024 * 1024
MAX_INDEX = 1024 * 1024
MAX_SOURCE_FILES = 4096
MAX_SOURCE_PATH = 240
MAX_UNPACKED = 32 * 1024 * 1024
SOURCE_PATH = re.compile(r"^(?:[A-Za-z0-9_+-][A-Za-z0-9._+-]*/)*[A-Za-z0-9_+-][A-Za-z0-9._+-]*$")
LEGACY_INDEX = "loom-index.json"
KEEP_BUILDS = 6
PROTECTED_PREFIXES = ("auth.", "passcode.", "proxy.", "recovery.")
PROTECTED_IDS = ("settings.appupdate",)
SCREEN_ID = re.compile(r"^[A-Za-z0-9_-][A-Za-z0-9._-]{0,95}$")
ABI_ROOTS = (
    "packages/LoomNative/Sources",
    "packages/LoomNativeShimmer/Sources",
    "packages/LoomAppKit/Sources",
    "packages/LoomTelegram/Sources/LoomTelegram",
    "Telegram-Mac/packages-integration/hooks/LoomUIInstall.swift",
    "packages/InputDataUI/Sources/InputDataUI/TelegramLoomImages.swift",
)
ABI_IGNORED = re.compile(r"""(?:
      \.md$
    | ^packages/Loom/Sources/(?:LoomTools|LoomFuzz|LoomCommandLine|LoomLanguageServer|loomc|LoomBenchSupport|[a-z0-9]*bench)/
    | ^packages/LoomTelegram/Sources/LoomTelegram/(?:Strings\+[^/]*\.swift|CompletionHints[^/]*\.swift|Resources/prelude\.loom|Resources/families/[^/]+\.loom)$
)""", re.X)
PRELUDE = "packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom"
PRELUDE_FAMILIES = "packages/LoomTelegram/Sources/LoomTelegram/Resources/families"
STRINGS = "Telegram-Mac/en.lproj/Localizable.strings"
INFO_PLIST = "Telegram-Mac/Info.plist"
L10N_CALL = re.compile(r'\b(l10n|tr|l10nPlural)\(\s*"([^"\\]+)"')
META_KEY = re.compile(r'^\s*meta\s+(?:title|button|done)\s*=\s*"([\w-]+(?:\.[\w-]+)+)"', re.M)
SENSITIVE = re.compile(r"^\s*meta\s+sensitive\s*=\s*true\b", re.M)
NEEDS_APP_BUILD = 3
UPDATE_FEATURES = ("addedScreens", "strings", "skins")
MAX_SKIN = 2 * 1024 * 1024
MAX_SKINS = 32


class PublishError(Exception):
    pass


class InputError(PublishError):
    pass


class NeedsAppBuild(Exception):
    pass


def log(text):
    print("loom-publish: %s" % text, flush=True)


def now():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def read(path):
    with open(path, "rb") as handle:
        return handle.read()


def write(path, data):
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    temporary = "%s.%d.tmp" % (path, os.getpid())
    with open(temporary, "wb") as handle:
        handle.write(data)
        handle.flush()
        os.fsync(handle.fileno())
    os.replace(temporary, path)


def write_json(path, value):
    write(path, (json.dumps(value, indent=2, sort_keys=True) + "\n").encode())


def load_json(path, default=None):
    try:
        with open(path, encoding="utf-8") as handle:
            return json.load(handle)
    except FileNotFoundError:
        return default


def git(repository, *arguments):
    result = subprocess.run(["git", "-C", repository, "-c", "core.quotepath=off"] + list(arguments), capture_output=True)
    if result.returncode != 0:
        raise PublishError("git %s failed: %s" % (" ".join(arguments[:3]), result.stderr.decode(errors="replace").strip()))
    return result.stdout


def commit_of(repository, revision="HEAD"):
    return git(repository, "rev-parse", "--verify", revision + "^{commit}").decode().strip()


def flavour_of(value):
    flavour = TAGS.get((value or "").strip().lower())
    if not flavour:
        raise PublishError("unknown flavour %r; use %s" % (value, ", ".join(FLAVOURS)))
    return flavour


def is_protected(identifier):
    return identifier in PROTECTED_IDS or identifier.startswith(PROTECTED_PREFIXES)


def abi_inputs(repository, revision="HEAD"):
    engine = "packages/Loom"
    entry = git(repository, "ls-tree", revision, "--", engine)
    roots = ABI_ROOTS
    if entry.startswith(b"160000 "):
        checkout = os.path.join(repository, engine)
        if not os.path.exists(os.path.join(checkout, ".git")):
            raise PublishError("run git submodule update --init -- %s before reading the Loom ABI" % engine)
        pin = entry.split()[2].decode()
        engine_tree = git(checkout, "ls-tree", "-r", "-z", "--full-tree", pin, "--", "Sources")
        if not engine_tree:
            raise PublishError("no Loom sources at %s in %s" % (pin, engine))
    elif entry.startswith(b"040000 ") or not entry:
        roots += (engine + "/Sources",)
        engine_tree = b""
    else:
        raise PublishError("%s must be a tree or submodule at %s" % (engine, revision))
    app_tree = git(repository, "ls-tree", "-r", "-z", "--full-tree", revision, "--", *roots)
    entries = {}
    for tree, prefix in ((app_tree, ""), (engine_tree, engine + "/")):
        for item in tree.decode(errors="surrogateescape").split("\0"):
            if not item:
                continue
            meta, path = item.split("\t", 1)
            path = prefix + path
            if not ABI_IGNORED.search(path):
                entries[path] = meta.split()[2]
    if not entries:
        raise PublishError("no Loom host files at %s; is %s a telegrammacos checkout?" % (revision, repository))
    return entries


def abi_of(inputs):
    lines = [ABI_FORMAT] + ["%s %s" % (path, inputs[path]) for path in sorted(inputs)]
    return sha256(("\n".join(lines) + "\n").encode())


def abi_difference(old, new):
    changed = sorted(path for path in set(old) | set(new) if old.get(path) != new.get(path))
    return changed


def stamp(arguments):
    flavour = flavour_of(arguments.flavour)
    inputs = abi_inputs(arguments.repository, arguments.revision)
    abi = abi_of(inputs)
    with open(arguments.plist, "rb") as handle:
        info = plistlib.load(handle)
    info["TGLoomABI"] = abi
    info["TGLoomFlavour"] = flavour
    info["TGLoomUpdateFeatures"] = list(UPDATE_FEATURES)
    with open(arguments.plist, "wb") as handle:
        plistlib.dump(info, handle, sort_keys=False)
    log("stamped %s with flavour %s and ABI %s" % (arguments.plist, flavour, abi))
    return 0


def strings_text(data):
    if data[:2] in (b"\xff\xfe", b"\xfe\xff"):
        return data.decode("utf-16")
    return data.decode("utf-8", errors="replace")


def strip_strings_comments(text):
    out = []
    index = 0
    length = len(text)
    in_string = False
    while index < length:
        char = text[index]
        if in_string:
            out.append(char)
            if char == "\\" and index + 1 < length:
                out.append(text[index + 1])
                index += 2
                continue
            if char == '"':
                in_string = False
            index += 1
            continue
        if char == '"':
            in_string = True
            out.append(char)
            index += 1
        elif char == "/" and index + 1 < length and text[index + 1] == "*":
            end = text.find("*/", index + 2)
            if end < 0:
                break
            out.append("\n" * text.count("\n", index, end + 2))
            index = end + 2
        elif char == "/" and index + 1 < length and text[index + 1] == "/":
            end = text.find("\n", index + 2)
            if end < 0:
                break
            index = end
        else:
            out.append(char)
            index += 1
    return "".join(out)


def string_keys(data):
    if data.startswith(b"bplist"):
        return set(plistlib.loads(data).keys())
    return set(match.group(1) for match in re.finditer(r'^\s*"((?:[^"\\]|\\.)*)"\s*=', strip_strings_comments(strings_text(data)), re.M))


STRING_ENTRY = re.compile(r'^\s*"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;', re.M)
STRING_ESCAPES = {"n": "\n", "t": "\t", "r": "\r", '"': '"', "\\": "\\", "'": "'", "0": "\0"}


def unescape(text):
    return re.sub(r"\\(.)", lambda match: STRING_ESCAPES.get(match.group(1), match.group(1)), text)


def string_values(data):
    if data.startswith(b"bplist"):
        return {str(key): str(value) for key, value in plistlib.loads(data).items()}
    return {unescape(key): unescape(value) for key, value in STRING_ENTRY.findall(strip_strings_comments(strings_text(data)))}


def strings_for(used, values):
    table = {}
    for key in used:
        if key.endswith("_"):
            table.update({known: values[known] for known in values if known.startswith(key)})
        elif key in values:
            table[key] = values[key]
    return table


def keys_in_source(text):
    keys = set()
    for call, key in L10N_CALL.findall(text):
        keys.add(key + "_" if call == "l10nPlural" else key)
    return keys | set(META_KEY.findall(text))


def missing_string_patterns(used, strings):
    missing = []
    for key in sorted(used):
        if key.endswith("_") and key[:-1] not in strings:
            if not any(known.startswith(key) for known in strings):
                missing.append(key)
        elif not key.endswith("_") and key not in strings:
            missing.append(key)
    return missing


def missing_strings(used, strings):
    return [key[:-1] if key.endswith("_") else key for key in missing_string_patterns(used, strings)]


def resolve_missing_strings(patterns, values):
    absent = [key[:-1] if key.endswith("_") else key for key in patterns if not strings_for([key], values)]
    return absent, strings_for(patterns, values)


def loom_sources(repository):
    found = {}
    packages = os.path.join(repository, "packages")
    for package in sorted(os.listdir(packages)):
        sources = os.path.join(packages, package, "Sources")
        if not os.path.isdir(sources):
            continue
        candidates = [os.path.join(sources, "Loom")] + [os.path.join(sources, target, "Loom") for target in sorted(os.listdir(sources))]
        for folder in candidates:
            if not os.path.isdir(folder):
                continue
            for name in sorted(os.listdir(folder)):
                path = os.path.join(folder, name)
                if name.startswith(".") or name.endswith(".loomb") or not os.path.isfile(path):
                    continue
                found[os.path.relpath(path, repository)] = path
    prelude = os.path.join(repository, PRELUDE)
    if os.path.isfile(prelude):
        found[PRELUDE] = prelude
    families = os.path.join(repository, PRELUDE_FAMILIES)
    for name in sorted(os.listdir(families)) if os.path.isdir(families) else []:
        path = os.path.join(families, name)
        if name.endswith(".loom") and os.path.isfile(path):
            found[PRELUDE_FAMILIES + "/" + name] = path
    return found


def is_prelude(relative):
    return relative == PRELUDE or relative.startswith(PRELUDE_FAMILIES + "/")


def screen_ids_in_app(app):
    resources = os.path.join(app, "Contents", "Resources")
    found = {}
    for bundle in sorted(os.listdir(resources)) if os.path.isdir(resources) else []:
        folder = os.path.join(resources, bundle, "Contents", "Resources", "Loom")
        if not bundle.endswith(".bundle") or not os.path.isdir(folder):
            continue
        for name in sorted(os.listdir(folder)):
            if not name.endswith(".loomb"):
                continue
            identifier = name[:-len(".loomb")]
            if identifier in found:
                raise PublishError("screen %s is in both %s and %s" % (identifier, found[identifier]["bundle"], bundle))
            data = read(os.path.join(folder, name))
            found[identifier] = {"id": identifier, "sha256": sha256(data), "size": len(data), "bundle": bundle}
    return found


def compiled_screens(folder):
    found = {}
    for root, directories, names in os.walk(folder):
        directories[:] = sorted(name for name in directories if not name.startswith("."))
        for name in sorted(names):
            if not name.endswith(".loomb"):
                continue
            identifier = name[:-len(".loomb")]
            path = os.path.join(root, name)
            if identifier in found:
                raise PublishError("screen %s was compiled twice: %s and %s" % (identifier, found[identifier]["path"], path))
            data = read(path)
            found[identifier] = {"id": identifier, "sha256": sha256(data), "size": len(data), "path": path}
    return found


def deterministic_zip(entries, compress=True):
    buffer = io.BytesIO()
    method = zipfile.ZIP_DEFLATED if compress else zipfile.ZIP_STORED
    with zipfile.ZipFile(buffer, "w", compression=method, compresslevel=9 if compress else None) as archive:
        for name, data in entries:
            info = zipfile.ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
            info.compress_type = method
            info.external_attr = 0o100644 << 16
            info.create_system = 3
            archive.writestr(info, data)
    return buffer.getvalue()


def official_skins_in(folder):
    found = {}
    for name in sorted(os.listdir(folder)) if folder and os.path.isdir(folder) else []:
        if not name.endswith(".tgskin"):
            continue
        identifier = name[:-len(".tgskin")]
        data = read(os.path.join(folder, name))
        found[identifier] = {"id": identifier, "sha256": sha256(data), "size": len(data), "path": os.path.join(folder, name)}
    return found


def pack_update(manifest, files, skins=None):
    names = [entry["id"] for entry in manifest["files"]]
    if len(names) != len(set(names)) or len(names) > MAX_FILES:
        raise PublishError("an update holds at most %d distinct screens" % MAX_FILES)
    entries = [("manifest.json", (json.dumps(manifest, indent=2, sort_keys=True) + "\n").encode())]
    for entry in manifest["files"]:
        identifier = entry["id"]
        if not SCREEN_ID.match(identifier) or ".." in identifier or identifier.endswith(".default") or identifier == "components":
            raise PublishError("%r is not a screen id" % identifier)
        data = files[identifier]
        if len(data) > MAX_FILE or sha256(data) != entry["sha256"] or len(data) != entry["size"]:
            raise PublishError("%s does not match its manifest entry or is over %d bytes" % (identifier, MAX_FILE))
        entries.append((identifier + ".loomb", data))
    listed = manifest.get("skins", [])
    if len(listed) > MAX_SKINS:
        raise PublishError("an update holds at most %d skins" % MAX_SKINS)
    for entry in listed:
        identifier = entry["id"]
        data, signature = (skins or {})[identifier]
        if not SCREEN_ID.match(identifier) or ".." in identifier or len(data) > MAX_SKIN or sha256(data) != entry["sha256"] or len(data) != entry["size"] or len(signature) != 64:
            raise PublishError("the %s skin does not match its manifest entry, is over %d bytes or has no signature" % (identifier, MAX_SKIN))
        entries.append(("skins/%s.tgskin" % identifier, data))
        entries.append(("skins/%s.tgskin.sig" % identifier, signature))
    archive = deterministic_zip(entries)
    if len(archive) > MAX_ARCHIVE:
        raise PublishError("the update is %d bytes, over the %d byte limit" % (len(archive), MAX_ARCHIVE))
    return archive


def signed_document(content, signature):
    if not content.endswith(b"\n"):
        content += b"\n"
    return content + SIGNATURE_PREFIX + ("edSignature: %s\nlength: %d\n-->\n" % (signature, len(content))).encode()


def document_content(data):
    marker = data.rfind(SIGNATURE_PREFIX)
    if marker < 0:
        raise PublishError("the document has no signature")
    lines = data[marker + len(SIGNATURE_PREFIX):].decode().split("\n")
    if len(lines) != 4 or not lines[0].startswith("edSignature: ") or not lines[1].startswith("length: ") or lines[2] != "-->" or lines[3]:
        raise PublishError("the document signature is malformed")
    if int(lines[1][len("length: "):]) != marker:
        raise PublishError("the document signature covers a different length")
    return data[:marker], lines[0][len("edSignature: "):]


class Signer:
    def __init__(self, repository, key, public_key, cache):
        self.script = os.path.join(repository, "buildbox", "ed25519-sign.swift")
        self.key = key
        self.public_key = public_key
        self.cache = cache
        self.binary = None

    def tool(self):
        if self.binary:
            return self.binary
        digest = sha256(read(self.script))[:16]
        os.makedirs(self.cache, exist_ok=True)
        binary = os.path.join(self.cache, "ed25519-sign-" + digest)
        if not os.path.exists(binary):
            modules = tempfile.mkdtemp(prefix="loom-sign-modules-")
            try:
                result = subprocess.run(["xcrun", "swiftc", "-O", "-module-cache-path", modules, self.script, "-o", binary + ".tmp"], capture_output=True)
            finally:
                shutil.rmtree(modules, ignore_errors=True)
            if result.returncode != 0:
                raise PublishError("can't build ed25519-sign.swift: %s" % result.stderr.decode(errors="replace").strip()[-400:])
            os.replace(binary + ".tmp", binary)
        self.binary = binary
        return binary

    def run(self, *arguments):
        result = subprocess.run([self.tool()] + list(arguments), capture_output=True)
        if result.returncode != 0:
            raise PublishError("ed25519-sign %s failed: %s" % (arguments[0], result.stderr.decode(errors="replace").strip()))
        return result.stdout.decode().strip()

    def check_key(self):
        if not os.path.isfile(self.key):
            raise PublishError("no Ed25519 update key at %s (set SPARKLE_ED_KEY_FILE)" % self.key)
        public = self.run("public", self.key)
        if public != self.public_key:
            raise PublishError("the key at %s is not the app's update key: its public key %s is not %s" % (self.key, public, self.public_key))

    def sign(self, data):
        with tempfile.NamedTemporaryFile(prefix="loom-sign-", delete=False) as handle:
            handle.write(data)
            path = handle.name
        try:
            signature = self.run("sign", path, self.key)
            self.verify_file(path, signature)
        finally:
            os.unlink(path)
        return signature

    def verify_file(self, path, signature):
        if self.run("verify", path, signature, self.public_key) != "Verified OK":
            raise PublishError("the signature of %s does not verify with %s" % (path, self.public_key))

    def verify(self, data, signature):
        with tempfile.NamedTemporaryFile(prefix="loom-verify-", delete=False) as handle:
            handle.write(data)
            path = handle.name
        try:
            self.verify_file(path, signature)
        finally:
            os.unlink(path)


class Channel:
    def __init__(self, dry_run, out):
        self.dry_run = dry_run
        self.out = out
        self.sent = []
        self.chat = None
        self.api = None

    def configure(self):
        if self.dry_run:
            return
        self.bot_id = os.environ.get("bot_id", "")
        self.bot_token = os.environ.get("bot_token", "")
        self.chat_id = os.environ.get("loom_files_updates_id", "")
        self.chat_name = os.environ.get("loom_files_updates_nam", "") or os.environ.get("loom_files_updates_name", "")
        if not self.bot_id or not self.bot_token or not (self.chat_id or self.chat_name):
            raise PublishError("set bot_id, bot_token, loom_files_updates_id and loom_files_updates_nam to publish (or LOOM_PUBLISH_DRY_RUN=1)")
        self.api = os.environ.get("LOOM_BOT_API") or os.environ.get("TELEHARNESS_BOT_API") or "http://localhost:8081"
        if not os.environ.get("LOOM_BOT_API") and subprocess.run(["curl", "-s", "-o", "/dev/null", "--max-time", "5", self.api]).returncode != 0:
            self.api = "https://api.telegram.org"
        path = "%s:%s" % (self.bot_id, self.bot_token)
        self.path = path if path.startswith("bot") else "bot" + path
        self.chat = self.resolve()

    def call(self, method, *arguments):
        result = subprocess.run(["curl", "-sS", "--connect-timeout", "20", "--max-time", "600"] + list(arguments) + ["%s/%s/%s" % (self.api, self.path, method)], capture_output=True)
        if result.returncode != 0:
            raise PublishError("%s could not reach the Bot API: %s" % (method, result.stderr.decode(errors="replace").strip()))
        try:
            reply = json.loads(result.stdout)
        except ValueError:
            raise PublishError("%s: not a Bot API reply" % method)
        if not reply.get("ok"):
            raise PublishError("%s was refused: %s %s" % (method, reply.get("error_code"), reply.get("description")))
        return reply.get("result")

    def resolve(self):
        name = self.chat_name.lstrip("@")
        if name:
            try:
                return str(self.call("getChat", "--data-urlencode", "chat_id=@" + name)["id"])
            except PublishError as error:
                if not self.chat_id:
                    raise
                log("getChat @%s failed (%s), using %s" % (name, error, self.chat_id))
        return self.chat_id

    def send(self, path, caption):
        self.sent.append({"file": os.path.basename(path), "caption": caption, "size": os.path.getsize(path)})
        if self.dry_run:
            log("dry run: would send %s (%d bytes) with caption %r" % (os.path.basename(path), os.path.getsize(path), caption))
            return -len(self.sent)
        message = self.call("sendDocument", "--form-string", "chat_id=" + self.chat, "--form-string", "caption=" + caption, "--form-string", "disable_notification=true", "-F", "document=@" + path)
        return int(message["message_id"])


def state_root(arguments):
    root = arguments.state_dir or os.environ.get("TELEGRAM_SHIP_STATE_DIR") or os.path.join(os.path.expanduser("~"), "telegram-ship-state")
    return os.path.join(root, os.environ.get("CI_PROJECT_ID") or "local", "loom")


def public_key_of(repository):
    override = os.environ.get("LOOM_PUBLIC_KEY")
    if override:
        return override.strip()
    with open(os.path.join(repository, INFO_PLIST), "rb") as handle:
        key = plistlib.load(handle).get("SUPublicEDKey")
    if not isinstance(key, str) or not key:
        raise PublishError("%s has no SUPublicEDKey" % INFO_PLIST)
    return key


def signer_for(arguments):
    key = arguments.key or os.environ.get("SPARKLE_ED_KEY_FILE") or os.path.join(os.path.expanduser("~"), ".credentials", "sparkle-ed25519", "ed25519_private_seed.txt")
    cache = os.environ.get("LOOM_SIGN_CACHE") or os.path.join(state_root(arguments), "tools")
    signer = Signer(arguments.repository, key, public_key_of(arguments.repository), cache)
    signer.check_key()
    return signer


def refuse_ungated_skins(repository, directory, packages):
    for name in packages:
        skin = name[:-len(".tgskin")]
        folder = os.path.join(repository, "skins", skin)
        if not any(os.path.isfile(os.path.join(folder, name)) for name in ("manifest.json", "skin.json")):
            continue
        if not os.path.isfile(os.path.join(repository, "skins", "goldens", skin + ".json")):
            raise PublishError("skin %s has no goldens: run tools/skins/verify %s --update and read the shots" % (skin, skin))
        result = subprocess.run([sys.executable, "-B", os.path.join(repository, "skins", "pack.py"), folder, "--check",
                                 "--output", os.path.join(directory, name)], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        if result.returncode != 0:
            raise PublishError("skin %s is not packed from skins/%s: run python3 -B skins/pack.py --official and tools/skins/verify %s" % (skin, skin, skin))


def sign_skins(arguments):
    directory = os.path.abspath(arguments.directory)
    try:
        packages = sorted(name for name in os.listdir(directory) if name.endswith(".tgskin"))
    except OSError as error:
        raise InputError("cannot read the skins folder %s: %s" % (directory, error.strerror or error))
    if not packages:
        raise PublishError("missing official skins")
    refuse_ungated_skins(arguments.repository, directory, packages)
    signer = signer_for(arguments)
    for name in packages:
        path = os.path.join(directory, name)
        with open(path, "rb") as handle:
            data = handle.read(2 * 1024 * 1024 + 1)
        if len(data) > 2 * 1024 * 1024:
            raise PublishError("skin too large: " + name)
        signature = base64.b64decode(signer.sign(b"Telegram macOS Official Skin v1\0" + data), validate=True)
        if len(signature) != 64:
            raise PublishError("invalid signature for " + name)
        write(path + ".sig", signature)
    return 0


def build_number(value):
    try:
        return tuple(int(part) for part in str(value).split("."))
    except ValueError:
        return (0,)


def index_name(flavour):
    return "loom-index-%s.json" % flavour


def index_tag(flavour):
    return "#loomindex_%s" % flavour


def flavour_tag(flavour):
    return "#loom_%s" % flavour


def legacy_index_enabled():
    return os.environ.get("LOOM_PUBLISH_LEGACY_INDEX", "1") != "0"


def flavour_index(state, flavour):
    index = load_json(os.path.join(state, flavour, "index.json"))
    if index is None:
        legacy = load_json(os.path.join(state, "index.json"), {}) or {}
        index = {"format": INDEX_FORMAT, "flavour": flavour, "sequence": 0, "builds": [build for build in legacy.get("builds", []) if build.get("flavour") == flavour]}
    return index


def updated_index(state, entry_key, change):
    flavour, app_build = entry_key
    previous = flavour_index(state, flavour)
    builds = [build for build in previous.get("builds", []) if build.get("flavour") == flavour and build["appBuild"] != app_build]
    current = next((build for build in previous.get("builds", []) if build.get("flavour") == flavour and build["appBuild"] == app_build), None)
    builds.append(change(dict(current) if current else {"flavour": flavour, "appBuild": app_build}))
    builds.sort(key=lambda build: build_number(build["appBuild"]), reverse=True)
    kept = sorted(builds[:KEEP_BUILDS], key=lambda build: build_number(build["appBuild"]))
    sequence = max(int(time.time()), int(previous.get("sequence", 0) or 0) + 1)
    return {"format": INDEX_FORMAT, "flavour": flavour, "sequence": sequence, "updatedAt": now(), "builds": kept}


def combined_index(state, index):
    builds = []
    for flavour in FLAVOURS:
        own = index if flavour == index["flavour"] else flavour_index(state, flavour)
        builds += [build for build in own.get("builds", []) if build.get("flavour") == flavour]
    return {"format": INDEX_FORMAT, "updatedAt": now(), "builds": builds}


def signed_index(index, signer, out, name):
    content = (json.dumps(index, indent=2, sort_keys=True) + "\n").encode()
    signature = signer.sign(content)
    document = signed_document(content, signature)
    if len(document) > MAX_INDEX:
        raise PublishError("the index is %d bytes, over %d" % (len(document), MAX_INDEX))
    checked, checked_signature = document_content(document)
    signer.verify(checked, checked_signature)
    path = os.path.join(out, name)
    write(path, document)
    return path


def publish_index(state, index, signer, channel, out, what):
    flavour = index["flavour"]
    path = signed_index(index, signer, out, index_name(flavour))
    message = channel.send(path, "%s Loom index: %s %s, sequence %d" % (index_tag(flavour), flavour, what, index["sequence"]))
    combined = combined_index(state, index)
    legacy = None
    if legacy_index_enabled():
        legacy_path = signed_index(combined, signer, out, LEGACY_INDEX)
        legacy = channel.send(legacy_path, "Loom index for builds before per-flavour indexes: %s %s" % (flavour, what))
    return message, legacy, combined


def record_index(state, index, combined):
    write_json(os.path.join(state, index["flavour"], "index.json"), index)
    write_json(os.path.join(state, "index.json"), combined)


def check_sources(sources):
    if len(sources) > MAX_SOURCE_FILES:
        raise PublishError("%d source files, over %d" % (len(sources), MAX_SOURCE_FILES))
    total = 0
    for path in sorted(sources):
        if len(path.encode()) > MAX_SOURCE_PATH or not SOURCE_PATH.match(path) or ".." in path.split("/"):
            raise PublishError("%s can't go into a sources archive: the app accepts only short ASCII paths" % path)
        size = os.path.getsize(sources[path])
        if size > MAX_FILE:
            raise PublishError("%s is %d bytes, over %d" % (path, size, MAX_FILE))
        total += size
    if total > MAX_UNPACKED:
        raise PublishError("the sources are %d bytes, over %d" % (total, MAX_UNPACKED))


def pack_sources(manifest, sources):
    check_sources(sources)
    entries = [("manifest.json", (json.dumps(manifest, indent=2, sort_keys=True) + "\n").encode())]
    entries += [("sources/" + path, read(sources[path])) for path in sorted(sources)]
    archive = deterministic_zip(entries)
    if len(archive) > MAX_ARCHIVE:
        raise PublishError("the sources archive is %d bytes, over the %d byte limit" % (len(archive), MAX_ARCHIVE))
    return archive


def snapshot_of(tag, app):
    flavour = flavour_of(tag)
    with open(os.path.join(app, "Contents", "Info.plist"), "rb") as handle:
        info = plistlib.load(handle)
    return {
        "flavour": flavour,
        "appBuild": str(info.get("CFBundleVersion")),
        "abi": info.get("TGLoomABI"),
        "stampedFlavour": info.get("TGLoomFlavour"),
        "features": [feature for feature in info.get("TGLoomUpdateFeatures", []) if isinstance(feature, str)],
        "skins": {identifier: entry["sha256"] for identifier, entry in official_skins_in(os.path.join(app, "Contents", "Resources", "OfficialSkins")).items()},
        "screens": screen_ids_in_app(app),
        "app": os.path.abspath(app),
    }


def collect(arguments):
    snapshot = snapshot_of(arguments.tag, arguments.app)
    path = os.path.join(arguments.out or ".", "app-snapshot.json")
    write_json(path, snapshot)
    log("%s %s: %d compiled screens noted in %s" % (snapshot["flavour"], snapshot["appBuild"], len(snapshot["screens"]), path))
    return 0


def baseline(arguments):
    if arguments.snapshot:
        try:
            snapshot = load_json(arguments.snapshot)
        except (OSError, ValueError) as error:
            raise InputError("cannot read the app snapshot %s: %s" % (arguments.snapshot, error))
        if not snapshot:
            raise PublishError("no app snapshot at %s" % arguments.snapshot)
        missing = [key for key in ("flavour", "appBuild", "abi", "screens") if not isinstance(snapshot, dict) or key not in snapshot]
        if missing:
            raise InputError("the app snapshot %s is not a snapshot: it has no %s" % (arguments.snapshot, ", ".join(missing) if isinstance(snapshot, dict) else "object at its top"))
    elif arguments.app and arguments.tag:
        snapshot = snapshot_of(arguments.tag, arguments.app)
    else:
        raise PublishError("baseline needs --snapshot, or --tag and --app")
    flavour = snapshot["flavour"]
    app_build = snapshot["appBuild"]
    app_abi = snapshot["abi"]
    if not app_abi:
        log("%s %s has no TGLoomABI stamp, so it takes no Loom updates; not publishing a baseline" % (flavour, app_build))
        return 0
    if snapshot.get("stampedFlavour") != flavour:
        raise PublishError("%s %s is stamped for %s, not %s" % (flavour, app_build, snapshot.get("stampedFlavour"), flavour))
    inputs = abi_inputs(arguments.repository)
    if abi_of(inputs) != app_abi:
        raise PublishError("the app's ABI %s is not the checkout's %s; was it built from this commit?" % (app_abi, abi_of(inputs)))
    commit = commit_of(arguments.repository)
    screens = snapshot["screens"]
    if not screens:
        raise PublishError("%s %s has no compiled Loom screens" % (flavour, app_build))
    sources = loom_sources(arguments.repository)
    strings_data = read(os.path.join(arguments.repository, STRINGS))
    strings = sorted(string_keys(strings_data))
    manifest = {
        "format": SOURCES_FORMAT,
        "kind": "baseline",
        "flavour": flavour,
        "appBuild": app_build,
        "revision": 0,
        "abi": app_abi,
        "commit": commit,
        "createdAt": now(),
        "files": [{"id": screen["id"], "sha256": screen["sha256"], "size": screen["size"]} for screen in sorted(screens.values(), key=lambda screen: screen["id"])],
        "sources": sorted(sources),
    }
    archive = pack_sources(manifest, sources)
    out = arguments.out or tempfile.mkdtemp(prefix="loom-baseline-")
    os.makedirs(out, exist_ok=True)
    name = "loom-%s-%s-sources.zip" % (flavour, app_build)
    archive_path = os.path.join(out, name)
    write(archive_path, archive)
    signer = signer_for(arguments)
    signature = signer.sign(archive)
    state = state_root(arguments)
    channel = Channel(arguments.dry_run, out)
    channel.configure()
    message = channel.send(archive_path, "%s Loom %s %s: baseline, %d screens, sources of %s" % (flavour_tag(flavour), flavour, app_build, len(screens), commit[:10]))
    record = {"message": message, "sha256": sha256(archive), "size": len(archive), "signature": signature, "commit": commit, "createdAt": manifest["createdAt"], "screens": len(screens)}

    def change(build):
        build["abi"] = app_abi
        build["baseline"] = record
        if build.get("update", {}).get("abi") not in (None, app_abi):
            build.pop("update", None)
        return build

    index = updated_index(state, (flavour, app_build), change)
    index_message, legacy_message, combined = publish_index(state, index, signer, channel, out, "%s baseline" % app_build)
    report = {"flavour": flavour, "appBuild": app_build, "abi": app_abi, "commit": commit, "archive": archive_path, "message": message, "indexMessage": index_message, "legacyIndexMessage": legacy_message, "sequence": index["sequence"], "screens": len(screens), "sent": channel.sent, "dryRun": arguments.dry_run}
    write_json(os.path.join(out, "report.json"), report)
    if arguments.dry_run:
        log("dry run: %s %s baseline (%d screens, ABI %s) prepared in %s; nothing recorded" % (flavour, app_build, len(screens), app_abi[:12], out))
        return 0
    folder = os.path.join(state, flavour, app_build)
    write_json(os.path.join(folder, "baseline.json"), dict(manifest, abiInputs=inputs, bundles={screen["id"]: screen["bundle"] for screen in screens.values()}, message=message, features=snapshot.get("features", []), skins=snapshot.get("skins", {})))
    write_json(os.path.join(folder, "strings.json"), strings)
    write_json(os.path.join(folder, "string-values.json"), string_values(strings_data))
    record_index(state, index, combined)
    latest = load_json(os.path.join(state, flavour, "latest.json"), {})
    if build_number(app_build) >= build_number(latest.get("appBuild", "0")):
        write_json(os.path.join(state, flavour, "latest.json"), {"appBuild": app_build, "commit": commit, "recordedAt": now()})
    log("%s %s baseline published: %d screens, sources message %s, index message %s" % (flavour, app_build, len(screens), message, index_message))
    return 0


def modules_and_screens(sources, compiled):
    screens = {}
    modules = []
    for relative, path in sources.items():
        name = os.path.basename(relative)
        if not name.endswith(".loom") or name.endswith(".test.loom") or name.endswith(".mock.loom"):
            continue
        identifier = name[:-len(".loom")]
        if not is_prelude(relative) and identifier in compiled:
            screens[identifier] = path
        else:
            modules.append(path)
    return screens, modules


def compatible_update_baseline(repository, state, flavour, build):
    app_build = build or (load_json(os.path.join(state, flavour, "latest.json"), {}) or {}).get("appBuild")
    if not app_build:
        raise PublishError("no %s build has a published Loom baseline on this machine; publish an app build first" % flavour)
    folder = os.path.join(state, flavour, str(app_build))
    base = load_json(os.path.join(folder, "baseline.json"))
    if not base:
        raise PublishError("%s %s has no Loom baseline in %s; it was not published from this machine" % (flavour, app_build, folder))
    inputs = abi_inputs(repository)
    abi = abi_of(inputs)
    if abi != base["abi"]:
        changed = abi_difference(base.get("abiInputs", {}), inputs)
        listed = ", ".join(changed[:8]) + (" and %d more" % (len(changed) - 8) if len(changed) > 8 else "")
        raise NeedsAppBuild("this change needs a new app build: the Loom host contract of %s %s (ABI %s) is not this commit's (ABI %s)%s" % (flavour, app_build, base["abi"][:12], abi[:12], "; changed: " + listed if listed else ""))
    return app_build, folder, base


def check_update_abi(arguments):
    compatible_update_baseline(arguments.repository, state_root(arguments), flavour_of(arguments.flavour), arguments.build)
    return 0


def update(arguments):
    flavour = flavour_of(arguments.flavour)
    state = state_root(arguments)
    app_build, folder, base = compatible_update_baseline(arguments.repository, state, flavour, arguments.build)
    abi = base["abi"]
    compiled = compiled_screens(arguments.compiled)
    baseline_files = {entry["id"]: entry for entry in base["files"]}
    features = set(base.get("features", []))
    sources = loom_sources(arguments.repository)
    screen_sources, module_sources = modules_and_screens(sources, compiled)
    changed = []
    added = set()
    skipped = []
    waiting = []
    for identifier in sorted(compiled):
        screen = compiled[identifier]
        known = baseline_files.get(identifier)
        if known is None and "addedScreens" not in features:
            skipped.append("%s (new screen: %s %s takes new screens only with an app build)" % (identifier, flavour, app_build))
            waiting.append(identifier)
            continue
        if known is not None and known["sha256"] == screen["sha256"]:
            continue
        if is_protected(identifier):
            skipped.append("%s (protected: always from the app bundle)" % identifier)
            continue
        source = screen_sources.get(identifier)
        if source and SENSITIVE.search(read(source).decode(errors="replace")):
            skipped.append("%s (sensitive: always from the app bundle)" % identifier)
            continue
        changed.append(identifier)
        if known is None:
            added.add(identifier)
    for line in skipped:
        log("skipping %s" % line)
    strings = set(load_json(os.path.join(folder, "strings.json"), []) or [])
    baseline_values = load_json(os.path.join(folder, "string-values.json"))
    values = string_values(read(os.path.join(arguments.repository, STRINGS)))
    used = set()
    for path in [screen_sources[identifier] for identifier in changed if identifier in screen_sources] + module_sources:
        used |= keys_in_source(read(path).decode(errors="replace"))
    if not strings:
        log("warning: %s %s recorded no strings, so new string keys are not checked" % (flavour, app_build))
    missing_patterns = missing_string_patterns(used, strings) if strings else []
    missing = [key[:-1] if key.endswith("_") else key for key in missing_patterns]
    shipped_strings = {}
    if missing_patterns and changed:
        if "strings" not in features:
            raise NeedsAppBuild("this change needs a new app build: %s %s has no strings %s" % (flavour, app_build, ", ".join(missing[:12]) + (" and %d more" % (len(missing) - 12) if len(missing) > 12 else "")))
        absent, found_strings = resolve_missing_strings(missing_patterns, values)
        if absent:
            raise PublishError("the screens use strings %s that %s does not define" % (", ".join(absent[:12]), STRINGS))
        shipped_strings.update(found_strings)
    if "strings" in features and baseline_values is not None:
        everywhere = set()
        for relative, path in sources.items():
            if relative.endswith(".loom") and not relative.endswith((".test.loom", ".mock.loom")):
                everywhere |= keys_in_source(read(path).decode(errors="replace"))
        for key, value in strings_for(everywhere, values).items():
            if key in baseline_values and baseline_values[key] != value:
                shipped_strings[key] = value
    entry = next((build for build in flavour_index(state, flavour).get("builds", []) if build["appBuild"] == str(app_build)), {}) or {}
    previous = entry.get("update")
    previous_files = load_json(os.path.join(folder, "update.json"), {}) or {}
    previous_set = {item["id"]: item["sha256"] for item in previous_files.get("files", [])} if previous else {}
    previous_strings = previous_files.get("strings", {}) if previous else {}
    previous_skins = {item["id"]: item["sha256"] for item in previous_files.get("skins", [])} if previous else {}
    shipped_skins = {}
    if getattr(arguments, "skins", None) and "skins" in features:
        bundled_skins = base.get("skins", {})
        for identifier, entry in official_skins_in(arguments.skins).items():
            if bundled_skins.get(identifier) == entry["sha256"]:
                continue
            signature_path = entry["path"] + ".sig"
            if not os.path.isfile(signature_path):
                raise PublishError("the %s skin is not signed: run loom-publish.py sign-skins first" % identifier)
            shipped_skins[identifier] = dict(entry, signature=read(signature_path))
    elif getattr(arguments, "skins", None):
        changed_skins = sorted(identifier for identifier, entry in official_skins_in(arguments.skins).items() if base.get("skins", {}).get(identifier) not in (None, entry["sha256"]))
        if changed_skins:
            log("skipping skins %s: %s %s takes skins only with an app build" % (", ".join(changed_skins), flavour, app_build))
    current_skins = {identifier: entry["sha256"] for identifier, entry in shipped_skins.items()}
    current_set = {identifier: compiled[identifier]["sha256"] for identifier in changed}
    if arguments.revert:
        changed = []
        added = set()
        shipped_strings = {}
        shipped_skins = {}
        current_set = {}
        if not previous or (not previous_set and not previous_strings and not previous_skins):
            log("nothing to revert: %s %s shows its own screens" % (flavour, app_build))
            return 0
    elif not changed and not shipped_strings and not shipped_skins and not previous:
        if waiting:
            raise NeedsAppBuild("this change needs a new app build: %s %s takes no new screens from updates (%s)" % (flavour, app_build, ", ".join(waiting[:12])))
        log("nothing to publish: every screen matches %s %s's baseline" % (flavour, app_build))
        return 0
    elif current_set == previous_set and shipped_strings == previous_strings and current_skins == previous_skins:
        log("nothing to publish: %s %s already has these screens (revision %s)" % (flavour, app_build, previous.get("revision")))
        return 0
    revision = max(int(time.time()), int((previous or {}).get("revision", 0)) + 1)
    commit = commit_of(arguments.repository)
    manifest = {
        "format": UPDATE_FORMAT,
        "kind": "update",
        "flavour": flavour,
        "appBuild": str(app_build),
        "revision": revision,
        "abi": abi,
        "revert": not changed and not shipped_strings and not shipped_skins,
        "commit": commit,
        "createdAt": now(),
        "files": [dict({"id": identifier, "sha256": compiled[identifier]["sha256"], "size": compiled[identifier]["size"]}, **({"added": True} if identifier in added else {})) for identifier in changed],
    }
    if shipped_strings:
        manifest["strings"] = dict(sorted(shipped_strings.items()))
    if shipped_skins:
        manifest["skins"] = [{"id": identifier, "sha256": entry["sha256"], "size": entry["size"]} for identifier, entry in sorted(shipped_skins.items())]
    archive = pack_update(manifest, {identifier: read(compiled[identifier]["path"]) for identifier in changed},
                          {identifier: (read(entry["path"]), entry["signature"]) for identifier, entry in shipped_skins.items()})
    out = arguments.out or tempfile.mkdtemp(prefix="loom-update-")
    os.makedirs(out, exist_ok=True)
    archive_path = os.path.join(out, "loom-%s-%s-r%d.zip" % (flavour, app_build, revision))
    write(archive_path, archive)
    signer = signer_for(arguments)
    signature = signer.sign(archive)
    channel = Channel(arguments.dry_run, out)
    channel.configure()
    what = "%d screen%s" % (len(changed), "" if len(changed) == 1 else "s") if changed else ("strings or skins only" if shipped_strings or shipped_skins else "back to the app's own screens")
    if added:
        what += " (%d new)" % len(added)
    if shipped_strings:
        what += ", %d string%s" % (len(shipped_strings), "" if len(shipped_strings) == 1 else "s")
    if shipped_skins:
        what += ", skin%s %s" % ("" if len(shipped_skins) == 1 else "s", ", ".join(sorted(shipped_skins)))
    message = channel.send(archive_path, "%s Loom %s %s r%d: %s from %s" % (flavour_tag(flavour), flavour, app_build, revision, what, commit[:10]))
    record = {"revision": revision, "message": message, "sha256": sha256(archive), "size": len(archive), "signature": signature, "abi": abi, "files": len(changed), "revert": manifest["revert"], "commit": commit, "createdAt": manifest["createdAt"]}
    sources_path = None
    if changed:
        sources_manifest = dict(manifest, format=SOURCES_FORMAT, kind="revision", sources=sorted(sources))
        sources_manifest.pop("revert")
        sources_manifest.pop("strings", None)
        sources_manifest.pop("skins", None)
        sources_archive = pack_sources(sources_manifest, sources)
        sources_path = os.path.join(out, "loom-%s-%s-r%d-sources.zip" % (flavour, app_build, revision))
        write(sources_path, sources_archive)
        sources_signature = signer.sign(sources_archive)
        sources_message = channel.send(sources_path, "%s Loom %s %s r%d: sources of %s" % (flavour_tag(flavour), flavour, app_build, revision, commit[:10]))
        record["sources"] = {"revision": revision, "message": sources_message, "sha256": sha256(sources_archive), "size": len(sources_archive), "signature": sources_signature}

    def change(build):
        build["update"] = record
        return build

    index = updated_index(state, (flavour, str(app_build)), change)
    index_message, legacy_message, combined = publish_index(state, index, signer, channel, out, "%s r%d" % (app_build, revision))
    report = {"flavour": flavour, "appBuild": str(app_build), "revision": revision, "abi": abi, "commit": commit, "archive": archive_path, "sources": sources_path, "message": message, "indexMessage": index_message, "legacyIndexMessage": legacy_message, "sequence": index["sequence"], "screens": changed, "added": sorted(added), "strings": sorted(shipped_strings), "skins": sorted(shipped_skins), "skipped": skipped, "sent": channel.sent, "dryRun": arguments.dry_run}
    write_json(os.path.join(out, "report.json"), report)
    if arguments.dry_run:
        log("dry run: %s %s r%d (%s, %d bytes) prepared in %s; nothing recorded" % (flavour, app_build, revision, what, len(archive), out))
        return 0
    write_json(os.path.join(folder, "update.json"), manifest)
    record_index(state, index, combined)
    log("%s %s r%d published: %s, message %s, index message %s" % (flavour, app_build, revision, what, message, index_message))
    return 0


def abi_command(arguments):
    print(abi_of(abi_inputs(arguments.repository, arguments.revision)))
    return 0


def pack_command(arguments):
    try:
        manifest = json.loads(read(arguments.manifest))
    except (OSError, ValueError) as error:
        raise InputError("cannot read the manifest %s: %s" % (arguments.manifest, error))
    listed = manifest.get("files") if isinstance(manifest, dict) else None
    if not isinstance(listed, list) or not all(isinstance(entry, dict) and isinstance(entry.get("id"), str) and "sha256" in entry and "size" in entry for entry in listed):
        raise InputError("the manifest %s must be an object whose files entry is a list of entries with id, sha256 and size" % arguments.manifest)
    if manifest.get("skins"):
        raise InputError("the manifest %s lists skins, which pack cannot add" % arguments.manifest)
    files = {}
    for path in arguments.files:
        identifier = os.path.basename(path)[:-len(".loomb")]
        try:
            files[identifier] = read(path)
        except OSError as error:
            raise InputError("cannot read %s: %s" % (path, error.strerror or error))
    absent = [entry["id"] for entry in listed if entry["id"] not in files]
    if absent:
        raise InputError("the manifest lists %s, but no such .loomb file was given" % ", ".join(absent))
    write(arguments.out, pack_update(manifest, files))
    return 0


def main(argv):
    parser = argparse.ArgumentParser(prog="loom-publish.py")
    parser.add_argument("--repository", default=".")
    parser.add_argument("--state-dir")
    parser.add_argument("--key")
    parser.add_argument("--out")
    parser.add_argument("--dry-run", action="store_true", default=os.environ.get("LOOM_PUBLISH_DRY_RUN") == "1")
    commands = parser.add_subparsers(dest="command", required=True)
    abi_parser = commands.add_parser("abi")
    abi_parser.add_argument("--revision", default="HEAD")
    commands.add_parser("sign-skins").add_argument("directory")
    stamp_parser = commands.add_parser("stamp")
    stamp_parser.add_argument("--flavour", required=True)
    stamp_parser.add_argument("--revision", default="HEAD")
    stamp_parser.add_argument("plist")
    collect_parser = commands.add_parser("collect")
    collect_parser.add_argument("--tag", required=True)
    collect_parser.add_argument("--app", required=True)
    baseline_parser = commands.add_parser("baseline")
    baseline_parser.add_argument("--snapshot")
    baseline_parser.add_argument("--tag")
    baseline_parser.add_argument("--app")
    check_update_parser = commands.add_parser("check-update-abi")
    check_update_parser.add_argument("--flavour", required=True)
    check_update_parser.add_argument("--build")
    update_parser = commands.add_parser("update")
    update_parser.add_argument("--flavour", required=True)
    update_parser.add_argument("--build")
    update_parser.add_argument("--compiled", required=True)
    update_parser.add_argument("--skins")
    update_parser.add_argument("--revert", action="store_true", default=os.environ.get("LOOM_PUBLISH_REVERT") == "1")
    pack_parser = commands.add_parser("pack")
    pack_parser.add_argument("--manifest", required=True)
    pack_parser.add_argument("--output", dest="out", required=True)
    pack_parser.add_argument("files", nargs="*")
    arguments = parser.parse_args(argv)
    arguments.repository = os.path.abspath(arguments.repository)
    handlers = {"sign-skins": sign_skins, "abi": abi_command, "stamp": stamp, "collect": collect, "baseline": baseline,
                "check-update-abi": check_update_abi, "update": update, "pack": pack_command}
    try:
        return handlers[arguments.command](arguments)
    except NeedsAppBuild as error:
        sys.stderr.write("loom-publish: %s\n" % error)
        return NEEDS_APP_BUILD
    except InputError as error:
        sys.stderr.write("loom-publish: %s\n" % error)
        return 2
    except PublishError as error:
        sys.stderr.write("loom-publish: %s\n" % error)
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
