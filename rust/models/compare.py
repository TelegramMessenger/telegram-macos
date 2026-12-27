import argparse
import base64
import gzip
import math
import os
import random
import re
import struct
import subprocess
import sys
from pathlib import Path

parser = argparse.ArgumentParser(description="Compare the Rust model readers with the Swift readers, byte for byte of the encoded payload or the error.")
parser.add_argument("out", type=Path, help="directory for build products")
parser.add_argument("--loom", type=Path, help="Loom sources at the pinned commit (Sources/LoomModelPayload, LoomSIMD, LoomPortableSIMD, LoomWireBytes)")
parser.add_argument("--random", type=int, default=100000, help="random damaged inputs")
parser.add_argument("--only", default="", help="comma list of groups: numbers,stl,ply,obj")
parser.add_argument("--record", type=Path, help="write a small set of inputs with the answers of Swift as tests/recorded.txt")
parser.add_argument("--save-inputs", type=Path, help="write the compressed corpus for replay")
DRIVER = r'''import Foundation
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
    guard Int64(data.count) <= limits.maxFileSize else { throw ModelReaderError.tooLarge }
    guard !data.isEmpty else { throw ModelReaderError.emptyModel }
    let bytes = [UInt8](data)
    var assembly = ModelAssembly(limits: limits, resources: resources)
    switch format {
    case "obj": try OBJReader.read(bytes, into: &assembly)
    case "stl": try STLReader.read(bytes, into: &assembly)
    case "ply": try PLYReader.read(bytes, into: &assembly)
    default: throw ModelReaderError.unsupportedFormat
    }
    return try assembly.payload()
}

func nowMs() -> Double {
    var time = timespec()
    clock_gettime(CLOCK_MONOTONIC, &time)
    return Double(time.tv_sec) * 1000 + Double(time.tv_nsec) / 1e6
}

let arguments = CommandLine.arguments
if arguments.count >= 4, arguments[1] == "bench" {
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
        if format == "N" {
            let raw = String(decoding: Data(base64Encoded: parts[1])!, as: UTF8.self)
            let fallback = String(decoding: Data(base64Encoded: parts[2])!, as: UTF8.self)
            print(Data(ModelNames.sanitize(raw, fallback: fallback, maxBytes: Int(parts[3])!).utf8).base64EncodedString())
            continue
        }
        if format == "F" || format == "D" {
            let text = String(decoding: Data(base64Encoded: parts[1])!, as: UTF8.self)
            if format == "F" {
                print(Float(text).map { String($0.bitPattern, radix: 16) } ?? "!")
            } else {
                print(Double(text).map { String($0.bitPattern, radix: 16) } ?? "!")
            }
            continue
        }
        let policy = limits(Int(parts[1])!)
        let data = Data(base64Encoded: parts[2])!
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

NOT_PLAIN = ("USD", "ModelReader.swift", "ModelReaderFiles.swift")


def build(out, loom, readers):
    out = Path(out).resolve()
    out.mkdir(parents=True, exist_ok=True)
    program = out / "swift-reference"
    inputs = [Path(__file__)] + list(Path(loom).glob("Sources/*/*.swift")) + list(Path(readers).glob("*.swift"))
    if program.exists() and all(path.stat().st_mtime < program.stat().st_mtime for path in inputs):
        return program
    swiftc = os.environ.get("SWIFTC", "swiftc")
    flags = ["-O", "-wmo", "-package-name", "loom", "-j", "8", "-module-cache-path", str(out / "modules")]
    sources = Path(loom) / "Sources"
    for module, needs in (("LoomPortableSIMD", []), ("LoomSIMD", ["LoomPortableSIMD"]), ("LoomWireBytes", []), ("LoomModelPayload", ["LoomWireBytes", "LoomSIMD", "LoomPortableSIMD"])):
        files = sorted((sources / module).glob("*.swift"))
        subprocess.run([swiftc, *flags, "-parse-as-library", "-emit-object", "-emit-module", "-module-name", module,
                        "-emit-module-path", out / f"{module}.swiftmodule", "-I", out, *files, "-o", out / f"{module}.o"], check=True, cwd=out)
    program = out / "swift-reference"
    driver = out / "main.swift"
    driver.write_text(DRIVER)
    files = [path for path in sorted(Path(readers).glob("*.swift")) if not path.name.startswith(NOT_PLAIN[0]) and path.name not in NOT_PLAIN[1:]]
    objects = [out / f"{name}.o" for name in ("LoomPortableSIMD", "LoomSIMD", "LoomWireBytes", "LoomModelPayload")]
    subprocess.run([swiftc, *flags, "-I", out, *files, driver, *objects, "-o", program], check=True, cwd=out)
    return program


args = parser.parse_args()
out = args.out.resolve()
crate = Path(__file__).resolve().parent

loom = args.loom or crate.parents[1] / "packages" / "Loom"
readers = crate.parents[1] / "packages/ModelPreviewUI/Sources/ModelPreviewReaders"
swift_program = build(out, loom, readers)
env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"), RUSTFLAGS="-C overflow-checks=on")
subprocess.run(["cargo", "build", "--release", "--offline", "--manifest-path", crate / "Cargo.toml", "--example", "swift_compare"], env=env, check=True)
rust_program = out / "target" / "release" / "examples" / "swift_compare"
groups = set(filter(None, args.only.split(","))) or {"numbers", "names", "stl", "ply", "obj"}
rng = random.Random(360)

cases = []

KNOWN_DIFFERENCE = """Swift answers differently on the Mac and on Linux for a few number texts: a capital "0X1.8P1", nan(abc), snan(5), -snan.
The crate refuses everywhere what the two systems do not agree on and no real file has: hexadecimal numbers, "nan" with a payload in
parentheses, and "snan". Plain decimal numbers, inf, infinity and nan in any case are read as Swift reads them on both systems."""
UNREAD = re.compile(rb"0[xX]|[nN][aA][nN]\(|[sS][nN][aA][nN]")

def refused_by_rule(text):
    head = text.split(b"\0")[0].lstrip(b"+-").lower()
    return head.startswith(b"0x") or head.startswith(b"snan") or head.startswith(b"nan(")

def add(fmt, data, policies=(0, 3), files=()):
    if UNREAD.search(data):
        return
    for policy in policies:
        cases.append((fmt, policy, data, tuple(files)))

pinned = []

def pin(fmt, data, policies=(0,), files=()):
    add(fmt, data, policies, files)
    pinned.extend((fmt, policy, data, tuple(files)) for policy in policies)

def pinned_corpus():
    tilted = "ply\nformat ascii 1.0\nelement vertex 6\nproperty float x\nproperty float y\nproperty float z\nelement face 2\nproperty list uchar int vertex_indices\nend_header\n"
    angle = math.radians(55)
    rows = ["0 0 0", "1 0 0", "0 1 0", "0 0 0", "0 1 0", "%f %f %f" % (-math.cos(angle), 0, math.sin(angle))]
    for degrees in (50, 55, 58, 62):
        angle = math.radians(degrees)
        rows[5] = "%.9f 0 %.9f" % (-math.cos(angle), math.sin(angle))
        pin("ply", (tilted + "\n".join(rows) + "\n3 0 1 2\n3 3 4 5\n").encode(), (0,))
    header = b"ply\nformat binary_little_endian 1.0\nelement vertex 3\nproperty float x\nproperty float y\nproperty float z\nelement face 1\nproperty list uchar uchar vertex_indices\nend_header\n"
    body = struct.pack("<9f", 0, 0, 0, 1, 0, 0, 0, 1, 0)
    pin("ply", header + body + bytes([3, 0, 1, 2]), (0, 3))
    pin("ply", header + body + bytes([3, 0, 1]), (0,))
    for triangles in (9, 10, 11, 12, 13):
        text = "solid t\n" + "facet normal 0 0 1\nvertex 0 0 0\nvertex 1 0 0\nvertex 0 1 0\nendfacet\n" * triangles
        pin("stl", text.encode(), (3,))
        pin("stl", stl_binary(triangles), (3,))
    quad = b"v 0 0 0\nv 1 0 0\nv 1 1 0\nf 1 2 3\nusemtl m\nmtllib a.mtl\n"
    for rough in ("5 1 1", "-2 0 0", "0.25 0 0", "0.25 1", "nan 0 0", "inf 0 0"):
        mtl = f"newmtl m\nroughness {rough}\nKd 2 -1 nan\n".encode()
        pin("obj", b"mtllib a.mtl\nusemtl m\nv 0 0 0\nv 1 0 0\nv 1 1 0\nf 1 2 3\n", (0,), [("a.mtl", mtl)])
    for index in ("1/1/1", "-1/-1/-1", "3//1", "1/", "1//", "1/2/3/4", "0", "4"):
        pin("obj", f"v 0 0 0\nv 1 0 0\nv 1 1 0\nvt 0 0\nvt 1 0\nvn 0 0 1\nf {index} 2 3\nf 1 2 3\n".encode(), (0,))
    for count in (3, 17, 40, 90):
        pin("ply", fan_ply(count), (0, 1))
    pin("obj", b"v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nvt 0 0\nvt 1 0.25\nf 1/1 2/2 3/1 4/2\nf 1 2 3\n", (0,))

def fan_ply(count):
    rows = ["0 0 0"] + ["%.6f %.6f %.6f" % (math.cos(i * 0.31), math.sin(i * 0.31), 3.0 * (i % 2)) for i in range(count + 1)]
    faces = ["3 0 %d %d" % (i + 1, i + 2) for i in range(count)]
    header = f"ply\nformat ascii 1.0\nelement vertex {len(rows)}\nproperty float x\nproperty float y\nproperty float z\nelement face {count}\nproperty list uchar int vertex_indices\nend_header\n"
    return (header + "\n".join(rows + faces) + "\n").encode()

def mutate(data, count):
    data = bytearray(data)
    for _ in range(count):
        if not data:
            data.append(rng.randrange(256))
            continue
        kind = rng.randrange(7)
        at = rng.randrange(len(data))
        if kind == 0:
            data[at] = rng.randrange(256)
        elif kind == 1:
            data[at] ^= 1 << rng.randrange(8)
        elif kind == 2:
            del data[at]
        elif kind == 3:
            data[at:at] = bytes([rng.choice(b" \n\r\t-+.e0123456789#/xXnNaAiIfF\x00\x80\xff")])
        elif kind == 4:
            end = min(len(data), at + rng.randrange(1, 40))
            data[at:at] = data[at:end]
        elif kind == 5:
            del data[at:min(len(data), at + rng.randrange(1, 40))]
        else:
            data[at:at + 4] = struct.pack("<f", rng.choice(SPECIAL))
    return bytes(data)

SPECIAL = [0.0, -0.0, 1.0, -1.0, 0.5, 1e-30, 1e-38, 1e-45, 1e30, 3.4e38, -3.4e38, math.inf, -math.inf, math.nan, 0.1, 100.0, 2.0 ** 24, 1.0000001]

def special():
    return rng.choice(SPECIAL) if rng.random() < 0.3 else rng.uniform(-10, 10)

def number_text(value=None):
    value = special() if value is None else value
    if not math.isfinite(value):
        return rng.choice(["nan", "NaN", "-nan", "inf", "-inf", "Infinity", "-NaN"]) if math.isnan(value) else rng.choice(["inf", "-inf", "1e999", "-1e999"])
    style = rng.randrange(9)
    if style == 0:
        return repr(value)
    if style == 1:
        return "%.6f" % value
    if style == 2:
        return "%.6e" % value
    if style == 3:
        return "%.9g" % value
    if style == 4:
        return "%+.3E" % value
    if style == 5:
        return "%de%d" % (round(value), rng.randrange(-3, 3))
    if style == 6:
        return "%.1f." % value if rng.random() < 0.5 else "%.4f" % value
    if style == 7:
        return "%.12e" % value
    return "%.20f" % value

def stl_binary(count, header=None, trailing=b"", declared=None):
    header = header if header is not None else rng.randbytes(80)
    body = b""
    for _ in range(count):
        values = [special() for _ in range(12)]
        if rng.random() < 0.4:
            values[0:3] = [0.0, 0.0, 0.0]
        body += struct.pack("<12fH", *values, rng.randrange(65536))
    return header + struct.pack("<I", count if declared is None else declared) + body + trailing

def stl_ascii(count, newline="\n", indent="  ", name="model"):
    lines = ["solid " + name]
    for _ in range(count):
        normal = " ".join(number_text() for _ in range(3))
        lines.append(f"{indent}facet normal {normal}")
        lines.append(f"{indent}{indent}outer loop")
        for _ in range(3):
            lines.append(f"{indent}{indent}{indent}vertex " + " ".join(number_text() for _ in range(3)))
        lines.append(f"{indent}{indent}endloop")
        lines.append(f"{indent}endfacet")
    lines.append("endsolid " + name)
    return newline.join(lines).encode() + (newline.encode() if rng.random() < 0.5 else b"")

def unit(count):
    return stl_binary(count, header=bytes(80))

def stl_corpus():
    plain = lambda *rows: struct.pack("<12fH", *rows, 0)
    triangle = plain(0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0)
    sample = bytes(80) + struct.pack("<I", 1) + triangle
    add("stl", sample, (0, 1, 2, 3))
    for end in range(len(sample) + 1):
        add("stl", sample[:end])
    for index in range(len(sample)):
        for value in (0, 1, 0x7f, 0x80, 0xff, rng.randrange(256)):
            add("stl", sample[:index] + bytes([value]) + sample[index + 1:], (0,))
    for count in (0, 1, 2, 3, 4, 7, 13, 41):
        add("stl", stl_binary(count))
        add("stl", stl_binary(count, header=b"solid " + bytes(74)))
        add("stl", stl_binary(count, trailing=b"x"))
    for declared in (0, 1, 2, 3, 100, 0xffffffff, 0x7fffffff, 0x4000000):
        add("stl", stl_binary(2, declared=declared))
    add("stl", bytes(83))
    add("stl", bytes(84))
    add("stl", b"solid")
    add("stl", b"   \n\t ")
    add("stl", b"solid x\n" * 3)
    for count in (0, 1, 2, 3, 5, 14):
        for newline in ("\n", "\r\n", "\r", "\n\n"):
            for indent in ("  ", "\t", ""):
                add("stl", stl_ascii(count, newline, indent), (0, 3))
    ascii_sample = stl_ascii(1)
    for end in range(len(ascii_sample) + 1):
        add("stl", ascii_sample[:end], (0,))
    for _ in range(args.random // 4):
        base = rng.choice([stl_ascii(rng.randrange(0, 4)), stl_binary(rng.randrange(0, 4)), sample])
        add("stl", mutate(base, rng.randrange(1, 6)), (rng.choice([0, 0, 3, 2]),))
    for text in ["solid a\nfacet normal 0 0 1\nvertex 0 0 0\nvertex 1 0 0\nvertex 0 1 0\nendfacet\n",
                 "solid a\nfacet\nvertex 0 0 0\nvertex 1 0 0\nvertex 0 1 0\nvertex 1 1 1\nendfacet\n",
                 "solid a\nendfacet\n", "solid a\nfacet normal a b c\nvertex 0 0 0\nvertex 1 0 0\nvertex 0 1 0\nendfacet",
                 "solid a\nfacet normal 0 0 1\nvertex 0 0\nendfacet", "solid a\n\tFACET\nvertex 0 0 0\n", "solid a\nvertex 1e400 0 0\nvertex 0 0 0\nvertex 1 1 1\nendfacet\n",
                 "solid a\nfacet normal 1e999 0 0\nvertex 0 0 0\nvertex 1 0 0\nvertex 0 1 0\nendfacet\n",
                 "solid a\r\nfacet normal 0 0 0\r\nvertex 0 0 0\r\nvertex 1 0 0\r\nvertex 0 1 0\r\nendfacet\r\n"]:
        add("stl", text.encode(), (0, 3))


PLY_TYPES = {"char": "b", "int8": "b", "uchar": "B", "uint8": "B", "short": "h", "int16": "h", "ushort": "H", "uint16": "H", "int": "i", "int32": "i", "uint": "I", "uint32": "I", "float": "f", "float32": "f", "double": "d", "float64": "d"}
PLY_RANGES = {"b": (-128, 127), "B": (0, 255), "h": (-32768, 32767), "H": (0, 65535), "i": (-2 ** 31, 2 ** 31 - 1), "I": (0, 2 ** 32 - 1)}

def ply_scalar(kind, code, small=False):
    if code in "fd":
        return special()
    low, high = PLY_RANGES[code]
    return rng.randrange(max(low, -3) if small else low, min(high, 12) if small else high + 1) if rng.random() < 0.9 else rng.choice([low, high, 0, 1, -1 if low < 0 else 0])

def ply_pack(enc, kind, value, ascii_text=None):
    code = PLY_TYPES[kind]
    if enc == "ascii":
        if code in "fd":
            return number_text(value)
        return str(int(value))
    order = "<" if enc == "binary_little_endian" else ">"
    if code == "f":
        value = struct.unpack("f", struct.pack("f", value))[0] if math.isfinite(value) or math.isnan(value) or True else value
    return struct.pack(order + code, value)

def ply_file(enc, elements, version="1.0", newline=b"\n"):
    header = [b"ply", b"format " + enc.encode() + b" " + version.encode()]
    body = []
    for name, count, props, rows in elements:
        header.append(f"element {name} {count}".encode())
        for prop, kind, counter in props:
            header.append((f"property list {counter} {kind} {prop}" if counter else f"property {kind} {prop}").encode())
    header.append(b"end_header")
    text = newline.join(header) + newline
    for name, count, props, rows in elements:
        for row in rows:
            cells = []
            for (prop, kind, counter), value in zip(props, row):
                if counter:
                    cells.append(ply_pack(enc, counter, len(value)))
                    cells.extend(ply_pack(enc, kind, item) for item in value)
                else:
                    cells.append(ply_pack(enc, kind, value))
            if enc == "ascii":
                text += " ".join(cells).encode() + newline
            else:
                text += b"".join(cells)
    return text

def random_ply():
    enc = rng.choice(["ascii", "binary_little_endian", "binary_big_endian"])
    kinds = list(PLY_TYPES)
    float_kinds = ["float", "double", "float32", "float64"]
    nverts = rng.randrange(0, 10)
    vprops = [(axis, rng.choice(float_kinds) if rng.random() < 0.85 else rng.choice(kinds), None) for axis in "xyz"]
    if rng.random() < 0.55:
        vprops += [(axis, rng.choice(float_kinds), None) for axis in ("nx", "ny", "nz")]
    if rng.random() < 0.3:
        vprops.append(("red", "uchar", None))
    if rng.random() < 0.15:
        vprops.append(("weights", rng.choice(float_kinds), rng.choice(["uchar", "int"])))
    if rng.random() < 0.05:
        vprops.pop(rng.randrange(len(vprops)))
    rng.shuffle(vprops) if rng.random() < 0.3 else None
    def cell(prop, kind, counter):
        code = PLY_TYPES[kind]
        if counter:
            return [ply_scalar(kind, code, True) for _ in range(rng.randrange(0, 3))]
        return ply_scalar(kind, code, prop in ("red",))
    vrows = [[cell(*prop) for prop in vprops] for _ in range(nverts)]
    elements = [("vertex", nverts, vprops, vrows)]
    face_name = rng.choice(["vertex_indices", "vertex_indices", "vertex_index", "other"])
    counter = rng.choice(["uchar", "uchar", "int", "uint8", "short", "uint", "float"])
    index_kind = rng.choice(["int", "uint", "uchar", "int32", "short", "float", "double"])
    faces = []
    for _ in range(rng.randrange(0, 9)):
        size = rng.choice([3, 3, 3, 3, 4, 4, 5, 6, 0, 1, 2, 7, 12])
        high = nverts + (2 if rng.random() < 0.15 else 0)
        row = [rng.randrange(-1 if rng.random() < 0.1 else 0, max(high, 1)) for _ in range(size)]
        if index_kind in ("uchar",):
            row = [max(0, value) for value in row]
        faces.append([row])
    fprops = [(face_name, index_kind, counter)]
    if rng.random() < 0.2:
        fprops.insert(0, ("flags", "uchar", None))
        faces = [[rng.randrange(256)] + row for row in faces]
    elements.append(("face", len(faces), fprops, faces))
    if rng.random() < 0.2:
        strips = [[[rng.choice([-1, -1] + list(range(max(nverts, 1)))) for _ in range(rng.randrange(0, 9))]] for _ in range(rng.randrange(0, 3))]
        elements.append(("tristrips", len(strips), [("vertex_indices", "int", "int")], strips))
    if rng.random() < 0.15:
        extra = [[ply_scalar("int", "i", True)] for _ in range(2)]
        elements.insert(rng.randrange(len(elements) + 1), ("edge", 2, [("v", "int", None)], extra))
    try:
        return ply_file(enc, elements, newline=rng.choice([b"\n", b"\n", b"\r\n"]))
    except struct.error:
        return ply_file("ascii", elements)

def grid_ply(side, enc, normals):
    props = [(axis, "float", None) for axis in "xyz"] + ([(axis, "float", None) for axis in ("nx", "ny", "nz")] if normals else [])
    rows = []
    for j in range(side + 1):
        for i in range(side + 1):
            z = math.sin(i * 0.7) * math.cos(j * 0.5)
            rows.append([i, j, z] + ([0.0, 0.0, 1.0] if normals else []))
    faces = []
    for j in range(side):
        for i in range(side):
            a = j * (side + 1) + i
            faces.append([[a, a + 1, a + side + 2, a + side + 1]] if (i + j) % 3 else [[a, a + 1, a + side + 2]])
            if not (i + j) % 3:
                faces.append([[a, a + side + 2, a + side + 1]])
    return ply_file(enc, [("vertex", len(rows), props, rows), ("face", len(faces), [("vertex_indices", "int", "uchar")], faces)])

def ply_corpus():
    base = grid_ply(2, "binary_little_endian", False)
    add("ply", base, (0, 1, 2, 3))
    for end in range(0, len(base) + 1, 1):
        add("ply", base[:end], (0,))
    for enc in ("ascii", "binary_little_endian", "binary_big_endian"):
        for normals in (False, True):
            for side in (1, 2, 5, 9):
                add("ply", grid_ply(side, enc, normals), (0, 3))
    header_text = base[:base.index(b"end_header") + 11]
    for _ in range(args.random // 6):
        source = rng.choice([base, header_text + base[len(header_text):], random_ply()])
        add("ply", mutate(source, rng.randrange(1, 4)), (rng.choice([0, 0, 3, 2]),))
    for _ in range(args.random // 3):
        add("ply", random_ply(), (rng.choice([0, 0, 3, 1]),))
    for count in ("4294967295", "99999999999999999999", "-1", "+3", "0", "16777216"):
        add("ply", f"ply\nformat ascii 1.0\nelement vertex {count}\nproperty float x\nproperty float y\nproperty float z\nend_header\n".encode(), (0, 3))
    for text in ["ply\nformat ascii 1.0\nelement vertex 3\nproperty float x\nproperty float y\nproperty float z\nelement face 1\nproperty list uchar int vertex_indices\nend_header\n0 0 0\n1 0 0\n0 1 0\n3 0 1 2\n",
                 "ply\nformat ascii 1.0\nformat ascii 1.0\nend_header\n", "ply\nformat binary_little_endian 1.0\nend_header\n", "ply \n", "\nply\n", "ply\nformat ascii\nformat\nend_header\n",
                 "ply\nformat ascii 1.0\nproperty float x\nend_header\n", "ply\nformat ascii 1.0\nelement vertex 1\nproperty float x\nproperty float y\nproperty float z\nend_header\n1e5 2. 0x1p2\n"]:
        add("ply", text.encode(), (0, 3))


def random_mtl():
    names = ["red", "blue", "tex", "mat 1", "Ünï", "a\tb", "x"]
    lines = []
    for _ in range(rng.randrange(0, 8)):
        kind = rng.randrange(7)
        if kind == 0:
            lines.append("newmtl " + rng.choice(names) + rng.choice(["", " ", "  "]))
        elif kind == 1:
            lines.append("Kd " + " ".join(number_text(rng.random() * rng.choice([1, 1, 3, -1])) for _ in range(rng.randrange(0, 4))))
        elif kind == 2:
            lines.append("map_Kd " + " ".join(rng.choice(["a.png", "-s", "b.png", "dir/c.png", "missing.png"]) for _ in range(rng.randrange(0, 3))))
        elif kind == 3:
            lines.append("roughness " + " ".join(number_text(rng.random()) for _ in range(rng.randrange(0, 5))))
        elif kind == 4:
            lines.append(rng.choice(["# comment", "", "Ks 1 1 1", "newmtl", "Kd 0.5 \\", "  Kd   1 0 0  # c"]))
        else:
            lines.append("newmtl " + rng.choice(names))
    return rng.choice(["\n", "\r\n"]).join(lines).encode()

def random_obj():
    nv = rng.randrange(0, 9)
    lines = []
    if rng.random() < 0.5:
        lines.append("mtllib " + rng.choice(["mat.mtl", "mat.mtl", "other.mtl", "mat.mtl  "]))
    def maybe(text):
        return text if rng.random() < 0.9 else text + " " + number_text()
    for _ in range(nv):
        count = rng.choice([3, 3, 3, 3, 2, 4, 1])
        lines.append("v " + " ".join(number_text() for _ in range(count)))
    for _ in range(rng.choice([0, 0, nv])):
        lines.append("vn " + " ".join(number_text() for _ in range(rng.choice([3, 3, 3, 2, 4]))))
    for _ in range(rng.choice([0, 0, nv])):
        lines.append("vt " + " ".join(number_text() for _ in range(rng.choice([2, 2, 2, 1, 3]))))
    for _ in range(rng.randrange(0, 8)):
        if rng.random() < 0.3:
            lines.append("usemtl " + rng.choice(["red", "blue", "tex", "mat 1", "none", "x", "red "]))
        size = rng.choice([3, 3, 3, 4, 4, 5, 6, 2, 7, 1, 0])
        style = rng.randrange(6)
        def one():
            vi = rng.randrange(-nv - 1 if rng.random() < 0.1 else 1, (nv + 2 if rng.random() < 0.15 else nv + 1) + (nv == 0))
            if rng.random() < 0.03:
                vi = rng.choice([0, 99999999999, -99999999999, "abc", "1e2"])
            ni, ti = rng.randrange(-3, nv + 2), rng.randrange(-3, nv + 2)
            return [str(vi), f"{vi}/{ti}", f"{vi}//{ni}", f"{vi}/{ti}/{ni}", f"{vi}/", str(vi) + "/" + str(ti) + "/" + str(ni) + "/9"][style if rng.random() < 0.85 else rng.randrange(6)]
        lines.append("f " + " ".join(one() for _ in range(size)))
        if rng.random() < 0.1:
            lines.append(rng.choice(["# c", "", "o name", "g name", "s off", "f 1 2 \\\n 3", "v 1 2 \\", "vn 0 0 1 # tail", "usemtl"]))
    return rng.choice(["\n", "\n", "\r\n", "\r"]).join(lines).encode() + rng.choice([b"", b"\n"])

def obj_files():
    files = [("mat.mtl", random_mtl())]
    for name in ("a.png", "b.png", "dir/c.png"):
        if rng.random() < 0.7:
            files.append((name, rng.randbytes(rng.randrange(0, 12))))
    return files

def obj_corpus():
    quad = b"v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nf 1 2 3 4\n"
    add("obj", quad, (0, 1, 2, 3))
    for end in range(len(quad) + 1):
        add("obj", quad[:end], (0,))
    mtl = b"newmtl red\nKd 1 0 0\nmap_Kd a.png\nroughness 0.5 0 0\nnewmtl blue\nKd 0 0 1\n"
    textured = b"mtllib mat.mtl\nv 0 0 0\nv 1 0 0\nv 1 1 0\nvt 0 0\nvt 1 0\nvt 1 1\nvn 0 0 1\nusemtl red\nf 1/1/1 2/2/1 3/3/1\nusemtl blue\nf 1 2 3\nf 3/1 2/2 1/3\n"
    files = [("mat.mtl", mtl), ("a.png", bytes([2, 2, 10, 20, 30, 40]))]
    add("obj", textured, (0, 1, 3), files)
    for end in range(len(textured) + 1):
        add("obj", textured[:end], (0,), files)
    for _ in range(args.random // 3):
        add("obj", random_obj(), (rng.choice([0, 0, 3, 1]),), obj_files())
    for _ in range(args.random // 6):
        base = rng.choice([quad, textured, random_obj()])
        add("obj", mutate(base, rng.randrange(1, 4)), (rng.choice([0, 0, 3, 2]),), files if rng.random() < 0.5 else obj_files())
    for _ in range(300):
        mtl = random_mtl()
        add("obj", textured, (0,), [("mat.mtl", mtl), ("a.png", rng.randbytes(8))])
        add("obj", textured, (3,), [("mat.mtl", mutate(mtl, 2)), ("a.png", rng.randbytes(8))])

number_corpus = []

def number_cases():
    alphabet = ["0", "1", "5", "9", ".", "e", "E", "+", "-", "0x", "p", "P", "a", "f", "F", "nan", "inf", "(", ")", "_", "snan", "infinity", "\x00", "\x80", "7", "8", "x"]
    words = ["1e999", "-1e999", "1e-999", "0x1p3", "0X1.8P1", "0x1", "0x", "0x.8", "inf", "nan", "nan(0x1)", "nan(1)", "nan(abc)", "nan()", "snan", "snan(5)", "-snan", "SNAN", "1e", "1.", "-.5", ".", "+1", "1\x00abc", "\x00", "",
             "3.4028235e38", "3.4028236e38", "3.40282357e38", "1.4e-45", "7e-46", "0x1p-149", "0x1p-150", "0x1.8p-150", "0x1p128", "0x1.fffffep127", "0x1.ffffffp127", "0x1.fffffffffffffp1023", "0x1p-1074", "0x1p-1075", "0x1.8p-1075", "1e-46", "2.2250738585072014e-308", "5e-324", "2e-324", "1.7976931348623157e308", "1.7976931348623159e308",
             "16777217", "0.1", "8.5e-5", "1.00000017881393432617187499", "1.00000017881393432617187501", "33554431", "0x1.00000100000000000000000001p0", "0x10000000000000001p0", "0xfffffffffffffffffffffp-30", "0x.0000001p-100"]
    for word in words:
        number_corpus.append(word.encode("latin1"))
    for _ in range(args.random):
        kind = rng.randrange(4)
        if kind == 0:
            text = "".join(rng.choice(alphabet) for _ in range(rng.randrange(1, 9)))
        elif kind == 1:
            text = rng.choice(["", "-", "+"]) + "".join(rng.choice("0123456789") for _ in range(rng.randrange(0, 25))) + (("." + "".join(rng.choice("0123456789") for _ in range(rng.randrange(0, 25)))) if rng.random() < 0.7 else "") + (rng.choice("eE") + rng.choice(["", "-", "+"]) + str(rng.randrange(0, 400)) if rng.random() < 0.4 else "")
        elif kind == 2:
            text = rng.choice(["", "-"]) + "0" + rng.choice("xX") + "".join(rng.choice("0123456789abcdefABCDEF") for _ in range(rng.randrange(0, 22))) + ("." + "".join(rng.choice("0123456789abcdef") for _ in range(rng.randrange(0, 22))) if rng.random() < 0.6 else "") + (rng.choice("pP") + rng.choice(["", "-", "+"]) + str(rng.randrange(0, 1200)) if rng.random() < 0.8 else "")
        else:
            text = rng.choice(["", "-", "+"]) + rng.choice(["nan", "NAN", "snan", "inf", "Infinity"]) + (("(" + "".join(rng.choice("0123456789abcdefxX_g ") for _ in range(rng.randrange(0, 12))) + ")") if rng.random() < 0.6 else "")
        number_corpus.append(text.encode("latin1"))

def name_cases():
    pieces = ["a", "B", "x/y", "\\", "/", " ", "\t", "\n", "\u0000", "\u007f", "\u0085", "\u00ad", "\u200b", "\u200e", "\ufeff", "\u2028", "é", "e\u0301", "漢字", "😀", "\u3000", "\u1680", "\u180e", "\u2060", "\U000e0001", "_", "clip", "\U00010000"]
    for _ in range(args.random // 4):
        raw = "".join(rng.choice(pieces) for _ in range(rng.randrange(0, 9)))
        fallback = rng.choice(["", "clip_0", "joint_3", "z"] + [rng.choice(pieces)])
        yield raw, fallback, rng.choice([0, 1, 2, 3, 4, 5, 8, 128, 256])

def run(program, lines, environment=None):
    return subprocess.run([program], input="".join(lines), text=True, capture_output=True, check=True, errors="replace", env=environment).stdout.split("\n")[:-1]

total = accepted = 0
by_format = {}
if "numbers" in groups:
    number_cases()
    ref_lines, new_lines = [], []
    for kind in "FD":
        for item in number_corpus:
            ref_lines.append(f"{kind} {base64.b64encode(item).decode()}\n")
            new_lines.append(f"{kind} {item.hex()}\n")
    ref, new = run(swift_program, ref_lines), run(rust_program, new_lines)
    if not (len(ref) == len(new) == len(ref_lines)):
        raise SystemExit(f"numbers: incomplete answers {len(ref)} {len(new)} {len(ref_lines)}")
    by_rule = 0
    for index, (old, now) in enumerate(zip(ref, new)):
        item = number_corpus[index % len(number_corpus)]
        if refused_by_rule(item):
            by_rule += 1
            if now != "!":
                raise SystemExit(f"numbers: {item!r} must be refused, Rust answered {now}")
        elif old != now:
            kind = "Float" if index < len(number_corpus) else "Double"
            raise SystemExit(f"{kind} of {item!r}: Swift {old}, Rust {now}")
    print(f"numbers: {len(number_corpus)} texts as Float and as Double, zero differences; {by_rule // 2} texts refused by rule (known difference between Mac and Linux)")

if "names" in groups:
    items = list(name_cases())
    ref = run(swift_program, [f"N {base64.b64encode(raw.encode()).decode()} {base64.b64encode(fallback.encode()).decode()} {limit}\n" for raw, fallback, limit in items])
    new = run(rust_program, [f"N {raw.encode().hex()} {fallback.encode().hex()} {limit}\n" for raw, fallback, limit in items])
    for item, old, now in zip(items, ref, new):
        if base64.b64decode(old).hex() != now:
            raise SystemExit(f"names {item!r}: Swift {base64.b64decode(old)!r}, Rust {bytes.fromhex(now)!r}")
    print(f"names: {len(items)} texts, zero differences")

if groups & {"stl", "ply", "obj"}:
    if "stl" in groups:
        stl_corpus()
    if "ply" in groups:
        ply_corpus()
    pinned_corpus()
    if "obj" in groups:
        obj_corpus()
    ref_lines, new_lines = [], []
    for fmt, policy, data, files in cases:
        extra = "".join(f" {path.encode().hex()}={base64.b64encode(content).decode()}" for path, content in files)
        extra_hex = "".join(f" {path.encode().hex()}={content.hex()}" for path, content in files)
        ref_lines.append(f"{fmt} {policy} {base64.b64encode(data).decode()}{extra}\n")
        new_lines.append(f"{fmt} {policy} {data.hex()}{extra_hex}\n")
    if args.save_inputs:
        with gzip.open(args.save_inputs, "wt", encoding="ascii") as corpus:
            corpus.writelines(ref_lines)
    ref = run(swift_program, ref_lines)
    for threads in (0, 3, 7) if "stl" in groups else (0,):
        new = run(rust_program, new_lines, dict(os.environ, MODELS_THREADS=str(threads)))
        if not (len(ref) == len(new) == len(cases)):
            raise SystemExit(f"incomplete answers: Swift {len(ref)}, Rust {len(new)}, inputs {len(cases)}")
        for case, old, now in zip(cases, ref, new):
            expected = old if old.startswith("!") else base64.b64decode(old).hex()
            if now != expected:
                fmt, policy, data, files = case
                (out / "difference.input").write_bytes(data)
                limit = min(len(now), len(expected))
                at = next((i for i in range(limit) if now[i] != expected[i]), limit)
                raise SystemExit(f"{fmt} policy {policy} threads {threads} differs at character {at}: Swift {expected[at:at + 40]!r} (length {len(expected)}), Rust {now[at:at + 40]!r} (length {len(now)}); input in {out / 'difference.input'}")
            accepted += threads == 0 and not old.startswith("!")
            if threads == 0:
                by_format[case[0]] = by_format.get(case[0], 0) + (not old.startswith("!"))
        total += len(cases)
    if args.record:
        def fingerprint(data):
            value = 0xcbf29ce484222325
            for byte in data:
                value = ((value ^ byte) * 0x100000001b3) & 0xffffffffffffffff
            return f"{len(data)}:{value:016x}"
        picked = {}
        wanted = set(pinned)
        for case, old in zip(cases, ref):
            if case in wanted:
                picked.setdefault(("pinned", False), []).append((case, old))
                continue
            fmt, policy, data, files = case
            if len(data) <= 420 and sum(len(content) for _, content in files) <= 200:
                picked.setdefault((fmt, old.startswith("!")), []).append((case, old))
        record = random.Random(7)
        lines = []
        for key in sorted(picked):
            group = picked[key]
            record.shuffle(group)
            seen = {}
            for (fmt, policy, data, files), old in group:
                answer = old if old.startswith("!") else fingerprint(base64.b64decode(old))
                if key[0] != "pinned" and (seen.get(answer, 0) >= 3 or sum(seen.values()) >= (45 if key[1] else 70)):
                    continue
                seen[answer] = seen.get(answer, 0) + 1
                packed = ",".join(f"{path.encode().hex()}:{content.hex()}" for path, content in files)
                lines.append(f"{fmt}\t{policy}\t{data.hex()}\t{packed}\t{answer}")
        args.record.write_text("\n".join(lines) + "\n")
        print(f"recorded {len(lines)} cases")
    print(f"{len(cases)} inputs, {total} comparisons (Rust runs with 3 and 7 threads too where text is split), {accepted} accepted, {len(cases) - accepted} refused, zero differences")
    print("accepted by format:", ", ".join(f"{name} {count} of {sum(1 for case in cases if case[0] == name)}" for name, count in sorted(by_format.items())))
