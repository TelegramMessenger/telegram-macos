#!/usr/bin/env python3
import argparse
import pathlib
import random
import re
import subprocess

ROOT = pathlib.Path(__file__).resolve().parents[2]
PACKAGES = ROOT / "packages"
HERE = pathlib.Path(__file__).resolve().parent
REVISION = "abe8be161dc45d21a405f7cf8e652b3e75714224"

STUBS = r'''import Foundation

let rejectNul = CommandLine.arguments.dropFirst().first == "--reject-nul"
func colorNumber(_ text: String) -> Double? {
    if rejectNul && text.utf8.contains(0) { return nil }
    return Double(text)
}

public struct PlatformColor: Equatable {
    var components: [CGFloat]
    init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat = 1) { components = [red, green, blue, alpha] }
    var alpha: CGFloat { components[3] }
    var channels: [CGFloat] { Array(components.prefix(3)) }
}
public struct PaletteAccentColor {
    let accent: PlatformColor
    let messages: [PlatformColor]?
    init(_ accent: PlatformColor, _ messages: [PlatformColor]? = nil) {
        var a = accent
        a.components[3] = 1
        self.accent = a
        self.messages = messages?.map { var c = $0; c.components[3] = 1; return c }
    }
}
'''

DRIVER = r'''
func hexText(_ value: String) -> String { value.utf8.map { String(format: "%02x", $0) }.joined() }
func describe(_ color: PlatformColor) -> String {
    color.components.map { " " + String(format: "%016llx", Double($0).bitPattern) }.joined() + ";"
}
while let line = readLine() {
    let isPatch = line.hasPrefix("p")
    let digits = Array(line.utf8.dropFirst(isPatch ? 1 : 0))
    var data = Data(capacity: digits.count / 2)
    var at = 0
    while at + 1 < digits.count {
        data.append(UInt8(String(decoding: digits[at ..< at + 2], as: UTF8.self), radix: 16)!)
        at += 2
    }
    if isPatch {
        let parsed = PaletteFile.parsed(["k": String(decoding: data, as: UTF8.self)])
        print("ok" + parsed.values.map(describe).joined())
        continue
    }
    do {
        let file = try PaletteFile(json: data)
        var out = "ok " + hexText(file.name) + " \(file.parent) \(file.isDark) \(file.tinted) "
        switch file.wallpaper {
        case nil: out += "-"
        case .some(.none): out += "none"
        case .some(.builtin): out += "builtin"
        case let .some(.url(url)): out += "url " + hexText(url)
        case let .some(.color(value)): out += describe(value)
        }
        out += " " + hexText(file.copyright) + " A"
        for accent in file.accentList {
            out += "[" + describe(accent.accent)
            if let messages = accent.messages { out += messages.map(describe).joined() } else { out += "-" }
            out += "]"
        }
        out += " E"
        for entry in file.entries { out += hexText(entry.name) + describe(entry.color) }
        out += " O" + file.outgoing.map(describe).joined() + " B"
        do {
            try file.builtinPalette()
            out += "ok"
        } catch let PaletteFile.Error.invalid(text) {
            out += hexText(text)
        }
        print(out)
    } catch let PaletteFile.Error.invalid(text) {
        print("error " + hexText(text))
    }
}
'''


def source(path):
    return subprocess.check_output(["git", "show", f"{REVISION}:packages/{path}"], cwd=HERE, encoding="utf-8")


def block(text, start):
    at = text.index(start)
    depth = 0
    for place in range(text.index("{", at), len(text)):
        depth += {"{": 1, "}": -1}.get(text[place], 0)
        if depth == 0:
            return text[at:place + 1] + "\n"
    raise SystemExit("unclosed " + start)


def swift():
    colors = source("Strings/Sources/Colors/Colors.swift")
    methods = [line for line in colors.splitlines() if re.search(
        r"^    (init\(_ rgb|init\?\(hexString|var hsb|func lighter|func darker)", line)]
    extension = ["extension PlatformColor {"]
    for line in methods:
        start = line.strip().split("(")[0] if "var hsb" not in line else "var hsb"
        extension.append(line if line.rstrip().endswith("}") else block(colors, line).rstrip())
    extension.append(block(colors, "    init(hue: CGFloat").rstrip())
    extension.append("}\n")
    palette = source("ColorPalette/Sources/ColorPalette/ColorPalette.swift")
    file = source("ColorPalette/Sources/ColorPalette/PaletteFile.swift")
    for name in ("alpha", "amount"):
        call = f"let {name} = Double("
        if file.count(call) != 1:
            raise SystemExit(f"Cannot locate the {name} reader in {REVISION}")
        file = file.replace(call, f"let {name} = colorNumber(")
    patched = block(file, "    public static func patched(")
    loop = patched[patched.index("        var parsed = "):patched.index("        guard !parsed.isEmpty")]
    file = file.replace(patched, "    static func parsed(_ hexColors: [String: String]) -> [String: PlatformColor] {\n" + loop
                        + "        return parsed\n    }\n")
    for name in ["    public func palette(", "    static func builtin(_",
                 "    private static let resourceBundle: Bundle = "]:
        piece = block(file, name)
        if "resourceBundle" in name:
            piece = file[file.index(name):file.index("}()\n", file.index(name)) + 4]
        file = file.replace(piece, "")
    file = file.replace("func builtinPalette() throws -> ColorPalette {", "func builtinPalette() throws {", 1)
    start = file.index("        let info = PaletteInfo(")
    end = file.index("colors: entries.map(\\.color), outgoing: outgoing)\n", start)
    end = file.index("\n", end) + 1
    file = file[:start] + '        _ = try PaletteFile.required(wallpaper, "wallpaper")\n' + file[end:]
    file = file.replace("import Colors\n", "")
    keys = "enum PaletteColor: String, CaseIterable, CodingKey {\n    case basicAccent, background\n    static let all = allCases\n}\n"
    theme = block(palette, "public enum TelegramBuiltinTheme : String")
    theme = theme[:theme.index("    public init?(paletteName")] + "}\n"
    parts = [STUBS, "".join(x + "\n" for x in extension),
             source("Strings/Sources/ColorLiterals/HexColorLiteral.swift"),
             block(palette, "public enum PaletteWallpaper : Equatable").split("    public var toString")[0] + "}\n",
             theme, keys, file.replace("import Foundation\n", ""), DRIVER]
    return "".join(parts)


PIECES = ["#", "darker(", ")", ",", ":", ".", "0", "1", "9", "a", "F", "g", " ", "\t", "\u00a0", "\u200b", "\u3000", "\n",
          "\u0301", "\u200d", "\u0600", "e", "x", "p", "+", "-", "inf", "nan", "\0", "\u00e9", "\U0001F600", "_"]
ALPHAS = ["1", "0", "0.5", "1.00", "0.25", "1.01", ".5", "5e-1", "0x1p-1", "0X1", "0X1p-1", "+0xf", "+0Xf", "+0.5", "-0", " 0.5", "0.5 ", "1e400", "nan", "inf", "0.", "1."]
KEYS = ["name", "parent", "isDark", "tinted", "wallpaper", "copyright", "accentList", "colors", "accent", "messages",
        "bubbleBackground_outgoing", "basicAccent", "background", "extra"]
PARENTS = ["day", "Day", "Day Classic", "dayClassic", "Dark", "Tinted Blue", "Night Blue", "system", "Monochrome Dark", "no"]


def noise(rng, most=8):
    return "".join(rng.choice(PIECES) for _ in range(rng.randrange(most)))


def spoil(rng, value, rate):
    while rng.random() < rate:
        at = rng.randrange(len(value) + 1)
        value = value[:at] + rng.choice(PIECES) + value[at + rng.randrange(2):]
    return value


def hex_color(rng):
    value = "#" + "".join(rng.choice("0123456789abcdefABCDEF") for _ in range(rng.choice([6] * 40 + [8, 5, 7])))
    if rng.random() < 0.3:
        value += ":" + rng.choice(ALPHAS if rng.random() < 0.3 else ["0.5", "1.00", "0.25"])
    return value


def color(rng, wallpaper=False):
    kind = rng.random()
    if kind < 0.6:
        value = hex_color(rng)
    elif kind < 0.85:
        amount = rng.choice([repr(rng.uniform(-2, 2)), rng.choice(ALPHAS), "-1e308", "1e308"])
        value = "darker(" + rng.choice(["", " ", "\u00a0"]) + hex_color(rng) + "," + rng.choice(["", " ", "\t", "\u200b"]) + amount + ")"
    elif kind < 0.9 and wallpaper:
        value = rng.choice(["none", "builtin", "t.me/bg/abc", "https://t.me/bg/x", "http://t.me/bg/"])
    elif kind > 0.97:
        value = noise(rng, 20)
    else:
        value = hex_color(rng)
    return spoil(rng, value, 0.04)


def quoted(rng, value):
    out = []
    for character in value:
        if rng.random() < 0.03:
            units = character.encode("utf-16-be")
            out.append("".join("\\u%02x%02x" % (units[i], units[i + 1]) for i in range(0, len(units), 2)))
        elif character in '"\\':
            out.append("\\" + character)
        elif character == "\n":
            out.append("\\n")
        elif character == "\t":
            out.append("\\t")
        else:
            out.append(character)
    return '"' + "".join(out) + '"'


def array(items):
    return "[" + ",".join(items) + "]"


def obj(rng, members):
    return "{" + rng.choice(["", " ", "\n"]) + ",".join(quoted(rng, k) + rng.choice([":", " : "]) + v for k, v in members) + "}"


def colors(rng):
    return array(quoted(rng, color(rng)) for _ in range(rng.randrange(3)))


def accent(rng):
    if rng.random() < 0.4:
        return quoted(rng, color(rng))
    members = [("accent", quoted(rng, color(rng))), ("messages", colors(rng))]
    return obj(rng, rng.sample(members, rng.choice([1, 2, 2, 2])))


def member(rng, key):
    if rng.random() < 0.02:
        return rng.choice(["true", "false", "[]", "{}", '""', "1", "null"])
    if key in ("isDark", "tinted"):
        return rng.choice(["true", "false"])
    if key == "parent":
        return quoted(rng, spoil(rng, rng.choice(PARENTS), 0.1))
    if key == "accentList":
        return array(accent(rng) for _ in range(rng.randrange(3)))
    if key == "colors":
        names = rng.choice([["basicAccent", "background"], ["basicAccent", "background"], ["background"], ["x", "y", "z"]])
        members = [(n, quoted(rng, color(rng))) for n in names]
        if rng.random() < 0.6:
            members.insert(rng.randrange(len(members) + 1), ("bubbleBackground_outgoing", colors(rng)))
        return obj(rng, members)
    return quoted(rng, color(rng, key == "wallpaper"))


def document(rng):
    keys = [k for k in ["name", "parent", "isDark", "tinted", "wallpaper", "copyright", "accentList", "colors"]
            if rng.random() < (0.95 if k in ("name", "colors", "wallpaper") else 0.5)]
    if rng.random() < 0.05:
        keys.append(rng.choice(KEYS))
    rng.shuffle(keys)
    data = obj(rng, [(k, member(rng, k)) for k in keys]).encode("utf-8", "surrogatepass")
    if rng.random() < 0.15:
        for _ in range(rng.randrange(1, 4)):
            at = rng.randrange(len(data) + 1)
            data = data[:at] + bytes([rng.randrange(256)]) * rng.randrange(2) + data[at + rng.randrange(3):]
    return data


def answers(command, folder, lines, count):
    output = subprocess.run(command, cwd=folder, input=lines, stdout=subprocess.PIPE, text=True, check=True).stdout
    records = output.split("\n")
    tail = records.pop()
    if tail or len(records) != count or "" in records:
        raise SystemExit(f"{command[0]}: expected {count} complete answers, got {len(records)} lines")
    return records


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=pathlib.Path)
    parser.add_argument("--count", type=int, default=100000)
    parser.add_argument("--seed", type=int, default=1)
    args = parser.parse_args()
    if args.count < 0:
        parser.error("--count must be non-negative")
    args.out.mkdir(parents=True, exist_ok=True)
    rng = random.Random(args.seed)
    folder = PACKAGES / "ColorPalette/Sources/ColorPalette/Palettes"
    inputs = [path.read_bytes() for path in sorted(folder.glob("*.json"))]
    inputs += [document(rng) for _ in range(args.count)]
    lines = "".join(data.hex() + "\n" for data in inputs)
    (args.out / "main.swift").write_text(swift(), encoding="utf-8")
    subprocess.run(["swiftc", "-O", "main.swift", "-o", "swift-answers"], cwd=args.out, check=True)
    values = [color(rng) for _ in range(args.count)]
    values += ["#" + noise(rng, 4) + "".join(rng.choice("0123456789aF\u0301 :g\r\n") for _ in range(8)) for _ in range(args.count)]
    values += ["#ffffff:1.\0", "#ffffff:0\0.5", "darker(#ffffff,0.2\0x)", "#ffffff:0.5", "darker(#ffffff,0.2)"]
    lines += "".join("p" + value.encode("utf-8", "replace").hex() + "\n" for value in values)
    inputs += values
    swift_bin = args.out.resolve() / "swift-answers"
    native = answers([swift_bin], args.out, lines, len(inputs))
    expected = answers([swift_bin, "--reject-nul"], args.out, lines, len(inputs))
    actual = answers(["cargo", "run", "--release", "-q", "--example", "answers"], HERE, lines, len(inputs))
    print(sum(a != b for a, b in zip(native, expected)), "Swift answers changed by rejecting NUL in numbers")
    pairs = list(zip(inputs, expected, actual))
    different = [p for p in pairs if p[1] != p[2]]
    accepted = sum(p[1].startswith("ok") for p in pairs)
    for data, swift_line, rust_line in different[:8]:
        print(data, "\n  Swift", swift_line[:400], "\n  Rust ", rust_line[:400])
    print(f"{len(inputs)} inputs ({accepted} read, {len(inputs) - accepted} refused): {len(different)} differences with NUL rejection")
    raise SystemExit(bool(different))


if __name__ == "__main__":
    main()
