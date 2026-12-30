#!/usr/bin/env python3
import argparse
import hashlib
import json
import os
import runpy
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
REPOSITORY = os.path.dirname(HERE)
LOOM = runpy.run_path(os.path.join(HERE, "loom-publish.py"))
PublishError = LOOM["PublishError"]
SIGNATURE_PREFIX = b"<!-- telegram-dictator-asset-signature:\n"
MANIFEST_LIMIT = 256 * 1024
NAME_CHARACTERS = set("abcdefghijklmnopqrstuvwxyz0123456789-")
HEX = set("0123456789abcdef")


class InputError(Exception):
    pass


def digest(path):
    hasher = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(4 << 20), b""):
            hasher.update(chunk)
    return hasher.hexdigest()


def fingerprint(files):
    lines = sorted("%s\t%d\t%s" % (item["path"], item["bytes"], item["sha256"]) for item in files)
    return hashlib.sha256("\n".join(lines).encode()).hexdigest()[:16]


def is_name(value):
    return isinstance(value, str) and 0 < len(value) <= 64 and set(value) <= NAME_CHARACTERS


def is_fingerprint(value):
    return isinstance(value, str) and len(value) == 16 and set(value) <= HEX


def has_size_and_digest(entry):
    size = entry.get("bytes")
    checksum = entry.get("sha256")
    return type(size) is int and size >= 0 and isinstance(checksum, str) and len(checksum) == 64 and set(checksum) <= HEX


class Asset:
    def __init__(self, sidecar):
        try:
            with open(sidecar, "rb") as handle:
                data = handle.read(MANIFEST_LIMIT + 1)
        except OSError as error:
            raise InputError("cannot read %s: %s" % (sidecar, error.strerror or error))
        if len(data) > MANIFEST_LIMIT:
            raise PublishError("%s is too large for a manifest" % sidecar)
        content = data[:data.rfind(SIGNATURE_PREFIX)] if SIGNATURE_PREFIX in data else data
        try:
            self.manifest = json.loads(content)
        except ValueError as error:
            raise InputError("%s is not a JSON manifest: %s" % (sidecar, error))
        if not isinstance(self.manifest, dict):
            raise InputError("%s must contain a manifest object" % sidecar)
        name = self.manifest.get("name")
        stamp = self.manifest.get("fingerprint")
        if not is_name(name) or not is_fingerprint(stamp):
            raise InputError("%s has no valid name and fingerprint" % sidecar)
        files = self.manifest.get("files")
        if not isinstance(files, list) or not files or not all(
            isinstance(item, dict) and isinstance(item.get("path"), str) and has_size_and_digest(item)
            for item in files
        ):
            raise InputError("%s needs a files list with valid path, bytes and sha256 fields" % sidecar)
        archive = self.manifest.get("archive")
        if not isinstance(archive, dict) or not isinstance(archive.get("name"), str) or not has_size_and_digest(archive):
            raise InputError("%s needs an archive with valid name, bytes and sha256 fields" % sidecar)
        if fingerprint(files) != stamp:
            raise PublishError("%s: the fingerprint %s doesn't match its file list" % (sidecar, stamp))
        self.folder = os.path.dirname(os.path.abspath(sidecar))
        expected = "dictator-%s-%s.tar" % (name, stamp)
        if archive.get("name") != expected or os.path.basename(sidecar) != "dictator-%s-%s.json" % (name, stamp):
            raise PublishError("%s: the pair must be named %s and its .json" % (sidecar, expected))
        self.name = name
        self.fingerprint = stamp
        self.archive = os.path.join(self.folder, expected)
        if not os.path.isfile(self.archive) or os.path.islink(self.archive):
            raise PublishError("%s is missing" % self.archive)
        if os.path.getsize(self.archive) != archive.get("bytes") or digest(self.archive) != archive.get("sha256"):
            raise PublishError("%s doesn't match its manifest's size or SHA-256" % self.archive)

    def signed_manifest(self, signer, build):
        manifest = dict(self.manifest)
        manifest.setdefault("dictatorBuild", int(build))
        if not isinstance(manifest["dictatorBuild"], int) or manifest["dictatorBuild"] <= 0:
            raise PublishError("%s: dictatorBuild must be a positive whole number" % self.name)
        content = (json.dumps(manifest, indent=2, sort_keys=True) + "\n").encode()
        signature = signer.sign(content)
        signed = content + SIGNATURE_PREFIX + ("edSignature: %s\nlength: %d\n-->\n" % (signature, len(content))).encode()
        if len(signed) > MANIFEST_LIMIT:
            raise PublishError("the signed manifest of %s is too large" % self.name)
        return signed


def assets_of(arguments):
    found = []
    if arguments.catalog:
        try:
            with open(arguments.catalog, encoding="utf-8") as handle:
                catalog = json.load(handle)
        except (OSError, ValueError) as error:
            raise InputError("cannot read the catalog %s: %s" % (arguments.catalog, getattr(error, "strerror", None) or error))
        layers = catalog.get("layers", {}) if isinstance(catalog, dict) else None
        if not isinstance(layers, dict) or not all(isinstance(layer, dict) for layer in layers.values()):
            raise InputError("the catalog %s must be an object whose layers is an object of layer objects" % arguments.catalog)
        if str(catalog.get("build")) != str(arguments.build):
            raise PublishError("the catalog is for build %s, not %s" % (catalog.get("build"), arguments.build))
        for name, layer in sorted(layers.items(), key=lambda item: (item[0] != "golden-base", item[0])):
            if not is_name(name) or not is_fingerprint(layer.get("fingerprint")):
                raise PublishError("the catalog names an invalid layer %r" % name)
            sidecar = os.path.join(arguments.assets, name, layer["fingerprint"], "dictator-%s-%s.json" % (name, layer["fingerprint"]))
            asset = Asset(sidecar)
            if asset.manifest.get("archive") != layer.get("archive"):
                raise PublishError("%s %s on disk isn't the archive the catalog pins" % (name, layer["fingerprint"]))
            found.append(asset)
    for sidecar in arguments.pair:
        found.append(Asset(sidecar))
    return found


class Channel:
    def __init__(self, chat_id, name):
        self.api = os.environ.get("TELEHARNESS_BOT_API", "http://localhost:8081")
        bot = os.environ.get("bot_id", "")
        token = os.environ.get("bot_token", "")
        if not bot or not token or not chat_id:
            raise PublishError("bot_id, bot_token and the channel id are needed to publish")
        self.path = ("%s:%s" % (bot, token)) if bot.startswith("bot") else ("bot%s:%s" % (bot, token))
        self.chat = chat_id
        self.name = name.lstrip("@")
        self.local = self.call_raw("getMe") is not None

    def call_raw(self, method, *options):
        result = subprocess.run(["curl", "-q", "-sS", "--max-time", "3600"] + list(options) + ["%s/%s/%s" % (self.api, self.path, method)], capture_output=True)
        if result.returncode != 0:
            return None
        try:
            reply = json.loads(result.stdout)
        except ValueError:
            return None
        if not reply.get("ok"):
            raise PublishError("%s was refused: %s %s" % (method, reply.get("error_code"), reply.get("description")))
        return reply.get("result")

    def call(self, method, *options):
        result = self.call_raw(method, *options)
        if result is None:
            raise PublishError("%s could not reach %s" % (method, self.api))
        return result

    def check(self):
        if self.name:
            chat = self.call("getChat", "--data-urlencode", "chat_id=@" + self.name)
            if str(chat.get("id")) != str(self.chat):
                raise PublishError("@%s and %s are different chats" % (self.name, self.chat))

    def send(self, path, size):
        if size > 50_000_000 and not self.local:
            raise PublishError("%s is over 50 MB and the local Bot API server at %s isn't running" % (os.path.basename(path), self.api))
        message = self.call("sendDocument", "--form-string", "chat_id=%s" % self.chat, "--form-string", "disable_notification=true", "-F", "document=@%s" % path)
        return message["message_id"]

    def copy(self, from_chat, message_id):
        message = self.call("copyMessage", "--form-string", "chat_id=%s" % self.chat, "--form-string", "from_chat_id=%s" % from_chat, "--form-string", "message_id=%d" % message_id, "--form-string", "disable_notification=true")
        return message["message_id"]


def record_path(arguments, asset):
    return os.path.join(arguments.records, str(arguments.channel_id), "%s-%s.json" % (asset.name, asset.fingerprint))


def posted_elsewhere(arguments, asset, archive_sha256):
    name = "%s-%s.json" % (asset.name, asset.fingerprint)
    root = arguments.records
    if not os.path.isdir(root):
        return None
    for chat in sorted(os.listdir(root)):
        if chat == str(arguments.channel_id) or not chat.lstrip("-").isdigit():
            continue
        try:
            with open(os.path.join(root, chat, name)) as handle:
                entry = json.load(handle)
        except (OSError, ValueError):
            continue
        if isinstance(entry.get("archive"), int) and entry.get("sha256") == archive_sha256:
            return chat, entry["archive"], entry.get("mirrored") is True
    return None


def write_record(path, entry):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path + ".tmp", "w") as handle:
        json.dump(entry, handle)
    os.replace(path + ".tmp", path)


def mirror(arguments, asset, signed, copy_from=None):
    address = os.environ.get("ssh_address", "")
    host = os.environ.get("ssh_host", "")
    folder = arguments.mirror_folder
    if not address or not host or not folder:
        print("warning: %s %s is not mirrored over HTTPS: ssh_address, ssh_host and the mirror folder are needed" % (asset.name, asset.fingerprint))
        return False
    remote = "%s/dictator-golden/%s/%s" % (folder, asset.name, asset.fingerprint)
    options = ["-o", "ConnectTimeout=20", "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=4"]
    subprocess.run(["ssh", "-n"] + options + [host, "mkdir -p ~/%s" % remote], check=True)
    with tempfile.TemporaryDirectory() as staging:
        sidecar = os.path.join(staging, "dictator-%s-%s.json" % (asset.name, asset.fingerprint))
        with open(sidecar, "wb") as handle:
            handle.write(signed)
        name = os.path.basename(asset.archive)
        copied = False
        if copy_from:
            source = "%s/dictator-golden/%s/%s/%s" % (copy_from, asset.name, asset.fingerprint, name)
            size = os.path.getsize(asset.archive)
            command = "test \"$(wc -c < ~/'%s' | tr -d ' ')\" = %d && cp -f ~/'%s' ~/'%s/%s.partial'" % (source, size, source, remote, name)
            copied = subprocess.run(["ssh", "-n"] + options + [host, command]).returncode == 0
            if copied:
                print("Copied %s %s on the mirror from %s" % (asset.name, asset.fingerprint, copy_from))
        if not copied:
            subprocess.run(["scp"] + options + [asset.archive, "%s/%s/%s.partial" % (address, remote, name)], check=True)
        subprocess.run(["scp"] + options + [sidecar, "%s/%s/" % (address, remote)], check=True)
    subprocess.run(["ssh", "-n"] + options + [host, "cd ~/%s && mv -f '%s.partial' '%s'" % (remote, os.path.basename(asset.archive), os.path.basename(asset.archive))], check=True)
    return True


def main():
    parser = argparse.ArgumentParser(description="Sign Dictator's setup assets with Telegram's update key and post each new pair to the Dictator updates channel before the appcast.")
    parser.add_argument("--build", required=True, help="the Dictator build these assets ship with")
    parser.add_argument("--catalog", help="the golden catalog embedded in this Dictator build")
    parser.add_argument("--assets", help="the layer output tree with <name>/<fingerprint>/ pairs")
    parser.add_argument("--pair", action="append", default=[], help="another dictator-<name>-<fingerprint>.json next to its .tar")
    parser.add_argument("--channel-id", default=os.environ.get("DICTATOR_ASSETS_CHANNEL_ID", ""))
    parser.add_argument("--channel-name", default=os.environ.get("DICTATOR_ASSETS_CHANNEL_NAME", ""))
    parser.add_argument("--records", default=os.path.join(os.path.expanduser("~"), "telegram-ship-state", "dictator-assets"))
    parser.add_argument("--key", default=os.environ.get("SPARKLE_ED_KEY_FILE") or os.path.join(os.path.expanduser("~"), ".credentials", "sparkle-ed25519", "ed25519_private_seed.txt"))
    parser.add_argument("--mirror-folder", default="")
    parser.add_argument("--mirror-copy-from", default="", help="another environment's mirror folder on the same host to copy an already mirrored archive from")
    parser.add_argument("--out", help="also write each signed manifest here")
    parser.add_argument("--dry-run", action="store_true", help="check and sign, post nothing")
    arguments = parser.parse_args()
    if not str(arguments.build).isdigit():
        parser.error("the build must be a number")
    if arguments.catalog and not arguments.assets:
        parser.error("--catalog needs --assets")
    try:
        assets = assets_of(arguments)
        if not assets:
            print("No Dictator assets to publish")
            return 0
        cache = os.environ.get("LOOM_SIGN_CACHE") or os.path.join(os.path.expanduser("~"), "telegram-ship-state", "tools")
        signer = LOOM["Signer"](REPOSITORY, arguments.key, LOOM["public_key_of"](REPOSITORY), cache)
        signer.check_key()
        channel = None
        for asset in assets:
            signed = asset.signed_manifest(signer, arguments.build)
            if arguments.out:
                os.makedirs(arguments.out, exist_ok=True)
                with open(os.path.join(arguments.out, "dictator-%s-%s.json" % (asset.name, asset.fingerprint)), "wb") as handle:
                    handle.write(signed)
            record = record_path(arguments, asset)
            if os.path.exists(record):
                print("Already in the channel; skipping %s %s" % (asset.name, asset.fingerprint))
                continue
            if arguments.dry_run:
                print("Would post %s (%d bytes) and its signed manifest" % (os.path.basename(asset.archive), os.path.getsize(asset.archive)))
                continue
            if channel is None:
                channel = Channel(arguments.channel_id, arguments.channel_name)
                channel.check()
            archive_sha256 = digest(asset.archive)
            source = posted_elsewhere(arguments, asset, archive_sha256)
            archive_message = None
            if source:
                try:
                    archive_message = channel.copy(source[0], source[1])
                    print("Copied %s %s from %s message %d" % (asset.name, asset.fingerprint, source[0], source[1]))
                except PublishError as error:
                    print("warning: couldn't copy %s %s from %s (%s), uploading it" % (asset.name, asset.fingerprint, source[0], error))
            with tempfile.TemporaryDirectory() as staging:
                sidecar = os.path.join(staging, "dictator-%s-%s.json" % (asset.name, asset.fingerprint))
                with open(sidecar, "wb") as handle:
                    handle.write(signed)
                if archive_message is None:
                    archive_message = channel.send(asset.archive, os.path.getsize(asset.archive))
                manifest_message = channel.send(sidecar, len(signed))
            entry = {"build": int(arguments.build), "archive": archive_message, "manifest": manifest_message, "mirrored": False, "sha256": archive_sha256}
            write_record(record, entry)
            print("Posted %s %s to %s: messages %d and %d" % (asset.name, asset.fingerprint, arguments.channel_name or arguments.channel_id, archive_message, manifest_message))
            if arguments.mirror_folder:
                try:
                    copy_from = arguments.mirror_copy_from if source and source[2] and arguments.mirror_copy_from != arguments.mirror_folder else None
                    entry["mirrored"] = mirror(arguments, asset, signed, copy_from or None)
                except (OSError, subprocess.CalledProcessError) as error:
                    print("warning: %s %s is in the channel but not on the HTTPS mirror: %s" % (asset.name, asset.fingerprint, error))
                write_record(record, entry)
    except InputError as error:
        print("dictator-assets-publish.py: %s" % " ".join(str(error).splitlines()), file=sys.stderr)
        return 2
    except (PublishError, OSError, ValueError, subprocess.CalledProcessError) as error:
        print("error: %s" % error, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
