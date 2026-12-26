import argparse
import base64
import hashlib
from pathlib import Path
import random
import re
from statistics import median
import struct
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
from compare import HERE, ROOT, build, read_record
from corpus import classic, ROOT as CATALOG, TREE, samples
from page_reference import reference

FONTS = ROOT / "skins/OfficialSkins/Fonts"
REGULAR = (FONTS / "OpenSans-Regular.ttf").read_bytes()
GOLDEN = HERE / "tests/fonts.txt"


def sized(data):
    return struct.pack("<I", len(data)) + data


def record(pdf, codes, work=1 << 31, stop=0, held=0):
    return struct.pack("<III", work, stop, held) + sized(pdf) + sized(codes)


def stream(data, fields=b""):
    return b"<<" + fields + b"/Length %d>>\nstream\n" % len(data) + data + b"\nendstream"


def document(info, *objects):
    page = b"<</Type/Page/Parent 2 0 R/Resources<</Font<</F<<" + info + b">>>>>>>>"
    return classic([CATALOG, TREE, page, *objects])


def embedded(data, keyed=False, extra=b""):
    face = b"/FontDescriptor<</FontFile2 4 0 R>>" + extra
    if keyed:
        face = b"/Subtype/Type0/Encoding/Identity-H/DescendantFonts[<<" + face + b">>]"
    return document(face, stream(data))


def tables(data):
    for i in range(int.from_bytes(data[4:6], "big")):
        tag, offset, size = struct.unpack_from(">4s4xII", data, 12 + i * 16)
        yield tag, data[offset:offset + size]


def sfnt(parts):
    header = bytearray(struct.pack(">I H 6x", 65536, len(parts)))
    tail = bytearray()
    for tag, table in sorted(parts.items()):
        header.extend(struct.pack(">4s4xII", tag, 12 + len(parts) * 16 + len(tail), len(table)))
        tail.extend(table)
    return header + tail


def many_glyphs(n):
    parts = dict(tables(REGULAR))
    size = 4 if int.from_bytes(parts[b"head"][50:52], "big") == 1 else 2
    count = int.from_bytes(parts[b"maxp"][4:6], "big")
    offsets = [int.from_bytes(parts[b"loca"][i*size:i*size+size], "big") * (4 // size) for i in range(count+1)]
    glyphs = [parts[b"glyf"][a:b] for a, b in zip(offsets, offsets[1:]) if b-a >= 10 and 0 < parts[b"glyf"][a+1] < 5
              and parts[b"glyf"][a] == 0]
    loca = bytearray()
    data = bytearray()
    for i in range(n):
        loca.extend(struct.pack(">I", len(data)))
        data.extend(glyphs[i % len(glyphs)])
    parts[b"loca"] = loca + struct.pack(">I", len(data))
    parts[b"glyf"] = data
    parts[b"maxp"] = struct.pack(">4xH", n)
    parts[b"head"] = parts[b"head"][:50] + b"\0\1"
    return sfnt(parts)


def ids(n):
    return struct.pack(">" + "H"*n, *range(n))


def measure(work, programs):
    timer = ["/usr/bin/time", "-f", "%M"] if sys.platform == "linux" else []
    path = work / "bench.bin"
    for kind, counts in (("letters", (5000, 50000, 500000)), ("glyphs", (1000, 4000, 8000))):
        for n in counts:
            if kind == "letters":
                line = b"On the quick brown fox, 13579. "
                codes = (line * (n//len(line)+1))[:n]
                pdf = embedded(REGULAR)
            else:
                codes = ids(n)
                pdf = embedded(many_glyphs(n), True)
            path.write_bytes(sized(b"") + record(pdf, codes))
            times = {p: [] for p in programs}
            results = set()
            for _ in range(9):
                for prog, rows in times.items():
                    proc = subprocess.run(timer + [prog, path], check=True, capture_output=True, text=True)
                    total, left, ns = map(int, proc.stdout.split())
                    results.add((total, left))
                    rows.append((ns/1e6, int(proc.stderr)/1024 if timer else None))
            if len(results) != 1 or not total:
                raise ValueError(results)
            for prog, rows in times.items():
                ms, memory = zip(*rows)
                rss = f"{median(memory):.3f} MiB" if timer else ""
                print(kind, n, prog.name, f"{median(ms):.3f} ms", rss, total, left, flush=True)

def type_one(program, sub=b""):
    plain = b"xxxx/lenIV -1 def " + sub + b"/CharStrings 1 dict /A %d RD " % len(program) + program + b" ND"
    data = bytearray(b"%!PS\n/Encoding StandardEncoding def eexec ")
    key = 55665
    for b in plain:
        code = b ^ (key >> 8)
        data.append(code)
        key = ((key + code)*52845 + 22719) & 65535
    return data


def compact(original, program, sub=b""):
    header = bytearray(original[:49])
    if sub:
        index = struct.pack(">HBBB", 1, 1, 1, 1+len(sub)) + sub
        extra = len(index)-2
        for at in (original.index(b"\x1d\0\0\0\x2e")+4, original.index(b"\x1d\0\0\0\x31")+4):
            header[at] += extra
        header[44:46] = index
    return header + struct.pack(">HBHHH", 2, 2, 1, 2, len(program)+2) + b"\x0e" + program


def fixtures():
    tests = ROOT / "packages/DocumentXPC/Tests/DocumentPDFTests/PDFFontTests.swift"
    return {name: base64.b64decode(data) for name, data in
            re.findall(r'private static let (\w+) = "([^"]+)"', tests.read_text(encoding="utf-8"))}


def cases():
    rng = random.Random(4529)
    all_bytes = bytes(range(256))
    for pdf in (document(b"/Subtype/Type3"), document(b"/Subtype/Type0/Encoding/Identity-H")):
        yield "empty", record(pdf, b"\0")
    for name, pdf in samples():
        if b"/Font" in pdf:
            codes = ids(256) if b"/Type0" in pdf else all_bytes
            if b"/GBK-EUC" in pdf:
                codes = b"A"
            yield "samples", record(pdf, codes)
    for family in ("Regular", "Italic", "SemiBold", "SemiBoldItalic"):
        font = (FONTS / f"OpenSans-{family}.ttf").read_bytes()
        n = int.from_bytes(dict(tables(font))[b"maxp"][4:6], "big")
        yield "glyphs", record(embedded(font, True), ids(n))
        yield "metrics", record(embedded(font), all_bytes)
    for name in (b"Courier-Bold", b"ABC+Times-DemiItalic", b"Symbol", b"ZapfDingbats", b"Arial", b"Consolas"):
        yield "style", record(document(b"/BaseFont/"+name), all_bytes)
    for encoding in (b"MacRoman", b"WinAnsi", b"Standard", b"Custom"):
        for differences in (b"", b"/Differences[32/A/B 66/space 124/u1F600 /uni0041.alt 255/z 512/q]"):
            info = b"/Encoding<</BaseEncoding/" + encoding + b"Encoding" + differences + b">>"
            yield "encoding", record(document(info + b"/Widths[150 0 600]/FirstChar 65"), all_bytes)
    widths = b"/W[-1 3 200 5[300 600 1100] 256 259 222]/W2[0 5 -800 200 500 6[-999 40 800]]/DW2[600 -700]"
    cmap = (b"<00> <7f> <8140> <82fe> endcodespacerange <8140> <82fe> 100 <8142> <8145> 5 endcidrange "
            b"<8143> -5 endcidchar /WMode 1 def")
    text = b"1 4 <0041FFFF> 1 4 <0020> 5 7 [<0042ff> /u1F600 <d800>] endbfrange 3 /Omega 4 <41> 8 <> endbfchar"
    def mapped(name, source=cmap, unicode=text, fields=b"/UseCMap 4 0 R"):
        return document(b"/Subtype/Type0/Encoding " + name + b"/ToUnicode 5 0 R/DescendantFonts[<<" + widths + b">>]",
                        stream(source, fields), stream(unicode))
    for coding in (b"/Identity-H", b"/Identity-V", b"/UniJIS-UCS2-H", b"/UTF16-V", b"/Mixed-V", b"4 0 R"):
        yield "maps", record(mapped(coding), ids(300)+b"\x81\x42\x81\x43\xff")
    faces = fixtures()
    regular = faces["trueType"]
    parts = dict(tables(regular))
    parts[b"glyf"] = struct.pack(">h8xHHhh", -1, 3, 1, 0, 0)
    parts[b"loca"] = struct.pack(">HHH", 0, 0, 9)
    yield "recursive", record(embedded(sfnt(parts)), b"A")
    yield "recursive", record(embedded(type_one(bytes([139,10,14]), b"dup 0 3 RD \x8b\x0a\x0b NP ")), b"A")
    yield "recursive", record(embedded(compact(faces["compact"], bytes([32,29,14]), bytes([32,29,11]))), b"A")
    yield "opentype", record(embedded(sfnt({b"CFF ": faces["compact"]})), all_bytes)
    for offset in range(12, 124, 16):
        for delta in (8, 12):
            data = bytearray(regular)
            struct.pack_into(">I", data, offset+delta, 0xffffffff)
            yield "outside", record(embedded(data), b"\0A")
    for face, data in faces.items():
        keyed = face == "keyed"
        codes = b"\0\0\0\1\0\5" if keyed else b"\0\x01 A\xff"
        for i in range(len(data)):
            yield "damage", record(embedded(data[:i], keyed), codes)
            yield "damage", record(embedded(data[:i]+bytes([data[i]^255])+data[i+1:], keyed), codes)
        for amount in (0, 1, 65535, 65536, 65537, 65792, 66000, 68000, 1 << 20):
            yield "work", record(embedded(data, keyed), codes, amount)
        for remaining in (0, 1, 256, 4096, 8192, 16384, 65536):
            yield "held", record(embedded(data, keyed), codes, held=(512<<20)-remaining)
        yield "stopped", record(embedded(data, keyed), codes, stop=1)
    yield "cache", record(document(b"/Subtype/Type0/Encoding/Identity-V"), ids(17000) + ids(16))
    yield "cache", record(embedded(many_glyphs(8000), True), ids(8000) + ids(30))
    yield "range", record(mapped(b"4 0 R", b"<00> <FF> " * 300 + b"endcodespacerange"), all_bytes)
    yield "range", record(mapped(b"4 0 R", b"0 1 " * (1 << 19) + b"endcidchar"), b"A")
    yield "range", record(mapped(b"4 0 R", b"<00> <ff> 1 " * (1 << 18) + b"endcidrange x",
                                 fields=b""), b"A")
    yield "range", record(mapped(b"4 0 R", b"<00> <ff> 1 " * (1 << 17) + b"endcidrange x",
                                 fields=b""), b"A", stop=2)
    for i in range(100000):
        choice = i % 8
        if choice < 4:
            face = ("trueType", "typeOne", "compact", "keyed")[choice]
            data = bytearray(faces[face])
            for _ in range(rng.randrange(1, 6)):
                data[rng.randrange(len(data))] ^= rng.randrange(1, 256)
            pdf = embedded(data, choice == 3)
        elif choice == 4:
            data = bytearray(rng.choice([cmap, text]))
            data[rng.randrange(len(data))] = rng.randrange(256)
            pdf = mapped(b"4 0 R", data, data, b"/WMode 1")
        else:
            program = bytes(rng.choice((rng.randrange(32,247), rng.randrange(32), 139, 140, 141))
                            for _ in range(rng.randrange(1, 65))) + b"\x0e"
            data = type_one(program) if choice == 5 else compact(faces["compact"], program)
            pdf = embedded(data)
        yield "seed", record(pdf, b"A\0\1\0\5\x81B")


def inputs(work):
    labels = []
    with (work/"input").open("wb") as out:
        out.write(sized(REGULAR))
        for name, row in cases():
            labels.append(name)
            out.write(row)
    return labels


def check(actual, labels, expected=None):
    digest = hashlib.sha256()
    first = 0
    for i, name in enumerate(labels):
        row = read_record(actual)
        if expected:
            other = read_record(expected)
            if row != other:
                offset = next((j for j, (a, b) in enumerate(zip(row, other)) if a != b), min(len(row), len(other)))
                raise ValueError(f"case {i} ({name}) first difference at byte {offset}")
        if i < 2:
            yield f"full {row.hex()}"
        digest.update(row)
        if i-first == 511 or i+1 == len(labels) or labels[i+1] != name:
            yield f"{name} {first} {i} {digest.hexdigest()}"
            first, digest = i+1, hashlib.sha256()
    if actual.read(1) or expected and expected.read(1):
        raise ValueError("extra reply")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--swift", type=Path)
    parser.add_argument("--debug", action="store_true")
    parser.add_argument("--bench", action="store_true")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as folder:
        work = Path(folder).resolve()
        swift = None
        if args.swift:
            driver = args.swift.read_text(encoding="utf-8").split("~~~swift\n")[1].split("\n~~~")[0]
            swift = reference(work, driver)
        rust = build(work, args.debug, "fonts")
        if args.bench:
            measure(work, [swift, rust] if swift else [rust])
            return
        labels = inputs(work)
        for program in [swift, rust] if swift else [rust]:
            output = work/(program.name + ".out")
            output.touch()
            subprocess.run([program, work/"input", output], check=True)
        with output.open("rb") as actual:
            if swift:
                with (work/(swift.name + ".out")).open("rb") as expected:
                    records = list(check(actual, labels, expected))
            else:
                records = list(check(actual, labels))
        if records != GOLDEN.read_text(encoding="utf-8").splitlines():
            raise ValueError("recorded font replies differ")
        print(f"{len(labels)} font cases match Swift.")


if __name__ == "__main__":
    main()
