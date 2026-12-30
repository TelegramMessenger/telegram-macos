import argparse
import base64
import os
import random
import re
import struct
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import usd_gen

SWIFT = r'''import Foundation
import LoomModelPayload

#if os(Linux)
func memory(_ key: String) -> Int {
    guard let status = try? String(contentsOfFile: "/proc/self/status", encoding: .utf8) else { return 0 }
    for line in status.split(separator: "\n") where line.hasPrefix(key) {
        return Int(line.split(whereSeparator: { $0 == " " || $0 == "\t" }).dropFirst().first ?? "0") ?? 0
    }
    return 0
}
#else
func memory(_ key: String) -> Int { 0 }
#endif

func limits(_ index: Int) -> ModelPreviewLimits {
    switch index {
    case 0: return .standard
    case 1: return .plugin
    case 2: return .untrusted
    case 3:
        var tiny = ModelPreviewLimits.untrusted
        tiny.maxFileSize = 4096
        tiny.maxMeshes = 2
        tiny.maxMaterials = 2
        tiny.maxTextures = 1
        tiny.maxVertices = 30
        tiny.maxTriangles = 12
        tiny.maxTextureDimension = 3
        tiny.maxTextureBytes = 100
        tiny.maxPayloadBytes = 1500
        return tiny
    default:
        var huge = ModelPreviewLimits.standard
        huge.maxFileSize = 4 << 30
        huge.maxVertices = 12_000_000
        huge.maxTriangles = 4_000_000
        huge.maxPayloadBytes = 2 << 30
        huge.maxMeshes = 20000
        huge.maxMaterials = 1024
        huge.maxJoints = 2048
        return huge
    }
}

func texture(_ data: Data, _ maximum: Int) -> ModelPreviewPayload.Texture? {
    guard data.count >= 2 else { return nil }
    let bytes = [UInt8](data)
    let width = Int(bytes[0]) % 5, height = Int(bytes[1]) % 5
    guard width > 0, height > 0 else { return nil }
    var pixels = (0 ..< width * height * 4).map { bytes[($0 + 2) % bytes.count] }
    if bytes[0] & 0x80 != 0 { pixels.append(0) }
    return ModelPreviewPayload.Texture(width: width, height: height, pixels: Data(pixels))
}

func payload(_ data: Data, format: String, limits: ModelPreviewLimits, resources: ModelReaderResources) throws -> ModelPreviewPayload {
    try ModelReader.payload(from: data, format: format, limits: limits, resources: resources)
}


func esc(_ text: String) -> String {
    var result = ""
    for byte in text.utf8 {
        if (byte >= 48 && byte <= 57) || (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || "_./:{}=-".utf8.contains(byte) {
            result.append(Character(UnicodeScalar(byte)))
        } else {
            result += String(format: "%%%02X", byte)
        }
    }
    return result
}

func fnv(_ bits: [UInt64]) -> String {
    var state: UInt64 = 0xcbf2_9ce4_8422_2325
    for value in bits { state = (state ^ value) &* 0x0100_0000_01b3 }
    return "\(bits.count):" + String(format: "%016llx", state)
}

func hex(_ value: UInt64) -> String { String(format: "%016llx", value) }

func vd(_ value: USDValue, _ asFloat: Bool = false) -> String {
    switch value {
    case .none: return "none"
    case let .bool(flag): return "b\(flag ? 1 : 0)"
    case let .number(number): return "n" + hex(number.bitPattern)
    case let .string(text): return "s" + esc(text)
    case let .asset(text): return "a" + esc(text)
    case let .numbers(values, width): return "N\(width):" + fnv(asFloat ? values.map { UInt64(Float($0).bitPattern) } : values.map(\.bitPattern))
    case let .strings(items): return "S[" + items.map(esc).joined(separator: ",") + "]"
    case let .references(items): return "R[" + items.map { esc($0.asset) + "|" + esc($0.primPath) }.joined(separator: ",") + "]"
    case let .dictionary(items): return "D{" + items.map { esc($0.key) + ":" + vd($0.value, asFloat) }.sorted().joined(separator: ",") + "}"
    }
}

func layerText(_ layer: USDLayer) -> String {
    var lines: [String] = []
    var head = layer.metadata.map { "LM " + esc($0.key) + " " + vd($0.value) }
    head.sort()
    lines += head
    for (index, prim) in layer.prims.enumerated() {
        let spec = prim.specifier == .define ? "define" : prim.specifier == .over ? "over" : "abstract"
        lines.append("P \(index) \(esc(prim.name)) \(esc(prim.path)) \(spec) \(esc(prim.typeName)) [" + prim.children.map(String.init).joined(separator: ",") + "]")
        lines += prim.metadata.map { "PM \(index) " + esc($0.key) + " " + vd($0.value) }.sorted()
        var variants: [String] = []
        for (set, names) in prim.variants { for (name, target) in names { variants.append("PV \(index) \(esc(set)) \(esc(name)) \(target)") } }
        lines += variants.sorted()
        var properties: [String] = []
        for (name, property) in prim.properties {
            let family = ["float", "float2", "float3", "float4", "point3f", "normal3f", "vector3f", "color3f", "color4f", "texCoord2f", "texCoord3f", "quatf", "half", "half2", "half3", "half4", "point3h", "normal3h", "vector3h", "color3h", "color4h", "texCoord2h", "texCoord3h", "quath"]
            let asFloat = family.contains(property.typeName.hasSuffix("[]") ? String(property.typeName.dropLast(2)) : property.typeName)
            let samples = property.samples.map { hex($0.time.bitPattern) + ":" + vd($0.value, asFloat) }
            var row = "A \(index) \(esc(name))"
            row += " rel=\(property.isRelationship ? 1 : 0) over=\(property.overridesDescendants ? 1 : 0)"
            row += " interp=" + (property.interpolation.map { esc($0) } ?? "-")
            row += " elem=" + (property.elementSize.map { String($0) } ?? "-")
            row += " type=" + esc(property.typeName)
            row += " value=" + (property.value.map { vd($0, asFloat) } ?? "-")
            row += " samples=\(samples.count)[" + samples.joined(separator: ";") + "]"
            var targets = "-"
            if let list = property.targets { targets = "[" + list.map { esc($0) }.joined(separator: ",") + "]" }
            row += " targets=" + targets
            properties.append(row)
        }
        lines += properties.sorted()
    }
    return lines.joined(separator: "\n") + "\n"
}

func dumpLayer(_ data: Data) -> String {
    let bytes = [UInt8](data)
    do {
        let layer = USDCReader.isCrate(bytes) ? try USDCReader.layer(bytes) : try USDAParser.layer(bytes)
        return layerText(layer)
    } catch {
        return "!\(error)\n"
    }
}

func nowMs() -> Double {
    var time = timespec()
    clock_gettime(CLOCK_MONOTONIC, &time)
    return Double(time.tv_sec) * 1000 + Double(time.tv_nsec) / 1e6
}

let arguments = CommandLine.arguments
if arguments.count >= 3, arguments[1] == "dump" {
    print(dumpLayer(try Data(contentsOf: URL(fileURLWithPath: arguments[2]))), terminator: "")
} else if arguments.count >= 4, arguments[1] == "bench" {
    let format = arguments[2]
    let file = try Data(contentsOf: URL(fileURLWithPath: arguments[3]))
    let before = memory("VmRSS:")
    let start = nowMs()
    let result = try payload(file, format: format, limits: limits(4), resources: ModelReaderResources())
    let elapsed = nowMs() - start
    let vertices = result.meshes.reduce(0) { $0 + $1.vertexCount }, triangles = result.meshes.reduce(0) { $0 + $1.triangleCount }
    print("ms \(elapsed) rss_before_kb \(before) peak_kb \(memory("VmHWM:")) vertices \(vertices) triangles \(triangles)")
} else {
    while let line = readLine() {
        let parts = line.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        let format = parts[0]
        let policy = limits(Int(parts[1])!)
        let data = Data(base64Encoded: parts[2])!
        if format == "layer" {
            let text = dumpLayer(data)
            print(text.hasPrefix("!") ? String(text.dropLast()) : fnv(text.utf8.map { UInt64($0) }))
            continue
        }
        var files: [String: Data] = [:]
        for pair in parts.dropFirst(3) {
            let halves = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let name = String(decoding: stride(from: 0, to: halves[0].count, by: 2).map {
                UInt8(halves[0][halves[0].index(halves[0].startIndex, offsetBy: $0) ..< halves[0].index(halves[0].startIndex, offsetBy: $0 + 2)], radix: 16)!
            }, as: UTF8.self)
            files[name] = Data(base64Encoded: String(halves[1]))!
        }
        let resources = ModelReaderResources(file: { path, maximum in files[path].flatMap { $0.count <= maximum ? $0 : nil } }, texture: texture)
        do {
            print(try payload(data, format: format, limits: policy, resources: resources).encoded().base64EncodedString())
        } catch {
            print("!\(error)")
        }
    }
}
'''


def swift_sources(folder):
    files = sorted(folder.glob("*.swift"))
    if not files:
        parser.error(f"No Swift reference sources in {folder}")
    for path in files:
        bridge = re.search(r"\bimport\s+(TelegramRust|CLoomBridge)\b", path.read_text(encoding="utf-8"))
        if bridge:
            parser.error(f"{path} imports {bridge[1]}. Use --swift-app and --loom from before the Rust port.")
    return files


def build(out, loom, readers, inflate):
    out = Path(out).resolve()
    out.mkdir(parents=True, exist_ok=True)
    swiftc = os.environ.get("SWIFTC", "swiftc")
    flags = ["-O", "-wmo", "-package-name", "loom", "-j", "8", "-module-cache-path", str(out / "modules")]
    sources = loom.resolve() / "Sources"
    files = swift_sources(readers)
    modules = [("LoomPortableSIMD", sources, []), ("LoomSIMD", sources, []), ("LoomWireBytes", sources, []), ("LoomModelPayload", sources, []),
               ("BoundedInflate", Path(inflate), [])]
    for module, base, _ in modules:
        module_files = swift_sources(base / module)
        subprocess.run([swiftc, *flags, "-parse-as-library", "-emit-object", "-emit-module", "-module-name", module,
                        "-emit-module-path", out / f"{module}.swiftmodule", "-I", out, *module_files, "-o", out / f"{module}.o"], check=True, cwd=out)
    program = out / "swift-reference"
    driver = out / "main.swift"
    driver.write_text(SWIFT)
    objects = [out / f"{module}.o" for module, _, _ in modules]
    subprocess.run([swiftc, *flags, "-I", out, *files, driver, *objects, "-o", program], check=True, cwd=out)
    return program


def check_record(path):
    if path.is_file():
        with path.open("rb") as previous:
            if any(line.count(b"\t") > 4 for line in previous):
                parser.error(f"{path} contains answers for multiple platforms. Use --record with a separate file.")


parser = argparse.ArgumentParser(description="Compare the Rust and Swift USD readers.")
parser.add_argument("out", type=Path)
parser.add_argument("--swift-app", type=Path, help="local telegram-macos checkout with the Swift USD reader and BoundedInflate")
parser.add_argument("--loom", type=Path, required=True, help="Loom sources at the pinned commit (Sources/LoomModelPayload, LoomSIMD, LoomPortableSIMD, LoomWireBytes)")
parser.add_argument("--modes", default="layer")
parser.add_argument("--random", type=int, default=2000)
parser.add_argument("--thin", type=int, default=1)
parser.add_argument("--scenes", type=int, default=150)
parser.add_argument("--skeletons", type=int, default=120)
parser.add_argument("--compositions", type=int, default=150)
parser.add_argument("--record", type=Path, help="write matching answers to a single-platform file with --modes payload")
parser.add_argument("--strict", action="store_true", help="a refusal for a feature that is not in yet counts as a difference")
args = parser.parse_args()
if args.record:
    check_record(args.record)
    if "payload" not in args.modes.split(","):
        parser.error("no payload answers to record without --modes payload")
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
repo = crate.parents[1]
reference = (args.swift_app or repo).resolve()
readers = reference / "packages/ModelPreviewUI/Sources/ModelPreviewReaders"
swift = build(out, args.loom, readers, reference / "packages/BoundedInflate/Sources")
env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"), RUSTFLAGS="-C overflow-checks=on")
subprocess.run(["cargo", "build", "--release", "--offline", "--manifest-path", crate / "Cargo.toml", "--example", "usd_compare"], env=env, check=True)
rust = out / "target/release/examples/usd_compare"

rng = random.Random(2026)
sources = []
light = set()
attached = {}
generated = out / "corpus"
generated.mkdir(exist_ok=True)
rnd = random.Random(5)
for name, root in (
    ("grid", usd_gen.grid_mesh(3)),
    ("tree", usd_gen.deep_tree(12, rnd)),
    ("skin", usd_gen.skinned(5, 3, 3, rnd)),
):
    top = usd_gen.Node("World", "Xform", children=[root])
    for minor in (4, 6, 8):
        for level in (0, 1):
            path = generated / f"{name}-{minor}-{level}.usdc"
            usd_gen.Crate(minor=minor, compression=level).write(path, top, default_prim="World", meta={"timeCodesPerSecond": 24.0})
            sources.append(path.read_bytes())
    text = generated / f"{name}.usda"
    usd_gen.write_usda(top, text, default_prim="World", meta={"timeCodesPerSecond": 24.0})
    sources.append(text.read_bytes())
for seed in range(args.scenes):
    scene_rng = random.Random(seed)
    scene_files = {}
    top = usd_gen.random_scene(scene_rng, scene_files)
    path = generated / f"random{seed}.usdc"
    usd_gen.Crate(minor=scene_rng.choice((4, 7, 8)), compression=scene_rng.choice((0, 1))).write(path, top, default_prim="World", meta={"timeCodesPerSecond": 24.0})
    text_path = generated / f"random{seed}.usda"
    usd_gen.write_usda(top, text_path, default_prim="World", meta={"timeCodesPerSecond": 24.0})
    for item in (path.read_bytes(), text_path.read_bytes()):
        light.add(item)
        sources.append(item)
        attached[item] = tuple(sorted(scene_files.items()))
for seed in range(args.skeletons):
    skeleton_rng = random.Random(5000 + seed)
    top = usd_gen.random_skeleton_scene(skeleton_rng)
    path = generated / f"skeleton{seed}.usdc"
    usd_gen.Crate(minor=skeleton_rng.choice((4, 7, 8)), compression=skeleton_rng.choice((0, 1))).write(path, top, default_prim="World", meta={"timeCodesPerSecond": skeleton_rng.choice([24.0, 30.0, 0.0, -1.0])})
    text_path = generated / f"skeleton{seed}.usda"
    usd_gen.write_usda(top, text_path, default_prim="World", meta={"timeCodesPerSecond": 24.0})
    for item in (path.read_bytes(), text_path.read_bytes()):
        light.add(item)
        sources.append(item)
for length in (3, 30, 61, 62, 63, 64, 65, 66, 70):
    top = usd_gen.chain_scene(length)
    path = generated / f"chain{length}.usdc"
    usd_gen.Crate(minor=8, compression=1).write(path, top, default_prim="World", meta={"timeCodesPerSecond": 24.0})
    text_path = generated / f"chain{length}.usda"
    usd_gen.write_usda(top, text_path, default_prim="World", meta={"timeCodesPerSecond": 24.0})
    for item in (path.read_bytes(), text_path.read_bytes()):
        light.add(item)
        sources.append(item)
for length in (3, 62, 63, 64, 65, 66):
    top = usd_gen.cycle_scene(length)
    path = generated / f"cycle{length}.usdc"
    usd_gen.Crate(minor=8, compression=1).write(path, top, default_prim="World", meta={"timeCodesPerSecond": 24.0})
    text_path = generated / f"cycle{length}.usda"
    usd_gen.write_usda(top, text_path, default_prim="World", meta={"timeCodesPerSecond": 24.0})
    for item in (path.read_bytes(), text_path.read_bytes()):
        light.add(item)
        sources.append(item)
top = usd_gen.order_scene()
path = generated / "order.usdc"
usd_gen.Crate(minor=8, compression=1).write(path, top, default_prim="World", meta={"timeCodesPerSecond": 24.0})
text_path = generated / "order.usda"
usd_gen.write_usda(top, text_path, default_prim="World", meta={"timeCodesPerSecond": 24.0})
for item in (path.read_bytes(), text_path.read_bytes()):
    light.add(item)
    sources.append(item)
compositions = []
for seed in range(args.compositions):
    composed, resources, text = usd_gen.random_composition(random.Random(1000 + seed))
    compositions.append((composed, resources))
    for item in (composed, text):
        sources.append(item)
        light.add(item)
        attached[item] = tuple(sorted(resources.items()))
    if seed < args.compositions // 2:
        package = usd_gen.make_usdz(composed, resources, random.Random(seed))
        sources.append(package)
        light.add(package)
for fixture in sorted((repo / "packages/ModelPreviewUI/Tests/ModelPreviewReadersTests/Fixtures").glob("*.usdc")):
    sources.append(fixture.read_bytes())

cases = []
seen = set()


UNREAD = re.compile(rb"0[xX]|[nN][aA][nN]\(|[sS][nN][aA][nN]")


def add(mode, limit, data, source=None, files=None):
    if data.startswith((b"#usda", b"PK")) and UNREAD.search(data):
        return
    key = (mode, limit, data, attached.get(source, ()) if files is None else files)
    if key not in seen:
        seen.add(key)
        cases.append(key)


modes = args.modes.split(",")
fixtures = repo / "packages/ModelPreviewUI/Tests"
zips = [path.read_bytes() for path in sorted(fixtures.glob("*/Fixtures/*.usdz"))]
if "payload" in modes:
    for composed, resources in compositions:
        for name in resources:
            for _ in range(6):
                data = bytearray(resources[name])
                if rng.random() < 0.5 and len(data) > 1:
                    data = data[:rng.randrange(len(data))]
                else:
                    for _ in range(rng.choice((1, 2, 4))):
                        data[rng.randrange(len(data))] = rng.randrange(256)
                add("usdc", 0, composed, None, tuple(sorted({**resources, name: bytes(data)}.items())))
for mode in modes:
    names = {"layer": "layer", "payload": "usdc"}[mode]
    limits = (0,) if mode == "layer" else (0, 2, 3)
    for source in sources + (zips if mode == "payload" else []):
        name = names if mode == "layer" else ("usdz" if source[:2] == b"PK" else ("usda" if source[:5] == b"#usda" else names))
        big = len(source) >= 20000
        small = source in light
        for limit in limits if not big else (0, 3):
            add(name, limit, source, source)
            if len(source) < 4000:
                for end in range(0, len(source), args.thin if not small else max(1, len(source) // 25)):
                    add(name, limit, source[:end], source)
            step = max(1, len(source) // (3000 if not big else 40)) * args.thin if not small else max(1, len(source) // 12)
            for index in range(0, len(source), step):
                for value in ((0, 1, 255, rng.randrange(256)) if not big else (rng.randrange(256),)):
                    add(name, limit, source[:index] + bytes([value]) + source[index + 1:], source)
            for _ in range(args.random if not (big or small) else (20 if big else 12)):
                data = bytearray(source)
                for _ in range(rng.choice((1, 2, 4, 8))):
                    data[rng.randrange(len(data))] = rng.randrange(256)
                add(name, limit, bytes(data), source)
    for _ in range(args.random):
        add(names, 0, rng.randbytes(rng.randrange(0, 300)))


def run(program, lines):
    result = subprocess.run([program], input="\n".join(lines) + "\n", capture_output=True, text=True)
    return result.stdout.split("\n")[:len(lines)], result.stderr


lines = [
    f"{mode} {limit} {base64.b64encode(data).decode()}"
    + "".join(f" {name.encode().hex()}={base64.b64encode(content).decode()}" for name, content in files)
    for mode, limit, data, files in cases
]
swift_out, swift_err = run(str(swift), lines)
rust_out, rust_err = run(str(rust), lines)
for threads in ("1", "3", "8"):
    os.environ["USD_THREADS"] = threads
    threaded, _ = run(str(rust), lines)
    if threaded != rust_out:
        first = next((index for index, (left, right) in enumerate(zip(rust_out, threaded)) if left != right), min(len(rust_out), len(threaded)))
        print("DIFFERENT with", threads, "threads at input", first)
        sys.exit(1)
    print("the same answers with", threads, "threads:", len(lines))
os.environ.pop("USD_THREADS")
if len(swift_out) != len(lines) or len(rust_out) != len(lines):
    print("a program stopped early", len(swift_out), len(rust_out), len(lines))
    print(swift_err[-1500:], rust_err[-1500:])
    sys.exit(1)
differing = [index for index, (left, right) in enumerate(zip(swift_out, rust_out)) if left != right]
again = [run(str(swift), [lines[index] for index in differing])[0] for _ in range(12)]
unstable = {position for position, index in enumerate(differing) if len({swift_out[index], *(each[position] for each in again)}) > 1}
shown = 0
not_yet = 0
for position, index in enumerate(differing):
    if position in unstable:
        continue
    if rust_out[index] == "!unsupportedFormat" and not args.strict:
        not_yet += 1
        continue
    mode, limit, data, files = cases[index]
    shown += 1
    if shown <= 10:
        print("DIFFERENT", mode, limit, len(data), "swift", swift_out[index][:60], "rust", rust_out[index][:60])
        path = out / f"diff{shown}.bin"
        path.write_bytes(data)
        if mode != "layer" and not swift_out[index].startswith("!") and not rust_out[index].startswith("!"):
            one, two = base64.b64decode(swift_out[index]), base64.b64decode(rust_out[index])
            at = next((place for place, (left, right) in enumerate(zip(one, two)) if left != right), min(len(one), len(two)))
            print("  payload bytes", len(one), len(two), "first difference at", at, "swift", one[max(0, at - 8):at + 16].hex(), "rust", two[max(0, at - 8):at + 16].hex())
            if len(one) == len(two):
                words = [(struct.unpack("<i", one[place:place + 4])[0], struct.unpack("<i", two[place:place + 4])[0]) for place in range(0, len(one) - 3, 4)]
                distances = [abs(left - right) for left, right in words if left != right]
                print("  words differing", len(distances), "of", len(words), "largest distance in last places", max(distances) if distances else 0)
        if mode == "layer":
            one = subprocess.run([str(swift), "dump", str(path)], capture_output=True, text=True).stdout.split("\n")
            two = subprocess.run([str(rust), "dump", str(path)], capture_output=True, text=True).stdout.split("\n")
            for number, (first, second) in enumerate(zip(one, two)):
                if first != second:
                    print("  line", number, "\n   swift:", first[:300], "\n   rust: ", second[:300])
                    break
histogram = {}
for answer in swift_out[:len(cases)]:
    key = answer if answer.startswith("!") else "payload"
    histogram[key] = histogram.get(key, 0) + 1
print("answers of Swift:", ", ".join(f"{key} {value}" for key, value in sorted(histogram.items())))
tally = {}
for position, index in enumerate(differing):
    if position in unstable:
        continue
    key = cases[index][0]
    tally[key] = tally.get(key, 0) + 1
if tally:
    print("differences by input form:", ", ".join(f"{key} {value}" for key, value in sorted(tally.items())))
print(f"inputs {len(cases)}, comparisons {len(cases)}, differences {shown}, refused as not yet in the crate {not_yet}, inputs where Swift itself answers differently from run to run (dictionary order) {len(unstable)}")
if shown:
    sys.exit(1)

if args.record:
    def fingerprint(answer):
        if answer.startswith("!"):
            return answer
        data = base64.b64decode(answer)
        state = 0xcbf29ce484222325
        for byte in data:
            state = ((state ^ byte) * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF
        return f"{len(data)}:{state:016x}"

    equal = [index for index in range(len(cases)) if swift_out[index] == rust_out[index] and index not in set(differing)]
    chosen = []
    pick = random.Random(77)
    errors, accepted = {}, {}
    for index in equal:
        mode, limit, data, files = cases[index]
        if mode == "layer":
            continue
        if swift_out[index].startswith("!"):
            if len(data) + sum(len(content) for _, content in files) <= 2500:
                errors.setdefault(swift_out[index], []).append(index)
        elif len(data) + sum(len(content) for _, content in files) <= 6000:
            accepted.setdefault(mode, []).append(index)
    for kind in errors:
        chosen += pick.sample(errors[kind], min(len(errors[kind]), 6))
    for mode in accepted:
        chosen += pick.sample(accepted[mode], min(len(accepted[mode]), 30))
    if not chosen:
        parser.error("no payload answers matched the recording criteria")
    records = []
    for index in sorted(set(chosen)):
        mode, limit, data, files = cases[index]
        names = ",".join(f"{name.encode().hex()}:{content.hex()}" for name, content in files)
        records.append(f"{mode}\t{limit}\t{data.hex()}\t{names}\t{fingerprint(swift_out[index])}\n")
    check_record(args.record)
    args.record.write_text("".join(records), encoding="utf-8")
    print(f"recorded {len(records)} answers in {args.record}")
