import base64
import hashlib
import hmac
import json
import os
import re
import subprocess
import sys

WRONG_PASSWORD = 3
DAMAGED = 4
MAGIC = b"TGX1"
CHECK_LABEL = b"TGX1 password check"
CHUNK_PATTERN = re.compile(r'^tgx\("([0-9a-f]{16})",(\d+),"([A-Za-z0-9+/=]*)"\);\n$')
CONFIG_PATTERN = re.compile(r'<script type="application/json" id="tgx-config">([^<]*)</script>')


class Damaged(Exception):
    pass


def aes_ctr(key, iv, data):
    if not data:
        return b""
    result = subprocess.run(
        [os.environ.get("TGX_OPENSSL", "/usr/bin/openssl"), "enc", "-d", "-aes-256-ctr", "-K", key.hex(), "-iv", iv.hex(), "-nopad"],
        input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
    return result.stdout


def chunk_path(root, file_id, index):
    return os.path.join(root, "data", file_id[:2], "%s.%d.js" % (file_id, index))


def open_chunk(root, keys, export_id, file_id, index, is_last):
    path = chunk_path(root, file_id, index)
    try:
        with open(path, "r", encoding="ascii") as handle:
            text = handle.read()
    except (OSError, UnicodeDecodeError) as error:
        raise Damaged("missing chunk %s.%d: %s" % (file_id, index, error))
    match = CHUNK_PATTERN.match(text)
    if not match or match.group(1) != file_id or int(match.group(2)) != index:
        raise Damaged("malformed chunk %s.%d" % (file_id, index))
    sealed = base64.b64decode(match.group(3), validate=True)
    if len(sealed) < 48:
        raise Damaged("short chunk %s.%d" % (file_id, index))
    body, tag = sealed[:-32], sealed[-32:]
    header = MAGIC + export_id + bytes.fromhex(file_id) + index.to_bytes(4, "big") + bytes([1 if is_last else 0])
    expected = hmac.new(keys[1], header + body, hashlib.sha256).digest()
    if not hmac.compare_digest(expected, tag):
        raise Damaged("authentication failed for %s.%d" % (file_id, index))
    iv = body[:16]
    if iv[8:] != bytes(8):
        raise Damaged("bad counter block in %s.%d" % (file_id, index))
    return aes_ctr(keys[0], iv, body[16:])


def read_file(root, keys, export_id, file_id, chunks):
    parts = []
    for index in range(chunks):
        parts.append(open_chunk(root, keys, export_id, file_id, index, index == chunks - 1))
    return b"".join(parts)


def main():
    if len(sys.argv) != 4:
        sys.stderr.write("usage: decrypt_export.py <export folder> <password> <output folder>\n")
        return 2
    root, password, output = sys.argv[1], sys.argv[2], sys.argv[3]
    with open(os.path.join(root, "Telegram Export.html"), "r", encoding="utf-8") as handle:
        html = handle.read()
    match = CONFIG_PATTERN.search(html)
    if not match:
        sys.stderr.write("no configuration\n")
        return DAMAGED
    config = json.loads(match.group(1))
    if config.get("format") != 1 or config["kdf"]["name"] != "PBKDF2-HMAC-SHA256+HKDF-Expand":
        return DAMAGED
    salt = base64.b64decode(config["kdf"]["salt"])
    master = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt, int(config["kdf"]["iterations"]), 32)
    keys = (hmac.new(master, b"TGX1 encryption key\x01", hashlib.sha256).digest(), hmac.new(master, b"TGX1 authentication key\x01", hashlib.sha256).digest())
    export_id = bytes.fromhex(config["export"])
    check = hmac.new(keys[1], CHECK_LABEL + export_id, hashlib.sha256).digest()
    if not hmac.compare_digest(check, bytes.fromhex(config["kdf"]["check"])):
        sys.stderr.write("wrong password\n")
        return WRONG_PASSWORD
    try:
        index = json.loads(read_file(root, keys, export_id, config["index"]["id"], int(config["index"]["chunks"])).decode("utf-8"))
        referenced = {config["index"]["id"]: int(config["index"]["chunks"])}
        written = []
        for path, file_id, size, chunks in index["files"]:
            if path.startswith("/") or ".." in path.split("/"):
                raise Damaged("unsafe path %r" % path)
            content = read_file(root, keys, export_id, file_id, chunks)
            if len(content) != size:
                raise Damaged("size mismatch for %r" % path)
            target = os.path.join(output, path)
            os.makedirs(os.path.dirname(target), exist_ok=True)
            with open(target, "wb") as handle:
                handle.write(content)
            referenced[file_id] = chunks
            written.append(path)
    except Damaged as error:
        sys.stderr.write("damaged: %s\n" % error)
        return DAMAGED
    present = set()
    for directory, _, names in os.walk(os.path.join(root, "data")):
        for name in names:
            present.add(os.path.relpath(os.path.join(directory, name), root))
    expected = set()
    for file_id, chunks in referenced.items():
        for chunk in range(chunks):
            expected.add(os.path.relpath(chunk_path(root, file_id, chunk), root))
    top = sorted(os.listdir(root))
    json.dump({"entry": index.get("entry"), "files": written, "unreferenced": sorted(present - expected), "top": top}, sys.stdout)
    return 0


if __name__ == "__main__":
    sys.exit(main())
