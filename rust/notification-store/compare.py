import argparse
import random
import subprocess
import tempfile
from pathlib import Path

here = Path(__file__).resolve().parent
before_the_switch = "d7e134111a:packages/PlatformServices/Sources/"


def source(name):
    text = subprocess.check_output(["git", "show", before_the_switch + name + ".swift"], cwd=here, text=True)
    return text.replace("import PlatformServices", "")


types = source("PlatformServices/PlatformNotifications").split("public protocol PlatformNotificationsDelegate")[0]
keys = source("PlatformServices/DesktopNotifications").split("open class DesktopNotifications: PlatformNotifications {")[1]
keys = keys.split("package static func writePicture")[0]
store = source("PlatformLinux/DesktopNotificationStore")
store = store[:store.index("    private static let pictures")] + """
    private struct Picture {
        let file: URL
        init?(_ image: PlatformImage) { return nil }
    }
""" + store[store.index("    private struct Record"):]
store = store.replace("_ = Self.pictures", "")
swift = "\n".join([types, "public struct PlatformImage {}", "class DesktopNotifications {", keys, "}",
                   source("PlatformLinux/DesktopNotificationCall"), store])
driver = r"""
let strings = ["","  \t\r\n","ab\0cd <1>&","👩‍💻🇵🇱","أهلا\r\nשלום","e\u{301}","é"," \u{301}\u{a0}",
               "/tmp/ping","C:\\Music","/a\0b","default","\u{2003}\u{a0}","\\file"," <a> & b","Hi"]
let digits = Array("0123456789abcdef".utf8)
func hex(_ s:String) -> String {
    var bytes = [UInt8]()
    for b in s.utf8 { bytes += [digits[Int(b >> 4)],digits[Int(b & 15)]] }
    return String(decoding: bytes, as: UTF8.self)
}
func list(_ ts:[UInt64]) -> String { ts.map(String.init).joined(separator:",") }
func ticket(_ n:PlatformDeliveredNotification) -> UInt64 { n.userInfo["t"] as! UInt64 }
func make(_ flags:Int, _ n:Int, _ key:Int, _ ticket:UInt64) -> (PlatformNotificationRequest,DesktopNotificationCall) {
    func get(_ i:Int) -> String { strings[(n >> (4*i)) & 15] }
    let names = ["actions","body","body-markup","inline-reply","sound","inhibitions"]
    let caps = DesktopNotificationCapabilities(names.indices.filter { flags & (1 << $0) != 0 }.map { names[$0] })
    var info:[String:Any] = ["t":ticket]
    if key >= 2 { info["accountId"] = Int64(key/2) }
    let request = PlatformNotificationRequest(identifier:String(key%2),title:get(0),subtitle:flags & 64 == 0 ? nil:get(1),
        body:get(2),soundName:flags & 128 == 0 ? nil:get(3),userInfo:info,dismissButtonTitle:flags & 256 == 0 ? nil:get(4))
    let reply = PlatformNotificationReplyAction(identifier:"r",title:get(5),buttonTitle:get(7),placeholder:get(6))
    return (request, DesktopNotificationCall(request,reply:flags & 512 == 0 ? nil:reply,capabilities:caps))
}
func payload(_ c:DesktopNotificationCall) -> String {
    var out = hex(c.summary) + ":" + hex(c.body)
    for i in stride(from:0,to:c.actions.count,by:2) { out += "+" + c.actions[i] + ":" + hex(c.actions[i+1]) }
    for k in c.hints.keys.sorted() {
        out += "/" + k + ":"
        switch c.hints[k]! { case .flag(let b): out += String(b); case .string(let s): out += hex(s) }
    }
    return out
}
func answer(_ line:String) -> String {
    var store = DesktopNotificationStore(), out = ""
    var t:UInt64 = 0
    func append(_ u:DesktopNotificationStore.Update) {
        for c in u.commands {
            switch c {
            case let .notify(t,r,_): out += "n\(t):\(r)"
            case let .close(id): out += "c\(id)"
            }
        }
        for event in u.events {
            switch event {
            case .delivered(let n): out += "d\(ticket(n))"
            case .response(let n, .opened): out += "o\(ticket(n))"
            case .response(let n, .dismissedWithButton): out += "x\(ticket(n))"
            case .response(let n, .replied(let s)): out += "r\(ticket(n)):" + hex(s)
            }
        }
        if !u.supersededTickets.isEmpty { out += "s" + list(u.supersededTickets.sorted()) }
    }
    for op in line.split(separator:" ") {
        let v = op.dropFirst().split(separator:",")
        let a = Int(v[0])!, b = Int(v[1])!
        switch op.first! {
        case "t": return payload(make(a,b,0,0).1)
        case "p":
            t += 1
            let (request,call) = make(b,0,a,t)
            append(store.post(request,call:call))
        case "a": append(store.acknowledge(ticket:UInt64(a),id:UInt32(b)))
        case "f": append(store.fail(ticket:UInt64(a)))
        case "o": append(store.invoked(id:UInt32(a),action:["default","dismiss","inline-reply","unknown"][b]))
        case "r": append(store.replied(id:UInt32(a),text:b < 16 ? strings[b]:String(repeating:"a",count:16384+b-16)))
        case "c": store.closed(id:UInt32(a))
        case "l": out += "l" + list(store.serverLost())
        case "m": out += "m" + list(store.removePending(identifiers:[String(a),String(b)]))
        case "d": append(store.removeDelivered(identifiers:[String(a),String(b)]))
        default:
            let k = store.cancelPending(identifiers:[String(a),String(b)])
            out += "k" + list(k.tickets)
            for t in k.banners.keys.sorted() { out += "b\(t):\(k.banners[t]!)" }
        }
        out += "[" + list(store.pending.map(ticket)) + ";" + list(store.delivered.map(ticket)) + "]"
    }
    return out
}
while let line = readLine() { print(answer(line)) }
"""


def cases(count):
    rng = random.Random(4493)
    pick = rng.randrange
    for i in range(count):
        if i in (400, 401):
            yield f"p0,1023 r1,{16 + i - 400} a1,1"
        elif i == 402:
            yield "p0,1023 " + " ".join(f"o{j},0" for j in range(1, 66)) + " a1,65"
        elif i == 403:
            yield " ".join(f"p{j},1" for j in range(1024)) + " l0,0"
        elif i % 4 == 0:
            yield f"t{pick(1024)},{pick(1 << 32)}"
        else:
            keys, sequence = [], []
            for _ in range(pick(3, 17)):
                op = rng.choice("pppppppaaaaaafocorrkmdl") if keys else "p"
                ticket = pick(len(keys)) if keys else 0
                key = keys[ticket] if keys else 0
                banner = key * 4 + rng.choice([1, 1, 1, 2, 3])
                if op == "p":
                    key = key if pick(2) else pick(6)
                    keys.append(key)
                    a, b = key, rng.choice([1023, 1, pick(1024)])
                elif op in "af":
                    a, b = ticket + 1, banner if pick(10) else 0
                elif op in "kmd":
                    a, b = key % 2, pick(2)
                elif op == "l":
                    a, b = 0, 0
                else:
                    a, b = banner if pick(10) else 0, pick(16 if op == "r" else 4)
                sequence.append(f"{op}{a},{b}")
            yield " ".join(sequence)


parser = argparse.ArgumentParser()
parser.add_argument("--cases", type=int, default=200000)
parser.add_argument("--record", action="store_true")
args = parser.parse_args()
with tempfile.TemporaryDirectory() as folder:
    tmp = Path(folder)
    (tmp / "main.swift").write_text(swift + driver)
    subprocess.run(["swiftc", "-package-name", "Notifications", "-O", "main.swift", "-o", "oracle"], cwd=tmp, check=True)
    with (tmp / "input").open("w") as inputs:
        for case in cases(args.cases):
            print(case, file=inputs)
    for name, cmd in [("swift", [str(tmp / "oracle")]),
                      ("rust", ["cargo", "run", "--release", "--quiet", "--locked", "--example", "compare"])]:
        with (tmp / "input").open() as inputs, (tmp / name).open("w") as out:
            subprocess.run(cmd, stdin=inputs, stdout=out, cwd=here, check=True)
    differences = count = 0
    records = []
    with (tmp / "input").open() as inputs, (tmp / "swift").open() as expected, (tmp / "rust").open() as actual:
        for case, left, right in zip(inputs, expected, actual, strict=True):
            count += 1
            if count <= 400:
                records.append(case.strip() + " => " + left)
            if left != right:
                differences += 1
                if differences <= 3:
                    print(case[:500], left[:500], right[:500])
    print(f"{count} cases, {differences} differences")
    if differences or count != args.cases:
        raise SystemExit(1)
    if args.record and count >= 400:
        (here / "tests/swift.txt").write_text("".join(records))
