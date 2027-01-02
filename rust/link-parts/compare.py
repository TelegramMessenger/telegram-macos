#!/usr/bin/env python3
"""The Swift parser that reads the start of a link beside the one that leaves it to the crate: compare.py OUT LIBRARY_DIR [--old DIR] [--count N] [--seed N] [--jobs N]"""
import argparse
import random
import subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

BASE = "7701567eb5"
parser = argparse.ArgumentParser()
parser.add_argument("out", type=Path)
parser.add_argument("library", type=Path)
parser.add_argument("--old", type=Path, help="the sources of the base commit, for a tree without git")
parser.add_argument("--count", type=int, default=400_000)
parser.add_argument("--seed", type=int, default=1)
parser.add_argument("--jobs", type=int, default=4)
args = parser.parse_args()
if args.jobs <= 0 or args.count < args.jobs:
    parser.error("--jobs must be positive and --count must be at least --jobs")
packages = Path(__file__).resolve().parents[2] / "packages"
links = packages / "TelegramLinks/Sources/TelegramLinks"
header = packages / "TelegramRust/Sources/CTelegramRust"
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)

STUBS = r"""
import Foundation
extension String {
    var nsstring: NSString { self as NSString }
    var length: Int { nsstring.length }
}
public enum EnginePeer {
    public struct Id: Hashable {
        public typealias Namespace = Int
        public struct Id: Hashable {
            let value: Int64
            public static func _internalFromInt64Value(_ value: Int64) -> Id { Id(value: value) }
            public func _internalGetInt64Value() -> Int64 { value }
        }
        let namespace: Int, id: Id
    }
}
public enum EngineMessage { public struct Id: Hashable { let value: Int32 } }
enum Namespaces { enum Peer { static let CloudUser = 0, CloudGroup = 1 } }
public struct WallpaperSettings {
    var blur = false, motion = false, colors: [UInt32] = [], intensity: Int32? = nil, rotation: Int32? = nil
}
public struct ProxyServerSettings {
    enum Connection { case mtp(secret: Data), socks5(username: String?, password: String?) }
    let host: String, port: Int32, connection: Connection
}
struct MTProxySecret {
    let text: String
    static func parse(_ text: String) -> MTProxySecret? { text.isEmpty ? nil : MTProxySecret(text: text) }
    func serialize() -> Data { Data(text.utf8) }
}
func parseWebProxySettingsLink(_ link: String) -> ProxyServerSettings? { nil }
"""

DRIVER = r"""
func hex(_ bytes: some Sequence<UInt8>) -> String { bytes.map { String($0, radix: 16) }.joined(separator: ",") }

func read(_ word: Substring) -> String {
    var bytes: [UInt8] = [], digits = word.utf8.makeIterator()
    while let high = digits.next(), let low = digits.next() {
        bytes.append(UInt8(String(decoding: [high, low], as: UTF8.self), radix: 16)!)
    }
    return String(decoding: bytes, as: UTF8.self)
}

func sorted(_ values: [String: String]) -> String { values.map { "\($0.debugDescription):\($1.debugDescription)" }.sorted().joined(separator: ",") }

func shown(_ link: ParsedInAppLink) -> String {
    switch link {
    case let .giftMarket(link, parameters): return "giftMarket \(link) \(sorted(parameters))"
    case let .requestSecureId(_, value): return "\(link) \(hex(value.nonce))"
    case let .socks(_, settings):
        if case let .mtp(secret) = settings.connection { return "\(link) \(hex(secret))" }
    case let .followResolvedName(_, _, _, _, .pollOption(option)?): return "\(link) \(hex(option))"
    default: break
    }
    return "\(link)"
}

while let line = readLine() {
    let words = line.split(separator: " "), bits = Int(words[1])!
    let has = { (bit: Int) in bits >> bit & 1 == 1 }
    let link = read(words[0])
    let options = InAppLinkParsingOptions(
        peerId: has(0) ? EnginePeer.Id(namespace: 0, id: ._internalFromInt64Value(7)) : nil, messageId: has(1) ? EngineMessage.Id(value: 9) : nil,
        urlAuthDomains: has(2) ? ["example.com", "t.me"] : [], hasContext: has(3), hasOpenInfo: has(4), hasHashtag: has(5), hasCommand: has(6),
        hasApplyProxy: has(7), confirm: has(8))
    let plain = urlVars(with: link)
    let answers = [shown(parseInAppLink(link as NSString, options: options)), sorted(plain.0), "\(plain.1.sorted())", "\(proxySettings(from: link))"]
    print(answers.joined(separator: " | ").unicodeScalars.map { $0.value < 32 || $0.value == 0x7F ? "\\\($0.value)" : String($0) }.joined())
}
"""

OLD_NAMES = ["BotInviteLink", "ContactTokenLink"]
NAMES = ["InAppSettingsSection", "LinkFields", "LinkParsing", "ParsedInAppLink", "TelegramHosts", "URLHelpers", "WallpaperLink"]


def source(name, is_old):
    if not is_old:
        return (links / f"{name}.swift").read_text()
    if args.old:
        return (args.old / f"{name}.swift").read_text()
    path = (links / f"{name}.swift").relative_to(packages.parent)
    return subprocess.check_output(["git", "show", f"{BASE}:{path}"], cwd=packages.parent, text=True)


def build(name):
    is_old = name == "old"
    folder = out / name
    folder.mkdir(exist_ok=True)
    texts = {word: source(word, is_old) for word in NAMES + OLD_NAMES * is_old}
    texts["URLHelpers"] = texts["URLHelpers"].split("public func instantViewPage")[0]
    texts["HexColorLiteral"] = (packages / "Strings/Sources/ColorLiterals/HexColorLiteral.swift").read_text()
    texts["Stubs"] = STUBS
    texts["main"] = "import Foundation\n" + DRIVER
    texts["TelegramRust"] = (packages / "TelegramRust/Sources/TelegramRust/TelegramRust.swift").read_text()
    dropped = [f"import {word}\n" for word in ("SwiftSignalKit", "TelegramCore", "NetworkPrimitives", "Strings", "TelegramRust")]
    for word, text in texts.items():
        for line in dropped:
            text = text.replace(line, "")
        (folder / f"{word}.swift").write_text(text)
    command = ["swiftc", "-O", "-swift-version", "5", "-module-name", "Links", "-o", out / f"{name}.run", *(folder / f"{word}.swift" for word in texts)]
    library = args.library.resolve()
    command += ["-I", header, f"-L{library}", "-ltelegram_rust", "-Xlinker", "-rpath", "-Xlinker", library]
    subprocess.run(command, check=True)


SCHEMES = ["https://", "http://", "", "", "//", "HTTPS://", "Http://", "ftp://", "tonsite://"]
HOSTS = ["t.me/"] * 8 + ["telegram.me/", "telegram.dog/", "T.me/", "TELEGRAM.ME/", "www.t.me/", "durov.t.me/", "durov.t.me", "пример.t.me/", "xn--e1afmkfd.t.me/", "example.com/", "例え.jp/", "t.me", "t.me?", "foundation.ton/"]
WEB = """addtheme invoice addlist giftcode m nft call auction addstyle joinchat addstickers addemoji setlanguage login bg newbot confirmphone socks proxy boost
share share/url msg/url msg c c s iv sendgrams sendgrams/stake SendGrams/Stake/ durov durov durov channel +79991234567 +hash %20hash + $slug $ passport telegrampassport contact folder a""".split()
SCHEME = """resolve resolve resolve resolve msg_url join addstickers addemoji confirmphone socks proxy webproxy passport setlanguage bg privatepost settings
settings/theme settings/edit/username premium_offer restore_purchases premium_multigift stars ton grams boost stars_topup oauth newbot sendgrams sendgrams/stake
addtheme invoice addlist giftcode message nft call stargift_auction addstyle user openmessage companion agent dictator gifts login login/123 loginx resolvex
bgx proxyx sockets unknown transfer contact passportx msg_urlx tonx starsx""".split()
SEGMENTS = """1 12 123 0 -1 +5 2147483647 2147483648 99999999999999999999 a c s profile durov en ru hash stake 007 ff00ff ff00ff~00ff00~112233~445566
ff00ff-00ff00 aabbccdd #aabbcc abcdefghijklmnopqrstuvwxyzABCDEF abcdefghijklmnopqrstuvwxy~z 1337 ١٢٣ １２ имя 名前 🙂 app my_app %D0%BF %zz %E0%A4%A""".split() + ["", "", ""]
KEYS = """domain username phone text url invite set hash server port user pass secret scope public_key bot_id payload nonce callback_url lang slug bg_color color gradient rotation intensity mode
channel post comment thread topic t option story start startgroup startchannel startapp startattach attach choose admin appname album collection voicechat videochat livestream
profile direct boost free ref balance purpose token manager name code to amount id user_id chat_id message_id c Domain TEXT Start StartApp Boost Profile OPTION İd K""".split()
VALUES = """1 2 42 0 -3 +7 007 2147483647 2147483648 -2147483649 4503599627370495 4503599627370496 9999999999999999 10000000000000000 1h2m3s 90 1:30 1:300 90s 2m 1h 5x 3s2m ١ 12١
durov telegrampassport oauth addtheme iv @durov %40durov users+bots users++channels+ a+b %2B a%20b a%3Db%2520c %zz % %2 %FF %EF%BB%BFx MA== MQ MQ= _-_- AA=A ==== = MTIz-_ 0J8
ff00ff ff00ff~00ff00~112233 00ff00-ff00ff aabbccdd 45 90 91 360 80 blur blur+motion motion tg://passport https://example.com/a?b=c example.com {"d":1} %7B%22d%22%3A1%7D
1.5 0.000000001 9223372036.854775807 9223372036.854775808 .5 5. 1.0000000001 1.2.3 EQBvW8Z5huBkMJYdnfAEM5JqTNkuWX3diqYENkWsIL0XggGG 0:83dfd552e63729b472fcbcc8c45ebcc6691702558b68ec7527e1ba403a0f31a8
443 proxy.example.com ee00112233 привет 名前 🙂 é e\u0301 text name order_1 +79991234567 ++7999 79991234567""".replace("\\u0301", "\u0301").split() + ["", "", " ", " x "]
MARKS = ["\u0301", "\u200d", "\ufeff", "\u0600", "\U000110bd", "\u20e3", "\ufe0f", "\u0338", "\u200b", "\u2028", "\0", "\r\n", "\n", " ", "%", "%%", "%C3", "%0A", "%EF%BB%BF", "\u0130", "\u212a", "\u037e", "ß", "Σ", "\u0e33", "\u1100\u1161", "\U0001f1fa\U0001f1e6", "🙂", "#", "?", "&", "=", "/", "+", "-", "_", "~", "@", "$", ":", "://", ".", "tg://", "t.me/", "\u05d0", "\u202e"]


def query(dice):
    parts = []
    for _ in range(dice.choice([0, 1, 1, 2, 2, 3, 4, 6])):
        key = dice.choice(KEYS)
        parts.append(key if dice.random() < 0.2 else key + "=" + dice.choice(VALUES))
    return dice.choice(["?", "?", "?", "?", "?", "&", "/?", "??"]) + "&".join(parts) if parts else dice.choice(["", "", "?", "/"])


def valid(dice):
    pick = dice.choice
    at = lambda: pick(["", "", "", "", "u@", "u:p@", ":p@"])
    port = lambda: pick(["", "", "", "", ":80", ":"])
    host = lambda: pick(["t.me", "T.me", "telegram.me", "Telegram.DOG", "www.t.me", "WWW.T.ME", "durov.t.me", "Web.t.me", "a.b.t.me", "t.me.", "x.t.me", "пример.T.me", "example.com"])
    scheme = lambda: pick(["https://", "http://", "HTTPS://", "", "//", "tg://", "tonsite://", "tg:", "ftp://", "İ://", "a://", "x+1:"])
    name = lambda: pick(["durov_bot", "A" * 32, "A" * 33, "", "bad-name", "имя", "a%5Fb", "a/b", "a/", "XXXX:YYY", "XX%2FYY", "%zz", "a b", "e\u0301", "\u0301"])
    if dice.random() < 0.3:
        return pick([
            lambda: f"{pick(['tg://', 'TG://', 'tg:', 'Tg:/'])}{at()}{pick(['botinvite', 'BotInvite', 'contact', 'CONTACT'])}{port()}{pick(['', '', '', '/', '/x'])}?{pick(['username', 'token', 'Token', 'username=x&username'])}={name()}{pick(['', '&free=', '&free=AB%2B', '&free', '&free&free=x', '&token=2', '&username=z', '&username', '#f'])}",
            lambda: f"{scheme()}{at()}{host()}{port()}/{pick(['botinvite', 'botinvite/', 'contact/', 'contact', 'Contact/', 'botinvitex/', '/contact/'])}{name()}{pick(['', '?', '/'])}{pick(['', '', '?free=AB', '?free=', '?free', '?free=%zz', '&free=1', '#x', '?username=a'])}",
            lambda: f"{scheme()}{at()}{host()}{port()}{pick(['', '/', '/?', '?', '#', '//'])}{pick(['', name(), 'start=1', 'boost', '12', 'a?start=x'])}",
        ])()
    return pick([
        lambda: f"tg://proxy?server=a.b&port={pick(VALUES)}&secret={pick(VALUES)}", lambda: f"https://t.me/{pick(['proxy', 'socks', 'proxy/', 'socks/'])}?server={pick(VALUES)}&port=443&user={pick(VALUES)}&pass={pick(VALUES)}&secret=ee",
        lambda: f"tg://passport?bot_id=12&scope={pick(VALUES)}&public_key={pick(VALUES)}&callback_url={pick(VALUES)}&nonce={pick(VALUES)}&payload={pick(VALUES)}",
        lambda: f"tg://resolve?domain=telegrampassport&bot_id=12&scope={pick(VALUES)}&public_key=k&payload={pick(VALUES)}",
        lambda: f"tg://openmessage?{pick(['user_id', 'chat_id'])}={pick(VALUES)}&message_id={pick(VALUES)}", lambda: f"tg://user?id={pick(VALUES)}",
        lambda: f"https://t.me/c/{pick(SEGMENTS)}/{pick(SEGMENTS)}/{pick(SEGMENTS)}{query(dice)}", lambda: f"https://t.me/durov/{pick(SEGMENTS)}{query(dice)}",
        lambda: f"https://t.me/durov/{pick(SEGMENTS)}/{pick(SEGMENTS)}{query(dice)}", lambda: f"tg://bg?slug={pick(VALUES)}&{pick(KEYS)}={pick(VALUES)}&bg_color={pick(VALUES)}&rotation={pick(VALUES)}",
        lambda: f"tg://bg?{pick(['gradient', 'color', 'bg_color'])}={pick(VALUES)}&rotation={pick(VALUES)}", lambda: f"https://t.me/bg/{pick(SEGMENTS)}?bg_color={pick(VALUES)}&mode={pick(VALUES)}&intensity={pick(VALUES)}&rotation={pick(VALUES)}",
        lambda: f"tg://sendgrams?to={pick(VALUES)}&amount={pick(VALUES)}", lambda: f"https://t.me/sendgrams?to={pick(VALUES)}&amount={pick(VALUES)}",
        lambda: f"tg://stars_topup?balance={pick(VALUES)}&purpose={pick(VALUES)}", lambda: f"tg://confirmphone?phone={pick(VALUES)}&hash={pick(VALUES)}", lambda: f"https://t.me/confirmphone?phone={pick(VALUES)}&hash={pick(VALUES)}",
        lambda: f"tg://privatepost?channel=12&post={pick(VALUES)}&{pick(KEYS)}={pick(VALUES)}", lambda: f"tg://newbot?manager={pick(VALUES)}&username={pick(VALUES)}&name={pick(VALUES)}",
        lambda: f"tg://resolve?phone={pick(VALUES)}&{pick(KEYS)}={pick(VALUES)}", lambda: f"tg://resolve?domain={pick(VALUES)}&post={pick(VALUES)}&option={pick(VALUES)}&t={pick(VALUES)}&topic={pick(VALUES)}",
    ])()


def link(dice):
    kind = dice.random()
    if kind < 0.3:
        text = valid(dice)
    elif kind < 0.6:
        text = dice.choice(["tg://", "tg://", "tg://", "tg:", "TG://", "telegram://"]) + dice.choice(SCHEME) + query(dice)
    elif kind < 0.97:
        path = [dice.choice(WEB)] + [dice.choice(SEGMENTS) for _ in range(dice.choice([0, 0, 0, 1, 1, 1, 2, 2, 3]))]
        text = dice.choice(SCHEMES) + dice.choice(HOSTS) + "/".join(path) + query(dice)
    else:
        text = dice.choice(["@durov", "/start", "#tag", "$usd", "example.com", "file:///a", "ton://transfer/abc?amount=5&text=x", "mailto:a@b.c", "", "привет", "https://例え.jp/パス"])
    if dice.random() < 0.1:
        text += "#" + dice.choice(VALUES)
    for _ in range(dice.choice([0, 0, 0, 0, 0, 1, 1, 2, 5])):
        at = dice.randrange(len(text) + 1)
        text = text[:at] + dice.choice(MARKS) + text[at + dice.choice([0, 0, 1]):]
    if dice.random() < 0.002:
        text += dice.choice(["a", "&a=b", "/x", "%D0%BF", "%", "🙂", "+", "=", "?"]) * dice.randrange(1_000, 8_000)
    return text


def part(job):
    dice = random.Random(args.seed * 1_000 + job)
    lines = [(link(dice), dice.choice([0x1FF, 0x1FF, 0x1F8, dice.randrange(512)])) for _ in range(args.count // args.jobs)]
    data = "".join(f"{text.encode().hex() or '-'} {bits}\n" for text, bits in lines).replace("- ", "20 ").encode()
    with ThreadPoolExecutor(2) as pool:
        old, new = pool.map(lambda name: subprocess.run([out / f"{name}.run"], input=data, stdout=subprocess.PIPE, check=True).stdout.decode().split("\n"), ("old", "new"))
    if len(old) != len(lines) + 1 or len(new) != len(lines) + 1 or old[-1] or new[-1]:
        raise SystemExit(f"expected {len(lines)} newline-terminated replies per driver, got {len(old) - 1} and {len(new) - 1}")
    kinds = {}
    for answer in old[:-1]:
        kind = answer.split("(")[0].split(" ")[0]
        kinds[kind] = kinds.get(kind, 0) + 1
    return [(text, bits, before, after) for (text, bits), before, after in zip(lines, old, new) if before != after], kinds


with ThreadPoolExecutor(2) as pool:
    list(pool.map(build, ("old", "new")))
with ThreadPoolExecutor(args.jobs) as pool:
    results = list(pool.map(part, range(args.jobs)))
different = [entry for found, _ in results for entry in found]
kinds = {}
for _, found in results:
    for kind, count in found.items():
        kinds[kind] = kinds.get(kind, 0) + count
print(dict(sorted(kinds.items(), key=lambda entry: -entry[1])))
for text, bits, before, after in sorted(different, key=lambda entry: len(entry[0]))[:12]:
    print(ascii(text)[:300], bits, "\n  old", before[:400], "\n  new", after[:400])
print(f"{args.count // args.jobs * args.jobs} links, {len(different)} differences")
raise SystemExit(bool(different))
