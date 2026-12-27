import base64
import random
import struct
import zlib
from pathlib import Path


def classic(objects, extra=b""):
    body = bytearray(b"%PDF-1.7\n")
    entries = [b"0000000000 65535 f \n"]
    for i, obj in enumerate(objects, 1):
        entries.append(b"%010d 00000 n \n" % len(body))
        body += b"%d 0 obj\n" % i + obj + b"\nendobj\n"
    trailer = b"trailer\n<</Size %d/Root 1 0 R" % len(entries) + extra + b">>\nstartxref\n%d\n%%%%EOF\n" % len(body)
    return bytes(body) + b"xref\n0 %d\n" % len(entries) + b"".join(entries) + trailer


ROOT = b"<</Type/Catalog/Pages 2 0 R>>"
TREE = b"<</Type/Pages/Kids[3 0 R]/Count 1/MediaBox[0 0 40 20]>>"
PAGE = b"<</Type/Page/Parent 2 0 R/Contents 4 0 R/Resources<</XObject<</I 5 0 R>>>>>>"
STREAM = b"<</Length 30>>\nstream\n/I Do 1 0 0 rg 30 0 10 20 re f\nendstream"
SMALL = b"%PDF-\n1 0 obj<</Type/Catalog/Pages<<>>>>"
PLAIN = classic([ROOT, TREE, PAGE, STREAM])


def sample(name, encoded):
    if name == "testStreamsWhoseLengthIsInTheNextStream":
        chain = [b"<</Length %d 0 R>>\nstream\nx\nendstream" % (i + 1) for i in range(5, 20000)]
        return classic([ROOT, TREE, PAGE, STREAM] + chain)
    if name == "testStreamsWithoutAnEndAreCounted":
        return b"%PDF-1.7\n" + b"".join(b"%d 0 obj<<>>stream\nx endobj\n" % i for i in range(1, 30001))
    return zlib.decompress(base64.b64decode(encoded))


def samples():
    path = Path(__file__).parent / "tests" / "samples.txt"
    for line in path.read_text(encoding="utf-8").splitlines():
        name, encoded = line.split()
        yield name, sample(name, encoded)


def packed(filtered=False, padding=0):
    contents = [ROOT, TREE, PAGE]
    head = bytearray()
    body = bytearray()
    for i, obj in enumerate(contents, 1):
        head += b"%d %d " % (i, len(body))
        body += obj + b" "
    raw = bytes(head + body) + bytes(padding)
    if filtered:
        streams = (Path(__file__).parent / "tests" / "flate.txt").read_text(encoding="utf-8").splitlines()
        data = base64.b64decode(streams[int(padding != 0)])
        if zlib.decompress(data) != raw:
            raise ValueError("Unexpected object stream")
    else:
        data = raw
    obj = b"<</Type/ObjStm/N 3/First %d/Length %d" % (len(head), len(data))
    if filtered:
        obj += b"/Filter/FlateDecode"
    pdf = b"%PDF-1.5\n"
    place = len(pdf)
    pdf += b"5 0 obj" + obj + b">>stream\n" + data + b"\nendstream endobj\n"
    start = len(pdf)
    rows = b"".join(struct.pack(">BIB", 2, 5, i) for i in range(3)) + struct.pack(">BIB", 1, place, 0)
    pdf += b"6 0 obj<</Type/XRef/W[1 4 1]/Index[1 3 5 1]/Root 1 0 R/Length %d>>stream\n" % len(rows)
    pdf += rows + b"\nendstream endobj\nstartxref\n%d\n%%%%EOF" % start
    return pdf, raw


def features():
    yield SMALL
    yield PLAIN
    yield packed()[0]
    yield packed()[0].split(b"6 0 obj")[0]
    yield classic([ROOT, b"<</Resources<</ColorSpace<</A/DeviceRGB>>>>/MediaBox[100 400 -3 1]"
                   b"/CropBox[7 8 307 308]/Rotate -90/Kids[3 0 R 2 0 R 4 0 R 3 0 R]>>",
                   b"<</Type/Page/UserUnit 2.5/Annots[6 0 R]/Contents 5 0 R/Group<<>>>>",
                   b"<</Type/Page/Rotate 180/CropBox[-2 0 -1 1]/UserUnit -2>>",
                   b"<</Length 5 0 R>>stream \r\nabc\r\nendstream", b"<</Rect[0 0 1 1]>>"])
    yield classic([ROOT, TREE, PAGE, b"<</Length 5 0 R>>stream\nabc endobj", b"6 0 R", b"5 0 R"])
    yield classic([ROOT, TREE, PAGE, b"<</Length 1000000000>>stream\nabc\r\nendstream"])
    yield classic([ROOT, TREE, PAGE, b"<</Length 5 0 R>>stream\nabc endstream", b"3"])
    yield classic([ROOT, TREE, PAGE, STREAM], b"/Prev 1/Prev -4")
    yield classic([ROOT, TREE, PAGE, STREAM], b"/Encrypt<</Filter/Unsupported>>")
    yield classic([ROOT, TREE, PAGE, STREAM], b"/Encrypt 5 0 R")
    yield classic([ROOT, TREE, PAGE, STREAM, b"<</Name/Second>>"], b"/Info 5 0 R")
    yield PLAIN.replace(b"endobj", b"      ")
    yield PLAIN.replace(b"startxref\n", b"startxref\n999999")
    yield PLAIN.replace(b"xref\n0", b"xref\n1")
    yield PLAIN.replace(b"0000000009", b"0000000051")
    yield PLAIN.replace(b"/Pages 2 0 R", b"/Pages 1 0 R")
    yield PLAIN.replace(b"/Kids[3 0 R]", b"/Kids[2 0 R]")
    yield b"%PDF-1.6\n999999999 0 obj<</Type/Catalog/Pages 1 0 R>>\n1 0 obj<</Type/Page>>"
    yield b"%PDF-1.6\n1 0 obj<</Type/Catalog/Pages 2 0 R>>\n2 0 obj<</Kids[2 1 R 2 0 R]>>"
    yield b"%PDF-1.6\n1 0 obj<</Type/Catalog/Pages 2 0 R>>\n2 0 obj<</Type/Page/Group 2 0 R>>"
    yield b"%PDF-1.6\n1 0 obj<</Type/Catalog/Pages 2 0 R>>\n2 0 obj<</Kids[3 0 R]>>\n3 0 obj<</Type/Page>>"
    yield b"%PDF-1.6\n1 0 obj<</Type/Catalog/Pages 2 0 R>>\n2 0 obj<</Type/Page/Contents 3 0 R>>\n3 0 obj<<>>stream\nx"
    old = int(PLAIN.split(b"startxref\n")[1].splitlines()[0])
    updated = PLAIN + b"3 1 obj<</Type/Page/MediaBox[0 0 999 777]>>endobj\n"
    yield updated + b"xref\n3 1\n%010d 00001 n \ntrailer<</Prev %d>>\nstartxref\n%d\n%%%%EOF" % (len(PLAIN), old, len(updated))
    yield updated + b"xref\n4 1\n0000000000 00001 f \ntrailer<</XRefStm %d/Prev %d>>\nstartxref\n%d\n%%%%EOF" % (old, old, len(updated))
    for prefix in [b"%PDF\n", b"%PDF\r", b"%PDF ", b"%PDFx", b"%PDF", b"\v", b"\xef\xbb\xbf", b"\xff\xfe", b"\xfe\xff"]:
        yield prefix + PLAIN
    for n in (1000, 1024, 4091, 4092):
        yield b" " * n + PLAIN
    for data in [b"%PDF-1", b"%PDF-1.4\nnot a valid pdf body\n%%EOF\n", b"%PDF-1.7", b"%PDF-1.7\n", b"%PDF-1.7\nbody",
                 b"%PDF-broken", b"%PDF-external", b"not a PDF", b"%PDF-untrusted-tiff", b"<svg>%PDF-1.7</svg>"]:
        yield data


def cases():
    yield "names", 3, b""
    tokens = [b"true false null 123 -.5 --2.02 9 0 R 5 65536 R %comment\r\n(abc) /X#2fY",
              b"[ %x\n -0 + -- +- /A (a(b\\)c)\\003\\777\\n\\r\\t\\b\\f\\\r\n) <f f 8> << /#41 1 /A 2 >> ]",
              b"[(abc) (abc\\", b"<< /Item <Fa09>", b"<< /Item endobj", b"{} ) >> ] <0",
              b"9" * 400 + b" ." + b"0" * 330 + b"51 /" + b"x" * 512, b"\x0b %hello\n/foo\xff /#ff",
              b"[" * 65 + b"1" + b"]" * 65, b"<</A" * 65 + b"2" + b">>" * 65]
    for mode in (1, 2):
        for data in tokens:
            yield "tokens", mode, data
    sources = list(features())
    for pdf in sources:
        yield "features", 0, pdf
    for name, pdf in samples():
        yield "samples", 4 if name == "testStreamsWithoutAnEndAreCounted" else 0, pdf
        if 0 < len(pdf) <= 1024:
            sources.append(pdf)
    yield "cancel", 5, PLAIN
    for padding in (0, 4 << 20):
        pdf, raw = packed(True, padding)
        yield "expanded", 6, struct.pack("<I", len(raw)) + raw + pdf
    for value in range(256):
        for n in (1, 2, 3):
            yield "prefix", 0, bytes([value]) * n + PLAIN
    for pdf in sources:
        if len(pdf) <= 1024:
            for i in range(len(pdf)):
                yield "cut", 0, pdf[:i]
        if len(pdf) <= 512:
            for i in range(len(pdf)):
                yield "changed", 0, pdf[:i] + bytes([pdf[i] ^ 255]) + pdf[i+1:]
    for i, old in enumerate(SMALL):
        for new in range(256):
            if old != new:
                yield "each-byte", 0, SMALL[:i] + bytes([new]) + SMALL[i+1:]
    rng = random.Random(4529)
    for i in range(100000):
        mode = i % 10
        if mode in (1, 2):
            data = bytearray(rng.choice(tokens))
        else:
            mode = 0
            data = bytearray(rng.choice(sources))
        for _ in range(rng.randrange(1, 7)):
            at = rng.randrange(len(data))
            data[at] ^= rng.randrange(1, 256)
        if rng.randrange(5) == 0:
            del data[rng.randrange(len(data)):]
        yield "random", mode, data
