import argparse
import json
import os
import random
import re
import struct
import subprocess
import sys
import time
from pathlib import Path

parser = argparse.ArgumentParser(description="Give the Swift code and the Rust crate the same lines and compare the answers byte by byte.")
parser.add_argument("out", type=Path, help="directory for build products")
parser.add_argument("--reference", type=Path, required=True, help="the Swift driver from the text of the request")
parser.add_argument("--seed", type=int, default=1)
parser.add_argument("--count", type=int, default=100_000, help="generated lines besides the fixed ones")
args = parser.parse_args()
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
revision = "2ef2dd67830af9cefc2ac66a2c2e626ec1cab1cc"


def original(path):
    return subprocess.check_output(["git", "show", f"{revision}:packages/{path}"], cwd=crate)


def build_swift():
    security = Path("WebAppUI/Sources/MiniAppSecurity")
    flags = ["-O", "-wmo", "-enable-testing", "-package-name", "mini", "-module-cache-path", out / "modules", "-I", out]
    swiftc = os.environ.get("SWIFTC", "swiftc")

    def module(name, files):
        for path in files:
            (out / path.name).write_bytes(original(path))
        subprocess.run([swiftc, *flags, "-parse-as-library", "-module-name", name, "-emit-module", "-emit-module-path", out / f"{name}.swiftmodule",
                        "-emit-object", "-o", out / f"{name}.o", *(path.name for path in files)], check=True, cwd=out)

    module("PlatformServices", [Path("PlatformServices/Sources/PlatformServices/PlatformDownloadName.swift")])
    module("MiniAppSecurity", [security / f"{name}.swift" for name in ("MiniAppBridgeRules", "WebAppBridgeSecurity", "MiniAppMediaURLPolicy", "MiniAppEventReply", "MiniAppAnswer")])
    main = out / "main.swift"
    main.write_bytes(args.reference.read_bytes())
    program = out / "swift-reference"
    subprocess.run([swiftc, *flags, main, out / "PlatformServices.o", out / "MiniAppSecurity.o", "-o", program], check=True, cwd=out)
    return program


def build_rust():
    env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"), RUSTFLAGS="-C overflow-checks=on")
    subprocess.run(["cargo", "build", "--release", "--offline", "--manifest-path", crate / "Cargo.toml", "--example", "compare"], env=env, check=True)
    return out / "target" / "release" / "examples" / "compare"


rng = random.Random(args.seed)


def pick(*items):
    return rng.choice(items)


def h(value):
    if value is None:
        return "-"
    data = value if isinstance(value, bytes) else value.encode("utf-8", "replace")
    return data.hex() if data else "."


def b(value=None):
    return pick("0", "1") if value is None else ("1" if value else "0")


ODD_TEXT = ["", " ", "a", "ab c", "\t x \n", "\u00a0x\u00a0", "\u2003", "\u200b", "\u0085", "\u2028", "\u2029", "\x00", "a\x00b", "\x1f", "\x7f",
            "\"", "\\", "/", "</script>", "é", "e\u0301", "👨‍👩‍👧", "🇺🇸🇺", "\r\n", "İ", "ß", "ﬁ", "K\u212a", ".", "..", "...", "../x", "a/b", "a\\b", ".hidden",
            "\u202egnp.exe", "\u061c", "x.", "x .", "CON", "file.JPG", "a.jpeg", "b.MP4", "c.webm", "d.tar.gz", "e.ｊｐｇ", "f.jpg ", "UPPER.PNG", "users", "bots",
            "groups", "channels", "default", "destructive", "ok", "close", "cancel", "true", "1", "0", "-1", "+7", "007", " 7", "7 ", "9223372036854775807",
            "9223372036854775808", "-9223372036854775808", "2147483647", "2147483648", "https://t.me", "key", "UNKNOWN_ERROR", "%", "%41", "%zz", "a b"]


def text(long=False):
    if rng.random() < 0.55:
        return pick(*ODD_TEXT)
    if long or rng.random() < 0.08:
        unit = pick("a", "é", "e\u0301", "👨‍👩‍👧", "\"", "\u2028", "ab ", "🇺🇸", "\r\n")
        size = pick(63, 64, 65, 255, 256, 257, 1023, 1024, 1025, 4095, 4096, 4097, 300)
        return unit * max(1, size // pick(1, len(unit.encode()))) + pick("", "a", " ")
    return "".join(pick(*ODD_TEXT) for _ in range(rng.randrange(1, 4)))


NUMBERS = ["0", "1", "-0", "-1", "2", "17", "18", "21", "0.0", "1.0", "-0.0", "1.5", "17.999999999999999999", "18.0", "1e0", "1E0", "10e-1", "0e5", "1e2",
           "1e400", "-1e400", "1e-400", "2147483647", "2147483648", "-2147483649", "4294967296", "9007199254740992", "9007199254740993",
           "9223372036854775807", "9223372036854775808", "-9223372036854775809", "18446744073709551615", "18446744073709551616",
           "123456789012345678901234567890", "1.0000000000000000001", "0.1", "3.141592653589793238", "1.7976931348623157e308", "5e-324", "100000000000000000000.5"]
BAD_NUMBERS = ["00", "01", "1.", ".5", "+1", "NaN", "Infinity", "-Infinity", "0x10", "1e", "- 1"]


def json_string(value):
    out_ = ['"']
    for c in value:
        n = ord(c)
        if rng.random() < 0.05:
            if n > 0xffff:
                n -= 0x10000
                out_.append("\\u%04x\\u%04x" % (0xd800 + (n >> 10), 0xdc00 + (n & 0x3ff)))
            else:
                out_.append("\\u%04X" % n)
        elif c in '"\\':
            out_.append("\\" + c)
        elif n < 32:
            out_.append("\\u%04x" % n if rng.random() < 0.97 else c)
        else:
            out_.append(c)
    if rng.random() < 0.02:
        out_.append(pick("\\ud800", "\\udc00", "\\ud800a", "\\q", "\\/", "\\u12", "\\u0000", "\\ud83d\\ude00"))
    out_.append('"')
    return "".join(out_)


def space():
    return pick("", "", "", "", " ", "\n", "\t", "\r\n ", "  ") if rng.random() < 0.98 else pick("\u00a0", "\f", "/**/", "\v")


def value(depth=0):
    r = rng.random()
    if depth > 3 or r < 0.55:
        kind = rng.random()
        if kind < 0.4:
            return json_string(text())
        if kind < 0.7:
            return pick(*NUMBERS) if rng.random() < 0.95 else pick(*BAD_NUMBERS)
        return pick("true", "false", "null")
    if r < 0.75:
        return "[" + ",".join(space() + value(depth + 1) for _ in range(rng.randrange(0, 4))) + space() + "]"
    return obj([(text(), value(depth + 1)) for _ in range(rng.randrange(0, 4))])


def obj(pairs):
    pairs = list(pairs)
    if pairs and rng.random() < 0.08:
        k, _ = pick(*pairs)
        pairs.insert(rng.randrange(len(pairs) + 1), (k, value(2)))
    tail = "," if pairs and rng.random() < 0.02 else ""
    return "{" + ",".join(space() + json_string(k) + space() + ":" + space() + v for k, v in pairs) + tail + space() + "}"


def string_value(long=False):
    return json_string(text(long)) if rng.random() < 0.88 else value()


def url_value():
    return json_string(url()) if rng.random() < 0.9 else value()


def button():
    pairs = [("id", string_value()), ("type", json_string(pick("default", "destructive", "ok", "close", "cancel", "OK", "", "x")) if rng.random() < 0.9 else value()),
             ("text", string_value())]
    return obj(p for p in pairs if rng.random() < 0.8) if rng.random() < 0.95 else value()


FIELDS = {
    "passed": lambda: pick("true", "false", "1", "0", "1.0", "\"true\"", "null", "2"),
    "age": lambda: pick(*NUMBERS, "\"18\"", "true", "null"),
    "url": url_value,
    "try_instant_view": lambda: pick("true", "false", "1", "0", "null", "\"true\"", "1.0"),
    "file_name": string_value,
    "media_url": url_value,
    "text": string_value,
    "query": string_value,
    "chat_types": lambda: "[" + ",".join(json_string(pick("users", "bots", "groups", "channels", "x", "")) if rng.random() < 0.95 else value() for _ in range(rng.randrange(0, 6))) + "]" if rng.random() < 0.92 else value(),
    "data": lambda: string_value() if rng.random() < 0.5 else value(),
    "req_id": string_value,
    "method": string_value,
    "params": lambda: value(1) if rng.random() < 0.7 else string_value(True),
    "message": string_value,
    "title": string_value,
    "buttons": lambda: "[" + ",".join(button() for _ in range(rng.randrange(0, 6))) + "]" if rng.random() < 0.92 else value(),
    "token": lambda: string_value(rng.random() < 0.3),
    "key": string_value,
    "value": lambda: string_value() if rng.random() < 0.8 else "null",
    "custom_emoji_id": lambda: json_string(pick("0", "1", "-1", "+5", "005", " 5", "5 ", "", "9223372036854775807", "9223372036854775808", "x", "٥")) if rng.random() < 0.9 else value(),
    "duration": lambda: pick(*NUMBERS, "\"3600\"", "\"+1\"", "\"-0\"", "\"2147483648\"", "\"\"", "null", "true", "false"),
    "slug": string_value,
}
PAYLOAD_KINDS = {
    "verifyAge": ["passed", "age"], "openLink": ["url", "try_instant_view"], "download": ["url", "file_name"], "story": ["media_url", "text"],
    "inline": ["query", "chat_types"], "custom": ["req_id", "method", "params"], "popup": ["message", "title", "buttons"], "biometryToken": ["token"],
    "storage": ["req_id", "key", "value"], "emoji": ["custom_emoji_id", "duration"], "reject": ["req_id", "slug"], "rejectScript": ["req_id", "slug"],
    "encodeObject": ["data", "value", "req_id"],
}


def damaged(data):
    data = bytearray(data)
    for _ in range(pick(1, 1, 2, 4)):
        r = rng.random()
        if r < 0.4 and data:
            data[rng.randrange(len(data))] = pick(0, 34, 44, 92, 123, 125, 0x80, 0xc0, 0xed, 0xff, rng.randrange(256))
        elif r < 0.6 and data:
            del data[rng.randrange(len(data)):]
        elif r < 0.8 and data:
            del data[rng.randrange(len(data))]
        else:
            data[rng.randrange(len(data) + 1):0] = pick(b"\xef\xbb\xbf", b"\0", b",", b"]", b"}", b"\"", b" ", b"\xed\xa0\x80", b"\xc0\xaf", bytes([rng.randrange(256)]))
    return bytes(data)


def payload(kind):
    r = rng.random()
    if r < 0.01:
        return None
    if r < 0.03:
        depth = pick(2, 63, 64, 128, 256, 511, 512, 513, 514, 600, 2000)
        inner = pick("1", "\"a\"", "")
        return pick("{\"params\":" + "[" * depth + inner + "]" * depth + ",\"req_id\":\"r\",\"method\":\"m\",\"data\":1,\"message\":\"m\"}",
                    "{\"a\":" * depth + "1" + "}" * depth).encode()
    if r < 0.05:
        return value().encode("utf-8", "replace")
    keys = PAYLOAD_KINDS[kind]
    pairs = [(k, FIELDS[k]()) for k in keys if rng.random() < 0.93]
    if rng.random() < 0.1:
        pairs.append((text(), value()))
    rng.shuffle(pairs)
    data = (space() + obj(pairs) + space()).encode("utf-8", "replace")
    r = rng.random()
    if r < 0.07:
        return damaged(data)
    if r < 0.09:
        return data.decode("utf-8", "replace").encode(pick("utf-16", "utf-16-le", "utf-16-be", "utf-32", "utf-32-le", "utf-8-sig"), "replace")
    return data


def v4(*octets):
    return ".".join(map(str, octets))


LOOP = v4(127, 0, 0, 1)

SCHEMES = ["https", "https", "https", "HTTPS", "hTtPs", "http", "ftp", "tg", "javascript", "data", "file", "blob", "about", "vbscript", "JavaScript", "a+b-c.d", "1a", "", "h ttps", "%68ttps"]
HOSTS = ["example.com", "EXAMPLE.Com", "cdn.example.com", "a.b", "a.bc", "xn--e1afmkfd.xn--p1ai", "пример.рф", "é.example", "ex%61mple.com", "example%2ecom", "%31%32%37.0.0.1",
         "localhost", "localhost.", "a.localhost", "a.local", "a.local.", "local", "intranet", "example.com.", "example.com..", ".example.com", "a..b", "-a.com", "a-.com",
         "a_b.com", "a.123", "a.1a", LOOP, "8.8.8.8", "8.8.8.8.", "127.1", "0177.0.0.1", "0x7f.0.0.1", "0x7f000001", "2130706433", "8.8.8.08", v4(10, 0, 0, 1),
         v4(172, 16, 0, 1), v4(172, 32, 0, 1), v4(192, 168, 0, 1), v4(169, 254, 1, 1), v4(100, 64, 0, 1), v4(100, 128, 0, 1), "224.0.0.1", "255.255.255.255", "256.1.1.1", "1.2.3", "1.2.3.4.5",
         "[::1]", "[::]", "[2606:4700:4700::1111]", "[::ffff:8.8.8.8]", f"[::ffff:{LOOP}]", "[::ffff:7f00:1]", "[64:ff9b::8.8.8.8]", "[fe80::1]", "[fe80::1%25en0]",
         "[fe80::1%en0]", "[fc00::1]", "[ff02::1]", "[1::2::3]", "[:::]", "[1:2:3:4:5:6:7:8]", "[1:2:3:4:5:6:7::]", "[v1.a]", "[", "]", "[]", "[example.com]", f"[{LOOP}]",
         "a b.com", "a<b.com", "a|b.com", "a^b.com", "a`b.com", "a{b}.com", "ｅｘａｍｐｌｅ.com", "example。com", "１２７.0.0.1", "%00.com", "%2F.com", "%40.com", "%", "%zz.com", "", "a" * 63 + ".com", "a" * 64 + ".com"]


def ipv6_text():
    groups = ["%x" % pick(0, 0, 1, 0xffff, 0xfe80, 0xfc00, 0xff02, 0x64, 0xff9b, 0x2001, rng.randrange(65536)) for _ in range(pick(1, 2, 3, 6, 7, 8, 8, 8, 9))]
    if rng.random() < 0.1:
        groups[rng.randrange(len(groups))] = pick("00000", "g", "", "12345", "ABCD", "Ff", "+1", " 1")
    if rng.random() < 0.3:
        groups.append(ipv4_text())
    s = ":".join(groups)
    if rng.random() < 0.6:
        i = rng.randrange(len(groups) + 1)
        j = rng.randrange(i, len(groups) + 1)
        s = ":".join(groups[:i]) + "::" + ":".join(groups[j:])
    if rng.random() < 0.05:
        s += pick("%en0", "%", ":", "::", ".")
    return s


def ipv4_text():
    parts = [str(pick(0, 1, 8, 10, 100, 127, 169, 172, 192, 224, 254, 255, 256, 64, 128, 16, 31, 168, rng.randrange(300))) for _ in range(pick(4, 4, 4, 4, 3, 5))]
    if rng.random() < 0.1:
        parts[rng.randrange(len(parts))] = pick("01", "00", "0x1", "", "+1", "-1", "1a", "0001", " 1", "١")
    return ".".join(parts)


def url():
    if rng.random() < 0.04:
        return text()
    scheme = pick(*SCHEMES)
    host = pick(*HOSTS) if rng.random() < 0.7 else pick("[" + ipv6_text() + "]", ipv4_text())
    user = pick("", "", "", "", "", "", "", "u@", "u:p@", "@", ":@", "a%40b@", "a@b@", "u:@", ":p@", "é@", "u\\@")
    port = pick("", "", "", "", ":", ":443", ":80", ":0", ":8443", ":65535", ":65536", ":-1", ":+1", ":0443", ":99999999999999999999", ":4a3", ": 443", ":443:443")
    path = pick("", "/", "/a", "/a/b.png", "/a b", "//x", "/%", "/%zz", "/%20", "/../..", "/é", "/a\\b", "/\"<>{}|^`", "/a;b", "/[1]", "/:", "/@")
    query = pick("", "", "", "?", "?a=1&b=2", "?a b", "?%", "?é", "?[]", "??", "?a=#")
    fragment = pick("", "", "", "", "#", "#f", "#a#b", "# ")
    sep = pick("://", "://", "://", "://", "://", ":", ":/", ":///", "//", "", ":\\\\")
    result = scheme + sep + user + host + port + path + query + fragment
    r = rng.random()
    if r < 0.05:
        result = pick(" ", "\t", "\u00a0", "\u2003", "\n", "\ufeff") + result + pick("", " ", "\u00a0", "\n")
    elif r < 0.09 and result:
        i = rng.randrange(len(result))
        result = result[:i] + pick(" ", "%", "\\", "\x00", "\x7f", "#", "[", "]", "@", ":", "/", "?", ".", "é", "\u00a0", "\u3002", "\uff0e", "\u00ad", "\u200b") + result[i + pick(0, 1):]
    return result


EVENTS = ["web_app_biometry_request_auth", "web_app_biometry_update_token", "web_app_secure_storage_save_key", "web_app_secure_storage_get_key",
          "web_app_secure_storage_restore_key", "web_app_secure_storage_clear", "web_app_device_storage_save_key", "web_app_device_storage_get_key",
          "web_app_device_storage_clear", "web_app_read_text_from_clipboard", "web_app_invoke_custom_method", "web_app_request_chat", "web_app_request_phone",
          "web_app_request_write_access", "web_app_request_location", "web_app_check_location", "web_app_open_invoice", "web_app_set_emoji_status",
          "web_app_request_emoji_status_access", "web_app_request_file_download", "web_app_send_prepared_message"]
MORE_EVENTS = ["biometry_auth_requested", "secure_storage_failed", "device_storage_x", "clipboard_text_received", "phone_requested", "custom_method_invoked",
               "location_requested", "location_checked", "web_app_check_location", "web_app_open_location_settings", "write_access_requested", "web_app_data_send",
               "web_app_switch_inline_query", "web_app_open_tg_link", "invoice_closed", "web_app_share_to_story", "emoji_status_set", "emoji_status_failed",
               "emoji_status_access_requested", "file_download_requested", "prepared_message_sent", "prepared_message_failed", "web_app_verify_age",
               "requested_chat_sent", "requested_chat_failed", "web_app_ready", "web_app_expand", "theme_changed", "web_app_biometry_", "web_app_biometry", "biometry_",
               "Web_app_data_send", "web_app_data_send ", "web_app_data_send\x00", "", "web_app_secure_storage_\u0301"]
ORIGINS = ["https://a.example", "https://b.example", "https://a.example:443", "HTTPS://A.EXAMPLE", "http://a.example", "null", "", "https://a.example/", "\u00e9", "e\u0301", "a\"b\\c\u2028</script>"]


def event_name():
    return pick(*EVENTS) if rng.random() < 0.6 else pick(*MORE_EVENTS) if rng.random() < 0.9 else text()


def origin():
    return pick(*ORIGINS) if rng.random() < 0.9 else text()


def maybe(make, p=0.12):
    return None if rng.random() < p else make()


def trusted():
    items = [origin() for _ in range(pick(0, 1, 1, 2, 3))]
    return " ".join([str(len(items)), *map(h, items)])


def bits():
    special = pick(0.0, -0.0, 1.0, -1.0, 34.0, 44.5, 0.1, 1 / 3, 1e15, 1e16, 1e21, 1e22, 1e-4, 1e-5, 1e-7, 123456789.125, 2.0 ** 63, -2.0 ** 63, 2.0 ** 64, 2.0 ** 53 + 2,
                   float("inf"), float("-inf"), float("nan"), 5e-324, 1.7976931348623157e308, 10.0, 9.999999999999998, 10.000000000000002, 100.0, 9007199254740993.0)
    r = rng.random()
    raw = struct.pack(">d", special) if r < 0.6 else rng.randbytes(8) if r < 0.8 else struct.pack(">d", round(rng.uniform(-200, 200), pick(0, 1, 2, 14)))
    return raw.hex()


def line(kind):
    t = lambda: h(text())
    if kind in PAYLOAD_KINDS:
        p = h(payload(kind))
        if p == ".":
            p = "."
        if kind == "verifyAge":
            return f"{kind} {p} {pick(0, 1, 16, 18, 21, -1, 2147483647, -2147483648)} {b(rng.random() < 0.9)}"
        if kind == "inline":
            return f"{kind} {p} {h(maybe(lambda: pick('bot', ' bot ', '', ' ', 'é', chr(0x00a0) + 'b', text())))}"
        if kind == "popup":
            return f"{kind} {p} {h(pick('App', '', text()))}"
        if kind == "storage":
            return f"{kind} {pick('device', 'secure')} {pick('save', 'save', 'get', 'clear', 'restore')} {p} {b(rng.random() < 0.85)}"
        if kind == "emoji":
            return f"{kind} {p} {pick(0, 1, -1, 1700000000, 2147483647, 2147480047, 2147480048, -2147483648)}"
        if kind == "reject":
            return f"{kind} {h(event_name())} {p}"
        if kind == "rejectScript":
            return f"{kind} {h(event_name())} {p} {b(rng.random() < 0.2)} {b(rng.random() < 0.8)} {h(maybe(origin))}"
        return f"{kind} {p}"
    if kind == "verifyBot":
        name = text()
        return f"{kind} {h(maybe(lambda: name))} {h(pick(name, name.upper(), name.lower(), ' ' + name + chr(10), text()))}"
    if kind == "tgLink":
        path = pick("/", "") + pick("a", "bot?start=1", "/a", "a b", "a#b", "a\\b", "%", "%zz", "é", "@evil.com", ":80", ".evil.com", "..", "?q=%20", "", text(), url())
        prefix = pick("https://t.me/", "https://t.me", "http://t.me/", "HTTPS://T.Me/", "tg://x/", "https://u@t.me/", "https://t.me:443/", "https://t.me//", "https://t.me/#", "https://t.me/a?b",
                      "https://", "t.me", "", "https://пример.рф/", url(), url())
        return f"{kind} {h(path)} {h(prefix)}"
    if kind in ("fileName", "downloadKind"):
        name = text()
        if rng.random() < 0.3:
            name = text() + pick(".jpg", ".JPG", ".jpeg", ".png", ".gif", ".tif", ".tiff", ".webp", ".heic", ".heif", ".mp4", ".mov", ".m4v", ".webm", ".mkv", ".İ", ".\u212a")
        if rng.random() < 0.04:
            name = pick("a", "é", "👨‍👩‍👧", "e\u0301") * pick(245, 246, 247, 248, 255, 130, 80, 20) + pick("", ".jpg", ".", "." + "x" * 250)
        return f"{kind} {h(name)}"
    if kind == "sendData":
        inner = value() if rng.random() < 0.6 else json_string(text(True))
        data = obj([("data", inner)]) if rng.random() < 0.9 else value()
        raw = data.encode("utf-8", "replace")
        if rng.random() < 0.1:
            raw = damaged(raw).decode("utf-8", "replace").encode()
        return f"{kind} {h(maybe(lambda: raw, 0.03))} {b(rng.random() < 0.9)}"
    if kind == "whitelist":
        bot = pick("-", "0", "1", "-1", "5000000000", "9223372036854775807", "-9223372036854775808", "9007199254740993")
        items = [pick(*NUMBERS, bot if bot != "-" else "1", "true", "false", "\"1\"", "null", "[]") for _ in range(rng.randrange(0, 4))]
        data = "[" + ",".join(items) + "]" if rng.random() < 0.95 else value()
        return f"{kind} {bot} {h(maybe(lambda: data))}"
    if kind == "gesture":
        base = pick(0.0, 100.0, -5.0, 1e9, float("inf"), float("nan"))
        now = base + pick(0.0, -0.0, 1.0, 10.0, -1.0, 10.000000000000002, 9.999999999999998, 11.0, float("nan"))
        return f"{kind} {pick('-', struct.pack('>d', base).hex())} {struct.pack('>d', now).hex() if rng.random() < 0.9 else bits()}"
    if kind in ("media", "originUrl"):
        return f"{kind} {h(url())}"
    if kind == "ipv4":
        return f"{kind} {h(ipv4_text())}"
    if kind == "ipv6":
        return f"{kind} {h(ipv6_text() if rng.random() < 0.97 else text())}"
    if kind in ("sensitive",):
        return f"{kind} {h(event_name())}"
    if kind == "originParts":
        scheme = maybe(lambda: pick(*SCHEMES, "HTTP", "Http"))
        host = maybe(lambda: pick(*HOSTS, "::1", "[::1]", "a:b", "İ.com", "ΑΒΣ"))
        return f"{kind} {h(scheme)} {h(host)} {pick('-', '80', '443', '0', '8080', '-1', '65536')}"
    if kind == "jsString":
        return f"{kind} {t()}"
    if kind == "response":
        return f"{kind} {h(event_name())} {h(maybe(lambda: text()))} {b()} {h(maybe(origin))}"
    if kind == "accepts":
        return f"{kind} {h(event_name())} {b()} {b(rng.random() < 0.85)} {trusted()} {h(maybe(origin))} {h(maybe(origin))}"
    if kind == "permits":
        return f"{kind} {h(event_name())} {b()} {trusted()} {h(maybe(origin))}"
    if kind == "www":
        host = pick("a.com", "www.a.com", "www.www.a.com", "A.com", "WWW.a.com", "b.com", "", "[::1]", "a.com.")

        def side():
            return url() if rng.random() < 0.2 else pick("https", "http", "HTTPS", "ftp") + "://" + pick("", "u@") + pick(host, "www." + host, "a.com") + pick("", ":443", ":80", ":8443", ":")

        return f"{kind} {h(side())} {h(side())}"
    if kind == "proxy":
        return f"{kind} {pick('event', 'login')}"
    if kind == "jsonString":
        return f"{kind} {h(''.join(chr(rng.randrange(0, 0x80)) for _ in range(rng.randrange(0, 12))) if rng.random() < 0.4 else text())}"
    if kind == "theme":
        count = pick(0, 1, 2, 3, 8, 20)
        keys = [pick("bg_color", "text_color", "a", "A", "a1", "a10", "a2", "é", "e\u0301", "\u212b", "\u00c5", "z", "_", "", text()) for _ in range(count)]
        return " ".join([kind, str(count), *(x for key in keys for x in (h(key), h(pick("#ffffff", text()))))])
    if kind in ("safeArea", "contentSafeArea"):
        return f"{kind} {bits()} {bits()} {bits()} {bits()}"
    if kind in ("fullscreen", "writeAccess", "phone"):
        return f"{kind} {b()}"
    if kind == "popupClosed":
        return f"{kind} {h(maybe(text))}"
    if kind == "biometryInfo":
        return f"{kind} {b()} {t()} {b()} {b()} {b()} {h(maybe(text))}"
    if kind in ("biometryUpdated", "fileDownload", "emojiAccess"):
        return f"{kind} {t()}"
    if kind in ("biometryAuth", "clipboard", "restored"):
        return f"{kind} {t()} {h(maybe(text))}"
    if kind in ("saved", "cleared"):
        return f"{kind} {pick('device', 'secure')} {t()}"
    if kind == "received":
        return f"{kind} {pick('device', 'secure')} {t()} {h(maybe(text))} {b()}"
    if kind == "failed":
        return f"{kind} {pick('device', 'secure')} {t()} {pick('UNKNOWN_ERROR', 'QUOTA_EXCEEDED', 'KEY_INVALID', 'VALUE_INVALID', 'STORAGE_NOT_EMPTY', 'RESTORE_UNAVAILABLE', 'RESTORE_CANCELLED')}"
    if kind == "customInvoked":
        result = value() if rng.random() < 0.85 else pick("", " ", "x", "1 2", "[1,]", "\"a\u2028\u2029b\"", "{\"b\":1,\"a\":2,\"A\":3,\"a10\":1,\"a9\":1,\"_\":1,\"é\":1,\"z\":1}", "{}", "[]")
        return f"{kind} {t()} {h(result)}"
    if kind == "customFailed":
        return f"{kind} {t()} {t()}"
    if kind in ("invoiceClosed",):
        return f"{kind} {t()} {t()}"
    if kind == "requestedChat":
        return f"{kind} {t()} {b()}"
    if kind == "preparedFailed":
        return f"{kind} {pick('USER_DECLINED', 'MESSAGE_SEND_FAILED', 'UNKNOWN_ERROR')}"
    if kind == "emojiFailed":
        return f"{kind} {pick('SUGGESTED_EMOJI_INVALID', 'DURATION_INVALID', 'USER_DECLINED', 'SERVER_ERROR', 'UNKNOWN_ERROR')}"
    raise ValueError(kind)


OFTEN = ["media"] * 12 + ["tgLink", "openLink", "originUrl", "ipv6", "www"] * 3 + list(PAYLOAD_KINDS) * 3 + ["sendData", "fileName"] * 3
ALL = [*PAYLOAD_KINDS, "verifyBot", "tgLink", "fileName", "downloadKind", "sendData", "whitelist", "gesture", "media", "ipv4", "ipv6", "sensitive", "originParts",
       "originUrl", "jsString", "response", "accepts", "permits", "www", "proxy", "jsonString", "theme", "safeArea", "contentSafeArea", "fullscreen", "popupClosed",
       "biometryInfo", "biometryUpdated", "biometryAuth", "fileDownload", "writeAccess", "phone", "clipboard", "saved", "received", "restored", "cleared", "failed",
       "customInvoked", "customFailed", "invoiceClosed", "requestedChat", "preparedFailed", "emojiFailed", "emojiAccess"]


def recorded():
    tests = Path("WebAppUI") / "Tests" / "MiniAppSecurityTests"
    found = {}
    for name in ("MiniAppBridgeRulesTests", "MiniAppEventReplyTests", "MiniAppMediaURLPolicyTests", "WebAppSecurityTests"):
        for match in re.finditer(r'(#+)"(.*?)"\1|"((?:[^"\\\n]|\\.)*)"', original(tests / f"{name}.swift").decode()):
            if match[2] is not None:
                found[match[2]] = None
            else:
                literal = re.sub(r"\\u\{([0-9a-fA-F]+)\}", lambda m: chr(int(m[1], 16)), match[3])
                found[re.sub(r"\\(.)", lambda m: {"n": "\n", "t": "\t", "r": "\r", "0": "\0"}.get(m[1], m[1]), literal)] = None
    lines = []
    for literal in found:
        x = h(literal)
        lines += [f"media {x}", f"originUrl {x}", f"ipv4 {x}", f"ipv6 {x}", f"sensitive {x}", f"jsString {x}", f"jsonString {x}", f"fileName {x}", f"downloadKind {x}",
                  f"sendData {x} 1", f"customInvoked {h('r')} {x}", f"tgLink {x} {h('https://t.me/')}", f"tgLink {h('/a')} {x}", f"verifyBot {x} {x}"]
        for kind, keys in PAYLOAD_KINDS.items():
            payloads = [literal] + [json.dumps({**{k: "a" for k in keys}, "req_id": "r", key: literal}) for key in keys]
            for data in payloads:
                p = h(data)
                lines.append({"verifyAge": f"verifyAge {p} 18 1", "inline": f"inline {p} {h('bot')}", "popup": f"popup {p} {h('App')}",
                              "storage": f"storage device save {p} 1", "emoji": f"emoji {p} 0", "reject": f"reject {h('web_app_open_invoice')} {p}",
                              "rejectScript": f"rejectScript {h('web_app_open_invoice')} {p} 0 1 {h('https://a.example')}"}.get(kind, f"{kind} {p}"))
    for event in EVENTS + MORE_EVENTS:
        x = h(event)
        for p in (h('{"req_id":"r","slug":"s"}'), h('{}'), "-"):
            lines += [f"reject {x} {p}", f"rejectScript {x} {p} 0 1 {h('https://a.example')}"]
        lines += [f"sensitive {x}", f"response {x} - 0 {h('https://a.example')}", f"accepts {x} 0 1 0 - -", f"permits {x} 0 0 -"]
    lines += ["proxy event", "proxy login"]
    lines += [f"originUrl {h('https://%00.com/a')}", f"tgLink {h('/a%20[b]?c=%20d%')} {h('https://t.me/')}"]
    letters = [(0xdf, 0xf6), (0xf8, 0x131), (0x134, 0x13e), (0x141, 0x148), (0x14a, 0x17e), (0x3ac, 0x3ce), (0x430, 0x45f), (0x491, 0x491),
               (0x3041, 0x3096), (0x30a1, 0x30fa), (0x30fc, 0x30fe), (0x3400, 0x4dbf), (0x4e00, 0x9fff), (0xac00, 0xd7a3)]
    for first, last in letters:
        for c in map(chr, range(first, last + 1)):
            lines += [f"originUrl {h('https://a' + c + 'b.com')}", f"originUrl {h('https://' + c + '.com')}", f"media {h('https://a' + c + 'b.com')}"]
    for code in range(0, 0x3100):
        c = chr(code)
        lines += [f"jsonString {h(c)}", f"jsString {h(c)}"]
        lines += [f"media {h('https://a' + c + 'b.com/')}", f"openLink {h(json.dumps({'url': c + 'https://a.com/' + c}))}"]
        if sys.platform == "darwin" or not 0x1acf <= code <= 0x1aeb:
            lines.append(f"fileName {h(c + 'a' + c)}")
    return lines


def run(program, lines):
    done = []
    at = 0
    while at < len(lines):
        result = subprocess.run([program], input="".join(line + "\n" for line in lines[at:]), capture_output=True, text=True)
        output = result.stdout.split("\n")[:-1]
        done.extend(output)
        at += len(output)
        if at < len(lines):
            done.append(f"crash {result.returncode} {' '.join(result.stderr.split())[:300]}")
            at += 1
    return done


HOST_KINDS = {"media", "download", "story", "originUrl", "www", "tgLink"}
REFUSALS = {"0", "none", "reject"}


def decoded(word):
    try:
        return bytes.fromhex(word).decode()
    except ValueError:
        return word


def stricter(line_, swift_answer, rust_answer):
    words = line_.split(" ")
    texts = [decoded(word) for word in words[1:]]
    foreign = any(not t.isascii() or "\\u" in t for t in texts)
    return words[0] in HOST_KINDS and foreign and rust_answer in REFUSALS


def read_json(word):
    try:
        return json.loads(decoded(word), parse_float=str, parse_int=str), True
    except ValueError:
        return word, False


def has_foreign_key(node):
    if isinstance(node, dict):
        return any(not k.isascii() or has_foreign_key(v) for k, v in node.items())
    return isinstance(node, list) and any(map(has_foreign_key, node))


def same_value_other_order(swift_answer, rust_answer):
    old, new = swift_answer.split(" "), rust_answer.split(" ")
    if len(old) != len(new):
        return False
    for x, y in zip(old, new):
        if x != y:
            (a, readable), (b, _) = read_json(x), read_json(y)
            if not (readable and a == b and has_foreign_key(a)):
                return False
    return True


swift = build_swift()
rust = None if os.environ.get("SWIFT_ONLY") else build_rust()
lines = recorded()
fixed = len(lines)
lines += [line(kind) for kind in ALL for _ in range(200)]
lines += [line(rng.choice(OFTEN) if rng.random() < 0.7 else rng.choice(ALL)) for _ in range(args.count)]
different = []
apart = {"key order": [], "host refused only by Rust": [], "address read by one side, refused by both": []}
crashed = {"swift": 0, "rust": 0}
kinds = {}
for start in range(0, len(lines), 5000):
    batch = lines[start:start + 5000]
    old = run(swift, batch)
    new = run(rust, batch) if rust else old
    for text_, x, y in zip(batch, old, new):
        name = text_.split(" ", 1)[0]
        count = kinds.setdefault(name, [0, 0, 0])
        count[0] += 1
        count[1] += x != "none"
        if x.startswith("crash"):
            crashed["swift"] += 1
        if y.startswith("crash"):
            crashed["rust"] += 1
        if x != y and same_value_other_order(x, y):
            apart["key order"].append((text_, x, y))
        elif x != y and stricter(text_, x, y):
            apart["host refused only by Rust"].append((text_, x, y))
        elif name == "www" and {x, y} == {"0", "none"}:
            apart["address read by one side, refused by both"].append((text_, x, y))
        elif x != y:
            count[2] += 1
            different.append((text_, x, y))
(out / "differences.txt").write_text("".join(f"{t}\nswift {x}\nrust  {y}\n\n" for t, x, y in sorted(different, key=lambda d: len(d[0]))))
(out / "swift-crashes.txt").write_text("")
for name, found in apart.items():
    (out / f"{name.replace(' ', '-')}.txt").write_text("".join(f"{t}\nswift {x}\nrust  {y}\n\n" for t, x, y in sorted(found, key=lambda d: len(d[0]))))
    print(f"counted apart, {name}: {len(found)}")
for name, (total, answered, wrong) in sorted(kinds.items()):
    print(f"{name}: {total} inputs, {answered} with an answer, {wrong} differences")
print(f"seed {args.seed}: {len(lines)} inputs ({fixed} fixed), crashed Swift {crashed['swift']}, crashed Rust {crashed['rust']}, {len(different)} differences")


def one_long_key_among_many(length, keys):
    pairs = {"z" * length: 1, **{f"a{i}": 1 for i in range(keys)}}
    data = h(json.dumps({"req_id": "1", "method": "m", "params": pairs, "data": pairs}))
    return [f"custom {data}", f"sendData {data} 1", f"encodeObject {data}", f"customInvoked {h('1')} {h(json.dumps(pairs))}"]


for text_ in one_long_key_among_many(500_000, 4000):
    taken, answers = [], []
    for program in (swift, rust or swift):
        start = time.monotonic()
        answers.append(run(program, [text_]))
        taken.append(time.monotonic() - start)
    wrong = answers[0] != answers[1]
    different += [(text_, "", "")] if wrong else []
    print(f"one very long key among many, {text_.split(' ')[0]}: Swift {taken[0]:.3f} s, Rust {taken[1]:.3f} s, {int(wrong)} differences")
sys.exit(1 if different or crashed["rust"] else 0)
