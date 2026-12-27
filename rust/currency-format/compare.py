import json
import random
import re
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
PACKAGES = HERE.parents[1] / "packages"
CURRENCY = PACKAGES / "CurrencyFormat/Sources/CurrencyFormat"
PLURAL = PACKAGES / "NumberPluralization/Sources/NumberPluralization"
TABLE = CURRENCY / "Resources/currencies.json"

DRIVER = r"""
precondition(currencyDecimalDigits("JPY") == 0)
while let line = readLine() {
    let w = line.split(separator: " ")
    switch w[0] {
    case "P":
        let code = w[1] == "-" ? "" : String(w[1])
        let value = Double(bitPattern: UInt64(w[4], radix: 16)!)
        let units = fractionalToCurrencyAmount(value: value, currency: code).map(String.init) ?? "nil"
        print(currencyDecimalDigits(code), units, formatCurrencyAmount(Int64(w[2])!, currency: code, trimZeros: w[3] == "1"))
    case "L":
        let hash = languageHash(w[1])
        print(hash, numberPluralizationForm(hash, Int32(w[2])!).rawValue)
    default:
        let bytes = Array(w[2].utf8)
        let separator = String(decoding: stride(from: 0, to: bytes.count, by: 2).map {
            UInt8(String(decoding: bytes[$0...$0+1], as: UTF8.self), radix: 16)!
        }, as: UTF8.self)
        var result = ""
        appendGroupedUnsignedInteger(UInt64(w[1])!, separator, to: &result)
        print(languageHash(separator), Array(result.utf8))
    }
}
"""


def swift_source():
    source = (CURRENCY / "CurrencyFormat.swift").read_text()
    url = 'Bundle.module.url(forResource: "currencies", withExtension: "json")'
    return "\n".join([source.replace(url, "Optional(URL(fileURLWithPath: CommandLine.arguments[1]))"),
                      (PLURAL / "PluralRule.swift").read_text(), (PLURAL / "NumberPluralization.swift").read_text()])


def cases():
    codes = sorted(json.loads(TABLE.read_text())) + ["TON", "XTR", "ZzZ", "-"]
    languages = re.findall(r'= "([a-z -]+)"', (PLURAL / "PluralRule.swift").read_text())
    languages = " ".join(languages).split() + ["xx"]
    r = random.Random(4493)
    for code in codes:
        yield f"P {code} -123456789 0 4033fd70a3d70a3d"
    for language in languages:
        yield f"L {language} 1"
    for sep in ["::", "\r\n", "ر.س.\u200f", "👩‍👩‍👧‍👦", "e\u0301", "\0", "é", "x" * 2048]:
        yield f"G {2**64 - 1} {sep.encode().hex()}"
    for language in ["ru", "pl", "kw", "br", "ar", "mt", "fr", "pt", "pt-pt", "lv", "sgs", "fil", "cy"]:
        for n in [-10, -1, 0, 2, 6, 11, 1000000]:
            yield f"L {language} {n}"
    counts = [-(2**31), 2**31 - 1, -1000000, 1000000, 100000, 1100000, 1000, 20000, 40000, 60000, 80000]
    for n in counts + list(range(-205, 206)):
        for language in languages:
            yield f"L {language} {n}"
    edge = 2**63
    values = [0., -0., 0.5, -0.5, 1.125, -1.125, 0.29, 19.99, float("inf"), -float("inf"), float("nan")]
    for scale in [1, 10, 100, 1000, 10**9]:
        values += [v / scale for v in [-edge-2048, -edge, edge-1024, edge, 0.5, -0.5]]
    for code in codes:
        for i, value in enumerate(values):
            amount = [-edge, edge-1, -edge+1, 0, 1, -1, 999, 1000, 1000000, -123000][i % 10]
            yield f"P {code.lower()} {amount} {i%2} {struct.pack('>d', value).hex()}"
    for _ in range(120000):
        yield f"P {r.choice(codes)} {r.randrange(-edge, edge)} {r.randrange(2)} {r.getrandbits(64):x}"


def main():
    inputs = list(cases())
    data = ("\n".join(inputs) + "\n").encode()
    def run(*cmd):
        return subprocess.check_output(cmd, cwd=HERE, input=data).decode().splitlines()
    with tempfile.TemporaryDirectory() as folder:
        source = Path(folder) / "main.swift"
        source.write_text(swift_source() + DRIVER)
        swift = source.with_suffix("")
        subprocess.run(["swiftc", "-O", source, "-o", swift], check=True)
        expected = run(swift, TABLE)
    actual = run("cargo", "run", "--quiet", "--release", "--example", "compare")
    if len(inputs) != len(expected) or len(inputs) != len(actual):
        sys.exit(f"missing answers: {len(inputs)} inputs, {len(expected)} Swift, {len(actual)} Rust")
    diff = [i for i in range(len(inputs)) if actual[i] != expected[i]]
    for i in diff[:3]:
        print(inputs[i], expected[i], actual[i])
    print(f"{len(inputs)} cases, {len(diff)} differences")
    if diff:
        sys.exit(1)
    if "--record" in sys.argv:
        rows = [f"{c} => {a}\n" for c, a in zip(inputs, expected) if len(c) < 200]
        (HERE / "tests/swift.txt").write_text("".join(rows[:453] + [row for row in rows if row.startswith(("P ton ", "P usd ", "P xtr "))][::4]))


if __name__ == "__main__":
    main()
