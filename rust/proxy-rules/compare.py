import argparse
import random
import subprocess
import sys
from pathlib import Path

crate = Path(__file__).resolve().parent
services = "abe8be161dc45d21a405f7cf8e652b3e75714224:packages/PlatformServices/Sources/"

driver = r"""
extension SystemProxyTarget {
    init(made scheme: String, _ host: String, _ port: UInt16?) {
        self.scheme = scheme
        self.host = host
        self.port = port
    }
}

func text(_ hex: Substring) -> String {
    let digits = Array(hex.utf8)
    let value = { (digit: UInt8) -> UInt8 in digit < 58 ? digit - 48 : digit - 87 }
    let bytes = stride(from: 0, to: digits.count - 1, by: 2).map { value(digits[$0]) << 4 | value(digits[$0 + 1]) }
    return String(decoding: bytes, as: UTF8.self)
}

func hex<B: Sequence>(_ bytes: B) -> String where B.Element == UInt8 {
    let digits = Array("0123456789abcdef".utf8)
    return String(decoding: bytes.flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 15)]] }, as: UTF8.self)
}

func described(_ endpoint: SystemProxyEndpoint?) -> String {
    endpoint.map { "\(hex($0.host.utf8)) \($0.port)" } ?? "-"
}

func work(_ line: String) -> () -> String {
    let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
    switch fields[0] {
    case "b":
        let target = SystemProxyTarget(made: text(fields[1]), text(fields[2]), UInt16(fields[3]))
        let list = text(fields[5]), style: SystemProxyBypass.Style = fields[4] == "w" ? .windows : .environment
        return { String(SystemProxyBypass.matches(target, list: list, style: style)) }
    case "p":
        let scheme = text(fields[1]), raw = text(fields[2])
        return {
            switch Windows.parseProxyString(raw, scheme: scheme) {
            case .direct: return "direct"
            case .unavailable: return "unavailable"
            case let .socks5(endpoint): return "socks " + described(endpoint)
            case let .http(endpoint): return "http " + described(endpoint)
            }
        }
    case "e":
        let value = text(fields[3]), needs = fields[2] == "1", isHTTP = fields[1] == "h"
        return {
            let endpoint = isHTTP ? SystemProxyEndpoint(http: value, needsScheme: needs) : SystemProxyEndpoint(socks: value, needsScheme: needs)
            return described(endpoint) + " " + hex(SystemProxyEndpoint.strippingUserInfo(value).utf8)
        }
    default:
        let value = text(fields[1])
        return {
            let bytes = IPAddressText.bytes(value).map { hex($0) } ?? "-"
            let network = IPAddressText.cidr(value).map { "\(hex($0.0)) \($0.1)" } ?? "-"
            return bytes + " " + network
        }
    }
}

var lines: [String] = []
while let line = readLine() { lines.append(line) }
if CommandLine.arguments.count > 1 {
    var sink = 0
    for line in lines {
        let answer = work(line)
        var best = Double.greatestFiniteMagnitude
        for _ in 0 ..< 7 {
            let start = DispatchTime.now().uptimeNanoseconds
            for _ in 0 ..< 200 { sink &+= answer().utf8.count }
            best = min(best, Double(DispatchTime.now().uptimeNanoseconds - start) / 200_000)
        }
        print(String(format: "%.2f", best))
    }
    if sink == 1 { print(sink) }
} else {
    for line in lines { print(work(line)()) }
}
"""


def source(path):
    return subprocess.check_output(["git", "show", services + path], cwd=crate, encoding="utf-8")


def swift_source():
    proxy = source("PlatformServices/SystemProxy.swift")
    bypass = source("PlatformServices/SystemProxyBypass.swift")
    windows = source("PlatformWindows/WindowsSystemProxy.swift")
    parse = windows[windows.index("    public static func parseProxyString") : windows.index("    private static func makeSystemHost")]
    return "\n".join([
        proxy[: proxy.index("public protocol PlatformSystemProxy")],
        bypass.replace("import Foundation\n", ""),
        "enum Windows {\n" + parse + "}\n",
        driver,
    ])


def run(program, lines, *arguments):
    data = "".join(line + "\n" for line in lines).encode()
    return subprocess.run([str(program), *arguments], input=data, check=True, stdout=subprocess.PIPE).stdout.decode().splitlines()


def build(out):
    source = out / "main.swift"
    source.write_text(swift_source(), encoding="utf-8")
    swift = out / "reference"
    subprocess.run(["swiftc", "-O", "-swift-version", "5", "-package-name", "reference", str(source), "-o", str(swift)], check=True)
    subprocess.run(["cargo", "build", "-q", "--release", "--example", "compare_proxy", "--target-dir", str(out / "target")], cwd=crate, check=True)
    return swift, out / "target/release/examples/compare_proxy"


def h(value):
    return value.encode().hex()


hosts = ["localhost", "example.com", "a.Example.COM", "example.com.", "127.0.0.1", "10.1.2.3", "192.168.001.1", "::1",
         "fe80::1", "2001:db8::2:1", "::ffff:10.0.0.1", "intranet", "sub.corp.example", "xexample.com", "0.0.0.0", "1.2.3"]
pieces = ["example.com", ".example.com", "*.example.com", "*", "?", "<local>", "<LOCAL>", "localhost", "127.0.0.1", "10.0.0.0/8",
          "192.168.0.0/16", "::1", "[::1]", "[::1]:443", "2001:db8::/32", "::", ":::", "fe80::1", "http://", "https://",
          "socks://", "socks5://", "socks5h://", "socks4://", "ftp://", "://", "user@", "a:b@", "proxy", "proxy.local",
          ":80", ":443", ":0", ":65535", ":65536", ":8080", "/", "/8", "/33", "/129", "/x", ".", "..", "[", "]", "=",
          "http=", "https=", "socks=", "ftp=", "DIRECT", "direct", "PROXY ", "SOCKS ", "SOCKS5 ", "SOCKS4 ", "HTTPS ",
          "HTTP ", ",", ";", " ", "\t", "\n", "\r\n", "\x0b", "\x0c", "\x1c", "\x00", "\x7f", "#", "?q", "%", "-", "_",
          "0", "1", "10", "255", "256", "01", "+1", "a", "F", "g", "ffff", "10000", ".0", ":", "::", "1.2.3.4"]


def mixed(random_, most):
    value = "".join(random_.choice(pieces) for _ in range(random_.randrange(most)))
    if value and random_.random() < 0.15:
        at = random_.randrange(len(value))
        value = value[:at] + chr(random_.randrange(128)) + value[at + 1 :]
    return value


def address(random_):
    groups = [random_.choice(["", "0", "1", "ab", "FFFF", "10000", "g", "1.2.3.4", "01", "255"]) for _ in range(random_.randrange(1, 11))]
    value = random_.choice([":", ".", ":"]).join(groups)
    if random_.random() < 0.4:
        value += "/" + random_.choice(["0", "8", "24", "32", "33", "64", "128", "129", "007", "x", "", "99999999999999999999"])
    return value


def cases(seed, count):
    random_ = random.Random(seed)
    for index in range(count):
        kind = "bpei"[index % 4]
        if kind == "b":
            host = random_.choice(hosts) if random_.random() < 0.85 else mixed(random_, 4)
            listed = mixed(random_, 8) if random_.random() < 0.7 else ",".join(
                random_.choice([host, "." + host, host.upper(), host + ":80", "[" + host + "]", "*" + host[2:]]) for _ in range(3))
            port = random_.choice(["-", "80", "443", "8080", "65535"])
            yield "\t".join(["b", h(random_.choice(["http", "https", "ftp"])), h(host), port, random_.choice("ew"), h(listed)])
        elif kind == "p":
            yield "\t".join(["p", h(random_.choice(["http", "https"])), h(mixed(random_, 9))])
        elif kind == "e":
            yield "\t".join(["e", random_.choice("hs"), random_.choice("01"), h(mixed(random_, 7))])
        else:
            yield "i\t" + h(address(random_) if random_.random() < 0.8 else mixed(random_, 4))


def is_refused_host(case):
    fields = case.split("\t")
    return fields[0] == "b" and "\r\n" in bytes.fromhex(fields[2]).decode()


def answers_of_the_crate(cases, answers):
    return ["refused" if is_refused_host(case) else answer for case, answer in zip(cases, answers)]


def timed_cases():
    usual = "localhost,127.0.0.1,.local,.corp.example,10.0.0.0/8,192.168.0.0/16,::1"
    large = ",".join(f"host{index}.corp.example" for index in range(1000))
    bypass = lambda style, listed: "\t".join(["b", h("https"), h("api.telegram.org"), "443", style, h(listed)])
    return [
        ("no_proxy, 1 rule", bypass("e", "localhost")),
        ("no_proxy, 7 rules", bypass("e", usual)),
        ("no_proxy, 1,000 rules", bypass("e", large)),
        ("Windows bypass, 7 rules", bypass("w", usual.replace(",", ";"))),
        ("proxy string, one", "\t".join(["p", h("https"), h("proxy.corp.example:8080")])),
        ("proxy string, per scheme", "\t".join(["p", h("https"), h("http=a:80;https=b:443;ftp=c:21;socks=d:1080")])),
    ]


def main():
    parser = argparse.ArgumentParser(description="Compare the Swift proxy rules with the Rust ones. Requires abe8be161 in local Git history.")
    parser.add_argument("out", type=Path, help="folder for the programs")
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--count", type=int, default=400_000)
    parser.add_argument("--time", action="store_true")
    parser.add_argument("--record", action="store_true", help="write 2,000 answers of Swift into the tests")
    arguments = parser.parse_args()
    if not arguments.record and arguments.count <= 0:
        parser.error("--count must be positive")
    out = arguments.out.resolve()
    out.mkdir(exist_ok=True, parents=True)
    swift, rust = build(out)
    if arguments.record:
        inputs = list(cases(2, 2_000))
        answers = run(swift, inputs)
        if len(answers) != len(inputs):
            raise SystemExit(f"expected {len(inputs)} Swift replies, got {len(answers)}")
        rows = [f"{case}|{answer}\n" for case, answer in zip(inputs, answers_of_the_crate(inputs, answers))]
        (crate / "tests/swift.txt").write_text("".join(rows), encoding="utf-8", newline="\n")
        return
    inputs = list(cases(arguments.seed, arguments.count))
    expected, found = run(swift, inputs), run(rust, inputs)
    if len(expected) != len(inputs) or len(found) != len(inputs):
        raise SystemExit(f"expected {len(inputs)} replies each, got Swift {len(expected)} and Rust {len(found)}")
    expected = answers_of_the_crate(inputs, expected)
    print(f"{sum(map(is_refused_host, inputs))} hosts with CR LF are refused and not compared")
    different = [(case, left, right) for case, left, right in zip(inputs, expected, found) if left != right]
    for kind in "bpei":
        total = sum(case[0] == kind for case in inputs)
        yes = sum(case[0] == kind and left not in ("false", "direct", "unavailable", "- -") and not left.startswith("- ")
                  for case, left in zip(inputs, expected))
        print(f"kind {kind}: {total} inputs, {yes} with a match or an endpoint, {sum(case[0] == kind for case, _, _ in different)} different")
    print(f"seed {arguments.seed}: {len(inputs)} inputs, {len(different)} different")
    for case, left, right in sorted(different, key=lambda row: len(row[0]))[:10]:
        print(case.split("\t"), "Swift", left, "Rust", right)
    if arguments.time:
        timed = timed_cases()
        rows = [line for _, line in timed]
        for (name, _), before, after in zip(timed, run(swift, rows, "time"), run(rust, rows, "time")):
            print(f"{name}: Swift {before} us, Rust {after} us")
    sys.exit(1 if different else 0)


if __name__ == "__main__":
    main()
