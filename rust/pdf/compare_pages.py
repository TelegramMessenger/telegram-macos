import argparse
import hashlib
from pathlib import Path
import random
from statistics import median
import struct
import subprocess
import sys
import tempfile
import zlib

sys.dont_write_bytecode = True
from compare import HERE, ROOT, build, read_record
from compare_fonts import REGULAR, sized, stream
from corpus import classic, ROOT as CATALOG, samples
from page_reference import reference

GOLDEN = HERE / "tests/pages.txt"
TEXT = 0xffffffff


def page(ops, resources=b"", objects=(), width=40, height=20, fields=b""):
    tree = b"<</Type/Pages/Kids[3 0 R]/Count 1/MediaBox[0 0 %d %d]>>" % (width, height)
    leaf = b"<</Type/Page/Parent 2 0 R/Contents 4 0 R/Resources<<" + resources + b">>" + fields + b">>"
    return classic([CATALOG, tree, leaf, stream(ops), *objects])


def record(pdf, w, h, index=0, work=1 << 31, held=0, stop=0):
    return struct.pack("<6I", index, w, h, work, held, stop) + sized(pdf)


def photo(n):
    frame = ROOT / "core-xprojects/libvpx/source/build_debug/non_greedy_mv_test_files/raw_1.png"
    data = frame.read_bytes()
    w, h = struct.unpack_from(">II", data, 16)
    at, packed = 8, bytearray()
    while at+12 <= len(data):
        count, tag = struct.unpack_from(">I4s", data, at)
        if tag == b"IDAT":
            packed.extend(data[at+8:at+8+count])
        at += count+12
    raw = zlib.decompress(packed)
    rows = []
    last = bytes(w*3)
    for y in range(h):
        off = y*(w*3+1)
        kind = raw[off]
        row = bytearray(raw[off+1:off+1+w*3])
        for x in range(len(row)):
            a, b, c = row[x-3] if x >= 3 else 0, last[x], last[x-3] if x >= 3 else 0
            if kind == 4:
                pa, pb, pc = abs(b-c), abs(a-c), abs(a+b-c-c)
                value = a if pa <= pb and pa <= pc else b if pb <= pc else c
            else:
                value = (0, a, b, (a+b)//2)[kind]
            row[x] = (row[x]+value) & 255
        rows.append((row*(n//w+1))[:n*3])
        last = row
    return b"".join(rows[i % h] for i in range(n))


def workload(kind, side, count=None):
    if kind == "text":
        line = b"An Open Sans line 0123456789. "
        line = (line*7)[:200]
        ops = b"BT /F 10 Tf 12 TL 3 2990 Td " + (b"("+line+b") Tj T* ")*(count or 250) + b"ET"
        return page(ops, b"/Font<</F<</Subtype/TrueType/FontDescriptor<</FontFile2 5 0 R>>>>>>",
                    [stream(REGULAR)], 1400, 3000)
    if kind == "photo":
        fields = b"/Subtype/Image/ColorSpace/DeviceRGB/BitsPerComponent 8/Width %d/Height %d" % (side, side)
        return page(b"40 0 0 20 0 0 cm /P Do", b"/XObject<</P 5 0 R>>", [stream(photo(side), fields)])
    if kind == "gradients":
        color = b"/ColorSpace/DeviceRGB/Extend[true true]/Function<</FunctionType 2/Domain[0 1]/C0[0 .3 .9]/C1[1 .9 .2]/N 1>>"
        resources = (b"/Shading<</A<</ShadingType 2/Coords[0 0 34 12]" + color +
                     b">>/B<</ShadingType 3/Coords[8 10 1 10 15 20]" + color + b">>>>")
        return page(b"q 0 0 20 20 re W n /B sh Q 20 0 20 20 re W n /A sh", resources)
    ops = bytearray()
    for i in range(count or 1000):
        x, y = (i*43) % 953, (i*71) % 961
        ops += (b"q 1 0 0 1 %d %d cm 0 0 m 5 40 24 48 40 20 c 45 4 l h W n "
                b"0.%d 0.4 0.8 rg 1 3 40 35 re f Q\n") % (x, y, i%9)
    return page(ops, width=1000, height=1000)


def measure(work, programs, kinds=("text", "photo", "gradients", "clips")):
    timer = ["/usr/bin/time", "-f", "%M"] if sys.platform == "linux" else []
    path = work / "bench.bin"
    for kind in kinds:
        for n in (512, 1024, 2048):
            w, h = (n, n*2) if kind == "text" else (n, n)
            path.write_bytes(sized(REGULAR) + record(workload(kind, n), w, h))
            times = {p: [] for p in programs}
            results = set()
            for _ in range(9):
                for prog, rows in times.items():
                    proc = subprocess.run(timer + [prog, path], check=True, capture_output=True, text=True)
                    ns, size, total, left = map(int, proc.stdout.split())
                    results.add((size, total, left))
                    rows.append((ns/1e6, int(proc.stderr)/1024 if timer else None))
            if len(programs) == 2:
                replies = []
                for prog in programs:
                    output = work / "bench.out"
                    output.write_bytes(b"")
                    subprocess.run([prog, path, output], check=True)
                    replies.append(output.read_bytes())
                if replies[0] != replies[1]:
                    raise ValueError(f"{kind} {w}x{h} page bytes differ")
            if len(results) != 1 or size != w*h*4 or not 0 < total < size*255 or left == 0:
                raise ValueError(results)
            for prog, rows in times.items():
                ms, memory = zip(*rows)
                rss = f"{median(memory):.3f} MiB" if timer else ""
                print(kind, w, h, prog.name, f"{median(ms):.3f} ms", rss, total, left, flush=True)


def sizes(i):
    if i in (1, 3):
        return [(20, 40)]
    if i in (22, 23):
        return [(8, 8)]
    if i in (45, 46, 215, 216, 217, 219, 222, 223, 224, 226, 227, 228, 229, 231, 232, 233):
        return [(20, 10)]
    if i >= 470 or i in (58, 67, 69, 82, 90, 97, 100, 105, 111, 121, 137, 155, 157, 158, 163, 176, 190,
                         191, 194, 201, 203, 206, 208, 213):
        return [(612, 792)]
    if i == 465:
        return [(40, 20), (60, 30)]
    return [{4: (35, 20), 5: (80, 40), 122: (40, 2), 467: (9000, 20), 468: (2600, 1700),
             469: (64, 64)}.get(i, (40, 20))]


def sample_cases():
    for i, (name, pdf) in enumerate(samples()):
        limited = name in ("testFunctionsAreCounted", "testStreamsWithoutFiltersAreCounted",
                           "testExtraScansOfPhotosAreCounted", "testRegionsOfScansAreCounted",
                           "testLongPathsAndTextsAreCounted")
        live = name in ("testFunctionsAreCounted", "testPathsAreFilledStrokedDashedAndClipped",
                        "testNotesAndHiddenLayers", "testGradientsPatternsFormsAndTransparency",
                        "testLongPathsAndTextsAreCounted")
        for index, (w, h) in enumerate(sizes(i)):
            large = 2048 / max(w, h)
            for x, y in ((13, 9), (w, h), (w*2, h*2), (max(1, round(w*large)), max(1, round(h*large))), (TEXT, 0)):
                yield "samples", live, record(pdf, x, y, index, stop=3 if limited else 0)


def batches(cases):
    rows = []
    size = 0
    for name, live, data in cases:
        _, w, h = struct.unpack_from("<3I", data)
        n = len(data) + (4*w*h if w != TEXT and w*h <= 1 << 24 else 0)
        if rows and (size+n > 128 << 20 or len(rows) >= 4096):
            yield rows
            size, rows = 0, []
        rows.append((name, live, data))
        size += n
    if rows:
        yield rows


def operators():
    yield page(b"q 1 0 0 .9 1 1 cm 1.25 w 1 J 1 j 2 M [1.5 2 3] .5 d .3 G .8 g "
               b"2 1 m 3 18 l 11 18 14 1 16 3 c 18 4 19 16 v 23 2 26 14 y h B* Q "
               b"1 0 0 RG 0 .2 .9 rg 2 3 4 5 re B 6 3 6 7 re b 18 5 3 7 re b* 4 13 m 31 4 l s "
               b"q 0 0 24 19 re 4 4 12 9 re W* n 0 .7 0 0 k 0 0 40 20 re F Q "
               b"q 0 0 0 1 K 2 0 34 12 re W S 3 3 20 11 re f* Q 0 0 4 2 re f")
    yield page(b"/RGB CS /RGB cs .4 .6 .3 SC .5 .7 .1 sc .1 .9 .4 SCN .6 .4 .3 scn /Look gs 3 3 34 14 re B",
               b"/ExtGState<</Look<</LW 2/LC 2/LJ 2/ML 5/D[[2 1]1]/CA .4/ca .6/BM[/Bad/Screen]>>>>")
    for mode in range(8):
        yield page(b"BT /F 5 Tf 1 Tc 2 Tw 80 Tz 5 TL .5 Ts %d Tr 1 0 0 1 1 14 Tm (AB A) Tj "
                   b"2 -4 Td [(f) -250 (i) 200 (j)] TJ T* (Y) Tj 1 -2 TD (A) ' .1 .2 (BC) \" ET "
                   b".8 0 .5 rg 2 2 34 15 re f" % mode, b"/Font<</F<</BaseFont/Test>>>>")
    yield page(b"q /T gs BT 1 8 Td (hello) Tj ET Q /U BMC /OC /O BDC 0 0 6 6 re f EMC EMC",
               b"/ExtGState<</T<</Font[<</BaseFont/Courier>> 11]>>>>/Properties<</O 5 0 R>>", [b"<<>>"])
    yield page(b"BT /F 9 Tf 2 6 Td (AAA) Tj ET",
               b"/Font<</F<</Subtype/Type3/Encoding<</Differences[65/A]>>/FontMatrix[.01 0 0 .01 0 0]"
               b"/CharProcs<</A 5 0 R>>/FirstChar 65/Widths[105]>>>>",
               [stream(b"105 0 0 0 100 100 d1 1 0 1 rg 0 0 90 100 re f")])
    yield page(b"q 16 0 0 16 2 2 cm BI /W 2 /H 1 /BPC 8 /CS /RGB ID \xff\x00\x01\x00\xfe\xff EI Q "
               b"q 16 0 0 16 20 2 cm 1 0 0 rg BI /IM true /W 8 /H 1 ID \x3c EI Q")
    yield page(b"0 1 0 rg 0 0 40 20 re f 40 0 0 20 0 0 cm /I Do", b"/XObject<</I 5 0 R>>",
               [stream(b"\xff", b"/Subtype/Image/Width 1/Height 1/BitsPerComponent 8"
                       b"/ColorSpace[/Separation/None/DeviceGray<</FunctionType 2/Domain[0 1]/N 1>>]")])
    for name in (b"Normal", b"Multiply", b"Screen", b"Overlay", b"Darken", b"Lighten", b"ColorDodge",
                 b"ColorBurn", b"HardLight", b"SoftLight", b"Difference", b"Exclusion", b"Hue", b"Saturation",
                 b"Color", b"Luminosity"):
        yield page(b".8 .2 .4 rg 2 2 29 14 re f /G gs .05 .4 .9 rg 4 0 31 11 re f",
                   b"/ExtGState<</G<</ca .6/BM/" + name + b">>>>", fields=b"/Group<<>>")
    for kind in (b"Square", b"Circle", b"Highlight", b"Underline", b"Squiggly", b"StrikeOut", b"Line",
                 b"Ink", b"PolyLine", b"Polygon", b"Popup"):
        yield page(b"", fields=b"/Annots[<</Rect[1 1 39 19]/Subtype/"+kind+b"/C[1 .25 .2]/IC[.1 .5 .2]/CA .9"
                   b"/QuadPoints[2 18 36 16 2 4 36 1]/L[1 1 36 13]/InkList[[1 1 4 13][4 13 36 6]]/Vertices[2 2 12 17 26 4]>>]")
    yield page(b"", objects=[stream(b"1 .2 .7 rg 1 2 10 10 re f", b"/BBox[0 0 16 16]/Matrix[1 .2 0 1 1 0]")],
               fields=b"/Annots[<</Rect[5 3 25 17]/AP<</N<</On 5 0 R>>>>/AS/On>>]")
    for mode in (b"Alpha", b"Luminosity"):
        yield page(b"/G gs 0 .5 1 rg 0 0 40 20 re f", b"/ExtGState<</G<</SMask<</G 5 0 R/S/"+mode+
                   b"/BC[.4]/TR<</FunctionType 2/Domain[0 1]/N 1/C0[1]/C1[0]>>>>>>>>",
                   [stream(b".25 g 0 0 18 20 re f .6 g 18 0 14 20 re f", b"/BBox[0 0 38 20]/Group<</CS/DeviceGray>>")])
    yield page(b"q /G gs /X Do Q /X Do", b"/ExtGState<</G<</ca .7>>>>/XObject<</X 5 0 R>>",
               [stream(b"1 .3 0 rg 2 1 11 8 re f /X Do", b"/Subtype/Form/Group<</S/Transparency/I true>>/BBox[0 0 16 9]")])
    yield page(b"/Pattern cs /P scn 0 0 40 20 re f", b"/Pattern<</P 5 0 R>>",
               [stream(b"0 .5 .6 rg 0 2 6 1 re f", b"/PatternType 1/PaintType 1/BBox[-1 -1 7 6]/XStep 5/YStep 4/Matrix[.8 .6 -.6 .8 1 2]")])
    for policy in (b"AnyOn", b"AllOn", b"AnyOff", b"AllOff"):
        catalog = b"<</Type/Catalog/Pages 2 0 R/OCProperties<</D<</BaseState/OFF/ON[6 0 R]>>/OCGs[5 0 R 6 0 R]>>>>"
        yield classic([catalog, b"<</Kids[3 0 R]/MediaBox[0 0 40 20]>>",
                       b"<</Type/Page/Contents 4 0 R/Resources<</Properties<</T<</Type/OCMD/OCGs[5 0 R 6 0 R]/P/"+policy+b">>>>>>>>",
                       stream(b"/OC /T BDC 2 2 36 16 re f EMC"), b"<<>>", b"<<>>"])


def generated():
    import shading_cases
    rng = random.Random(4529)
    for i, pdf in enumerate(operators()):
        for w, h in ((13, 9), (40, 20), (80, 40), (1024, 512), (TEXT, 0)):
            yield "operators", i == 0 or b" Tr " in pdf or b"/Subtype/Circle" in pdf, record(pdf, w, h)
    for i, args in enumerate(shading_cases.cases()):
        pdf = page(*args)
        for w, h in ((13, 9), (40, 20), (80, 40)):
            yield "shading", False, record(pdf, w, h)
        if i < 17 or i % 100 == 0:
            yield "shading", False, record(pdf, 1024, 512)
    plain = page(b"1 0 0 rg 0 0 40 20 re f")
    for w, h in ((0, 1), (1, 0), (4096, 4096), (4097, 4096), (1 << 24, 2), (1, 1 << 25)):
        yield "limits", False, record(plain, w, h)
    for i in (1, 65535, 2**32-1):
        yield "limits", False, record(plain, 20, 20, i)
    for pdf in (plain, workload("text", 128, 4), workload("clips", 128, 25), workload("gradients", 128),
                page(b"q "*513 + b"0 0 15 20 re f " + b"Q "*514 + b"0 0 1 rg 24 4 10 10 re f"),
                page(b"1 "*132000 + b"0 0 40 20 re f"), page(b"1 0 0 rg 0 0 40 20 re f d1 0 g 5 5 20 10 re f")):
        for work in (0, 1, 799, 800, 801, 1024, 2048, 10000, 65536, 1 << 20):
            yield "work", False, record(pdf, 40, 20, work=work)
        for left in (0, 1, 3199, 3200, 3201, 4800, 12000):
            yield "held", False, record(pdf, 40, 20, held=(512 << 20)-left)
        for stop in (1, 2, 3, 4):
            yield "cancel", False, record(pdf, 1024, 512, stop=stop)
    for depth in (6, 7, 12, 23, 24, 25):
        forms = [stream(b"/X%d Do 1 0 0 rg %d 0 1 20 re f" % (i+1, i),
                        b"/Subtype/Form/BBox[0 0 40 20]/Group<</S/Transparency/I true>>") for i in range(depth)]
        mapping = b"".join(b"/X%d %d 0 R" % (i, i+5) for i in range(depth))
        yield "depth", False, record(page(b"/X0 Do", b"/ExtGState<<>>/XObject<<"+mapping+b">>", forms), 40, 20)
    for n in range(len(plain)):
        yield "damage", False, record(plain[:n], 20, 10)
        yield "damage", False, record(plain[:n]+bytes([plain[n]^255])+plain[n+1:], 20, 10)
    ops = [b"q", b"Q", b"n", b"f", b"f*", b"h", b"W", b"W*", b"BMC", b"EMC", b"BT", b"ET",
           b"0 1 0 rg", b".25 g", b"1 0 .5 .3 k", b"/RGB cs", b".3 .4 .8 sc", b"1 0 0 1 1 -1 cm",
           b"0 .8 -.8 0 23 1 cm", b"1 0 0 0 0 0 cm", b"0 0 40 20 re f", b"1 1 34 15 re W n",
           b"4 8 10 12 12 18 c", b"8 9 1 1 v", b"4 1 34 5 y", b"/Missing Do", b"/R gs", b"0 w",
           b"BI /W 1 /H 1 /CS /RGB ID \x30\x80\xdd EI", b"/DeviceGray cs", b".5 scn", b"1 2 m"]
    for i in range(10000):
        commands = []
        for _ in range(rng.randrange(5, 80)):
            kind = rng.randrange(6)
            if kind < 3:
                commands.append(rng.choice(ops))
            else:
                pair = b"%d %d" % (rng.randrange(-8, 48), rng.randrange(-5, 25))
                commands.append(pair + rng.choice([b" m", b" l", b" 6 12 re", b" 13 5 re f"]))
        if i % 5 == 0:
            commands += [b"1.2 w", b"[2 3] 1 d", b"2 1 m 27 18 l", rng.choice([b"B", b"B*", b"s", b"S"])]
        pdf = page(b" ".join(commands), b"/ExtGState<</R<</ca .75/BM/Multiply>>>>")
        yield "random", i % 5 == 0, record(pdf, 31, 16)
    for i in range(100000):
        data = bytearray(plain)
        for _ in range(rng.randrange(1, 6)):
            data[rng.randrange(len(data))] ^= rng.randrange(1, 256)
        yield "mutated", False, record(data, 11, 7)
    for body in (b"90 mul sin", b"90 mul cos", b".43 exp", b".1 add ln neg", b".01 add log neg"):
        fields = b"/FunctionType 4/Domain[0 1]/Range[0 1]"
        shading = b"/Shading<</S<</ShadingType 2/ColorSpace/DeviceGray/Coords[0 0 40 0]/Function 5 0 R>>>>"
        pdf = page(b"/S sh", shading, [stream(b"{ " + body + b" }", fields)])
        for n in (13, 40, 80, 1024):
            yield "math", True, record(pdf, n, n//2)


def boundaries():
    for length in (4095, 4096, 4097):
        notes = b"/Annots[" + b"null " * (length - 1) + b"<</Subtype/Square/Rect[2 2 30 18]/IC[1 0 0]>>]"
        yield "notes", False, record(page(b"", fields=notes), 40, 20)
    for count in (511, 512, 513):
        commands = b"q " * (count - 1) + b"1 0 0 rg q 0 0 1 rg Q 0 0 40 20 re f"
        yield "states", False, record(page(commands), 40, 20)
    for count in (16383, 16384, 16385):
        commands = b"[1] 0 d 0 0 m %d 0 l S" % (count * 2)
        yield "dashes", True, record(page(commands), 40, 20)
    for count in (16, 17, 18):
        names = b"".join(b"/I%d %d 0 R" % (i, i+5) for i in range(count))
        objects = [stream(bytes([i]), b"/Subtype/Image/Width 1/Height 1/ColorSpace/DeviceGray/BitsPerComponent 8")
                   for i in range(count)]
        commands = b"".join(b"/I%d Do " % i for i in range(count)) + b"/I0 Do"
        yield "pictures", False, record(page(commands, b"/XObject<<" + names + b">>", objects), 40, 20)
    for n in (0, 1, 65535, 65536, 2**31-1):
        commands = b"BI /W %d /H 1 /CS /G /BPC 8 ID x EI 0 0 1 rg 20 0 20 20 re f" % n
        yield "inline", False, record(page(commands), 40, 20)
    font = b"/Font<</F 5 0 R>>"
    face = (b"<</Subtype/Type3/Encoding<</Differences[65/A]>>/FontMatrix[1 0 0 1 0 0]"
            b"/CharProcs<</A 6 0 R>>/FirstChar 65/Widths[1]>>")
    repeat = stream(b"1 0 0 rg 0 0 1 1 re f BT /F 1 Tf (A) Tj ET")
    yield "recursion", False, record(page(b"BT /F 2 Tf (AA) Tj ET", font, [face, repeat]), 40, 20)
    pattern = stream(b"/Pattern cs /P scn 0 0 1 1 re f", b"/PatternType 1/PaintType 1/BBox[0 0 1 1]/XStep 1/YStep 1")
    yield "recursion", False, record(page(b"/Pattern cs /P scn 0 0 40 20 re f", b"/Pattern<</P 5 0 R>>", [pattern]), 40, 20)
    mask = stream(b"/G gs .6 g 1 1 2 2 re f", b"/BBox[0 0 40 20]")
    yield "recursion", False, record(page(b"/G gs 0 0 40 20 re f", b"/ExtGState<</G<</SMask<</G 5 0 R/S/Alpha>>>>>>",
                                          [mask]), 40, 20)
    commands = b"BT /F 1 Tf (" + b"A" * ((1 << 20) + 2) + b") Tj ET"
    yield "text", False, record(page(commands, b"/Font<</F<</BaseFont/Helvetica>>>>"), TEXT, 0)
    commands = b"0 0 m " * (1 << 20) + b" 0 0 40 20 re f"
    yield "contours", False, record(page(commands), 40, 20)


class Records:
    def __init__(self):
        self.lines = []
        self.count = self.first = 0
        self.name = None
        self.digest = hashlib.sha256()

    def flush(self):
        if self.first < self.count:
            self.lines.append(f"{self.name} {self.first} {self.count-1} {self.digest.hexdigest()}")
            self.first = self.count
            self.digest = hashlib.sha256()

    def add(self, name, row):
        if name != self.name or self.count - self.first >= 512:
            self.flush()
            self.name = name
        if self.count < 2:
            self.lines.append(f"full {row.hex()}")
        self.digest.update(row)
        self.count += 1


def same(row, other):
    more = zip(struct.unpack_from("<II", row, 8), struct.unpack_from("<II", other, 8))
    return row[:8] == other[:8] and row[16:] == other[16:] and all(mine >= theirs for mine, theirs in more)


def compare(work, rust, swift):
    records = Records()
    count = 0
    path = work / "input"
    source = work / "swift.out"
    target = work / "rust.out"
    for cases in (sample_cases, generated, boundaries):
        for batch in batches(cases()):
            rows = [(name, live, data) for name, live, data in batch if swift or not live]
            if not rows:
                continue
            with path.open("wb") as f:
                f.write(sized(REGULAR))
                for _, _, data in rows:
                    f.write(data)
            source.write_bytes(b"")
            if swift:
                subprocess.run([swift, path, source], check=True)
            subprocess.run([rust, path, target], check=True)
            with source.open("rb") as expected, target.open("rb") as actual:
                for name, live, _ in rows:
                    row = read_record(actual)
                    if swift:
                        other = read_record(expected)
                        if not same(row, other):
                            end = min(len(row), len(other))
                            pos = next((j for j, (x, y) in enumerate(zip(row, other)) if x != y), end)
                            raise ValueError(f"case {count} ({name}) first difference at byte {pos}")
                    if not live:
                        records.add(name, row)
                    count += 1
                if actual.read(1) or expected.read(1):
                    raise ValueError("extra reply")
    records.flush()
    if records.lines != GOLDEN.read_text(encoding="utf-8").splitlines():
        raise ValueError("recorded page replies differ")
    print(f"{count} page cases match Swift ({records.count} recorded).")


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
            swift = reference(work, args.swift, pages=True)
        rust = build(work, args.debug, "pages")
        if args.bench:
            measure(work, [swift, rust] if swift else [rust])
        else:
            compare(work, rust, swift)


if __name__ == "__main__":
    main()
