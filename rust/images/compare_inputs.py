import struct
from array import array


def number(value, width):
    return (value & ((1 << (8 * width)) - 1)).to_bytes(width, "big")


def hevc_configuration(rng):
    arrays = []
    for _ in range(rng.choice([0, 1, 2, 3])):
        units = []
        for _ in range(rng.choice([0, 1, 2])):
            length = rng.choice([2, 3, 5, 9])
            unit = bytes([rng.choice([0x42, 0x40, 0x44, 0x26]), 1]) + bytes(rng.choice([1, 5, 7, 9, 0x80]) for _ in range(length - 2))
            units.append(unit)
        arrays.append(bytes([rng.choice([32, 33, 34])]) + number(len(units), 2) + b"".join(number(len(u), 2) + u for u in units))
    return bytes([1]) + bytes(20) + bytes([rng.choice([0, 1, 2, 3]) | 0xfc, len(arrays)]) + b"".join(arrays)


def hevc_data(rng, width):
    units = []
    for _ in range(rng.choice([1, 1, 1, 2, 3, 0])):
        kind = rng.choice([1, 19, 20, 32, 34, 35, 39, 33, 21])
        body = bytes([kind << 1, 1]) + bytes(rng.choice([0x80, 0x00, 0x7f, 1, 2, 3, 9]) for _ in range(rng.choice([0, 1, 2, 4, 8])))
        units.append(number(len(body) if rng.random() > 0.05 else len(body) + 3, width) + body)
    return b"".join(units)


def av1_data(rng):
    out = b""
    for _ in range(rng.choice([0, 1, 1, 2, 3])):
        kind = rng.choice([1, 2, 3, 3, 4, 5, 6, 6, 7, 15, 0])
        extension = rng.random() < 0.2
        sized = rng.random() < 0.9
        header = kind << 3 | (4 if extension else 0) | (2 if sized else 0)
        payload = bytes(rng.randrange(256) for _ in range(rng.choice([0, 1, 5, 130])))
        out += bytes([header]) + (b"\0" if extension else b"")
        if sized:
            length = len(payload)
            out += bytes([length & 0x7f | (0x80 if length > 0x7f else 0)]) + (bytes([length >> 7]) if length > 0x7f else b"")
        out += payload
    return out


def icns_seeds(rng):
    def element(kind, body):
        return kind + number(len(body) + 8, 4) + body

    out = []
    names = [b"icp4", b"icp5", b"icp6", b"ic07", b"ic08", b"ic09", b"ic10", b"ic11", b"ic12", b"ic13", b"ic14", b"TOC ", b"info", b"ic09"]
    out.append(b"icns" + number(8, 4))
    out.append(b"icns" + number(8, 4) + b"x")
    for count in (1, 2, 5, 14):
        for _ in range(4):
            body = b"".join(element(rng.choice(names), bytes(rng.choice([0, 1, 7, 100]))) for _ in range(count))
            out.append(b"icns" + number(len(body) + 8, 4) + body)
    body = element(b"ic07", b"abc") + element(b"icp5", b"def") + element(b"ic11", b"ghi") + element(b"ic08", b"jkl")
    out.append(b"icns" + number(len(body) + 8, 4) + body)
    out.append(b"icns" + number(0, 4) + element(b"ic07", b"") + element(b"ic08", b"x"))
    out.append(b"icnX" + number(16, 4) + element(b"ic07", b"a"))
    out.append(b"icns" + number(8, 4) + b"ic07" + number(0xffffffff, 4))
    out.append(b"icns" + number(8, 4) + b"\xff\xfe\xfd\xfc" + number(8, 4))
    return out


PDF_DICTIONARIES = [b"", b"/Length 3", b"/Length 3 /Filter /FlateDecode", b"/Length 3 /Filter /Fl", b"/Filter /DCTDecode", b"/Filter [/FlateDecode]",
                b"/Filter [/FlateDecode /FlateDecode]", b"/Filter [/Fl /Fl]", b"/Filter 7 0 R", b"/Filter [ 7 0 R ]", b"/Filter /F#6clateDecode",
                b"/F#69lter /FlateDecode", b"/Filter /FlateDecode /Filter /DCTDecode", b"/Type /ObjStm /Length 3 /Filter /FlateDecode",
                b"/Type /XRef /W [1 2 1] /Length 5", b"/First 5 /N 2 /Length 6 /Filter /FlateDecode", b"/W [1 2 1]", b"/Length 3 0 R",
                b"/Length 3 /Length 4", b"/Length -3", b"/Length +3", b"/Length 99999999999999999999", b"/Length 0003",
                b"/DecodeParms << /Predictor 12 /Columns 4 >> /Filter /FlateDecode", b"/DecodeParms 5 0 R /Filter /FlateDecode",
                b"/DP [ << /Predictor 12 >> ] /Filter /FlateDecode", b"/DecodeParms 500 /Filter /FlateDecode", b"/DecodeParms 513 /Filter /FlateDecode",
                b"/DecodeParms 1 /Filter /FlateDecode", b"/DecodeParms [ 600 ]", b"/DecodeParms [ 20 ]", b"/DP R",
                b"/Filter << /A /B >>", b"/Filter [ [ /FlateDecode ] ]", b"/Filter [ /FlateDecode ]", b"/Name (str /Filter) /Length 3",
                b"/Name (a(b)c) /Length 3", b"/Name (a\\)b) /Length 3", b"/Name (unterminated", b"/Name (esc\\", b"/Name <414243> /Length 3",
                b"/Name <4142 /Length 3", b"/Key /Val /Filter /FlateDecode", b"% comment\n/Length 3 /Filter /FlateDecode",
                b"/Length 3 % /Filter\n/Filter /FlateDecode", b"/Filter /FlateDecode % tail", b"/A [ /B << /Filter /FlateDecode >> ]",
                b"/A << /Filter /FlateDecode >> /Length 3", b"/Filter /#46lateDecode", b"/Filter /Flate#44ecode", b"/Filter /Flate#4",
                b"/Filter /Flate#", b"/Filter /Flate#+4ecode", b"/Filter /Flate#-0ecode", b"/Filter /Fl#a", b"/Filter /FlateDecode#0",
                b"/F#69lte#72 /FlateDecode", b"/Filte#72 /FlateDecode", b"/Type /Obj#53tm", b"/Type /ObjStm#", b"/X" + b"Y" * 70 + b" 1",
                b"/Filter /" + b"A" * 70, b"/Filter /\xe2\x84\xaa", b"/F\xc3\xa9 1", b"/Filter /Flate#c3#a9",
                b"/Filter /FlateDecode >> junk <<", b"/Filter ]", b"/Filter [", b"/Filter ) ", b"/Filter {", b"/Filter /FlateDecode}", b"/Len\x00gth 3",
                b"/Length\t3\x0c/Filter\x00/FlateDecode"]


def pdf_stream(dictionary, body=b"abc", ending=b"\n", number_=1, tail=b"\nendstream\nendobj\n"):
    return str(number_).encode() + b" 0 obj\n<< " + dictionary + b" >>\nstream" + ending + body + tail


def pdf_seeds(rng):
    out = []
    for dictionary in PDF_DICTIONARIES:
        for ending in (b"\n", b"\r\n", b"\r", b" \n", b"\t\r\n", b"", b"  ", b"\x00\n"):
            out.append(pdf_stream(dictionary, ending=ending))
    for body in (b"", b"x" * 10, b"endstream", b"stream\n", b"abc\nendstream\nendobj\n1 0 obj\n<< /Filter /FlateDecode /Type /ObjStm >>\nstream\nZZ"):
        for dictionary in (b"/Length 3", b"/Length 3 /Filter /FlateDecode /Type /ObjStm", b"/Length 1000 /Type /XRef"):
            out.append(pdf_stream(dictionary, body))
    two = pdf_stream(b"/Type /XRef /Length 3 /Filter /FlateDecode") + pdf_stream(b"/Length 4 /Filter /FlateDecode", number_=2) + pdf_stream(b"/Type /ObjStm /Length 9", number_=3)
    out.append(two)
    out.append(b"%PDF-1.7\n" + two + b"xref\n0 1\n0000000000 65535 f \ntrailer\n<< /Size 4 >>\nstartxref\n0\n%%EOF\n")
    out.append(two + pdf_stream(b"/Length 1", tail=b""))
    out.append(b"stream\n")
    out.append(b"<<>>stream\n")
    out.append(b"1 0 obj\n<<>>\nstream\n")
    out.append(b"1 0 obj <<>> stream\r\nabc\r\nendstream")
    out.append(b"obj <<>>\nstream\nabc")
    out.append(b"1 obj <<>>\nstream\nabc")
    out.append(b"1 0 obj\n<< /Type /XRef >>\nstream \n")
    out.append(b"1 0 obj\n<< /Filter /FlateDecode >> streamx\nabc\nendstream")
    out.append(b"1 0 obj\n<< /Filter /FlateDecode >>stream\nabc")
    out.append(b"% 1 0 obj\n<< /Type /XRef >>\nstream\nabc")
    out.append(b"1 0 obj\n% comment\nstream\nabc")
    out.append(b"1 0 obj\n<< /Type /XRef >> stream\nabc\nendstream\n2 0 obj\n% x\nstream\nabc")
    out.append(b"1 0 obj\n<< /Type /XRef >>\nstream\nabc\nendstream\n2 0 obj\n<< /Filter /FlateDecode >>\nstream\nabc")
    out.append(b"1 0 obj\n<< /Type /XRef /Length 4 >>\nstream\nabcd\nendstream endstream")
    out.append(b"1 0 obj\n<< /Filter /FlateDecode >>\nstream\n" + b"streamstream" * 10)
    big = b"".join(pdf_stream(rng.choice(PDF_DICTIONARIES), bytes(rng.randrange(256) for _ in range(rng.choice([0, 5, 50, 300]))), number_=i) for i in range(1, 60))
    out.append(big)
    for text in (b"stream", b"streaam", b"sstream", b"stre" * 20, b"s" * 40, b"stream" + b"s" * 30, b"mmmmmmmmmm", b"tream\nstream\n", b"amstream"):
        out.append(text)
    return out


def bit_boundaries():
    out = []
    plain = bytes([1]) + bytes(20) + bytes([3, 0])

    def unit(kind, length, first=False, inside=b""):
        body = (bytes([kind << 1, 1, 0x80 if first else 0]) + inside).ljust(length, bytes([9]))
        return number(len(body), 4) + body

    for count in (1022, 1023, 1024, 1025):
        out.append(("h", plain, unit(1, 3, True) + unit(1, 3) * (count - 1)))
    for total in (65535, 65536, 65537):
        out.append(("h", plain, unit(1, 3, True) + unit(40, total - 100) + unit(40, 100)))
        out.append(("h", plain, unit(1, 3, True) + unit(40, total - 1) + unit(40, 1) if total > 2 else b""))
    for kind in (31, 32, 34, 40, 63):
        out.append(("h", plain, unit(1, 3, True) + unit(kind, 33000) * 2))
        out.append(("h", plain, unit(1, 3, True) + unit(kind, 32768) * 2))
        out.append(("h", plain, unit(1, 3, True) + unit(kind, 32767) * 2 + unit(kind, 2)))
    for count in (1022, 1023, 1024, 1025):
        listed = plain[:22] + bytes([1]) + bytes([34]) + number(count, 2) + (number(2, 2) + bytes([0x44, 1])) * count
        out.append(("h", listed, unit(1, 3, True)))
        out.append(("h", plain[:22] + bytes([2]) + bytes([34]) + number(count // 2, 2) + (number(2, 2) + bytes([0x44, 1])) * (count // 2)
                    + bytes([35]) + number(count - count // 2, 2) + (number(2, 2) + bytes([0x44, 1])) * (count - count // 2), unit(1, 3, True)))
    for sequence in ([0, 0, 0], [0, 0, 1], [0, 0, 2], [0, 0, 3], [0, 1, 0], [0, 0, 0, 0, 4], [0, 0, 4, 0, 0, 2], [0, 0], [1, 0, 0], [0, 0, 0, 3]):
        for place in (0, 1, 5):
            out.append(("h", plain, unit(1, 4 + place + len(sequence), True, bytes(place) .replace(b"\0", b"\7") + bytes(sequence))))
        out.append(("h", plain[:21] + bytes([0xfc | 0]) + plain[22:], number(1 + 2, 1) + bytes([2, 1, 0x80]) + bytes(sequence)))
    for width in range(4):
        out.append(("h", plain[:21] + bytes([0xfc | width]) + plain[22:], (number(3, width + 1) + bytes([2, 1, 0x80])) * 2))
    for sets in (1, 2):
        arrays = b"".join(bytes([33]) + number(1, 2) + number(2, 2) + bytes([0x42, 1]) for _ in range(sets))
        out.append(("h", plain[:22] + bytes([sets]) + arrays, unit(1, 3, True)))
    frame = bytes([3 << 3 | 2, 0])
    for count in (1022, 1023, 1024, 1025):
        out.append(("a", b"", frame + bytes([2 << 3 | 2, 0]) * (count - 1)))
    for header in (bytes([3 << 3 | 2]), bytes([3 << 3 | 6, 0]), bytes([3 << 3 | 0]), bytes([3 << 3 | 4]), bytes([3 << 3 | 4, 0])):
        for length in (b"", b"\0", b"\x80\0", b"\x80\x80\x80\x80\0", b"\x80\x80\x80\x80\x80\0", b"\xff\xff\xff\xff\x0f", b"\x80\x80\x80\x80\x80"):
            out.append(("a", b"", header + length))
            out.append(("a", b"", header + length + bytes(3)))
    return out


def bit_valid(rng):
    def filler(count):
        return bytes(rng.randrange(3, 256) for _ in range(count))

    if rng.random() < 0.3:
        data = b""
        kinds = [rng.choice([1, 2, 4, 5, 7, 15]) for _ in range(rng.choice([0, 1, 2]))] + [rng.choice([3, 6])]
        rng.shuffle(kinds)
        for kind in kinds:
            payload = filler(rng.choice([0, 1, 5, 130]))
            length = len(payload)
            data += bytes([kind << 3 | 2]) + bytes([length & 0x7f | (0x80 if length > 0x7f else 0)]) + (bytes([length >> 7]) if length > 0x7f else b"") + payload
        return "a", b"", data
    width = rng.choice([1, 2, 3, 4])
    arrays = b""
    kinds = rng.sample([32, 33, 34], rng.choice([0, 1, 2, 3]))
    for kind in kinds:
        units = [bytes([kind << 1, 1]) + filler(rng.choice([0, 1, 4, 7])) for _ in range(rng.choice([0, 1, 1, 2]) if kind != 33 else 1)]
        arrays += bytes([kind]) + number(len(units), 2) + b"".join(number(len(unit), 2) + unit for unit in units)
    configuration = bytes([1]) + bytes(20) + bytes([0xfc | (width - 1), len(kinds)]) + arrays
    data = b""
    first = True
    for kind in [rng.choice([1, 19, 20, 21, 0]) for _ in range(rng.choice([1, 1, 2, 3]))] + [rng.choice([32, 34, 39, 40]) for _ in range(rng.choice([0, 1, 2]))]:
        body = bytes([kind << 1, 1, 0x80 if first and kind < 32 else 0]) + filler(rng.choice([0, 1, 5, 20]))
        first = first and kind >= 32
        data += number(len(body), width) + body
    return "h", configuration, data


def box(kind, body):
    return number(len(body) + 8, 4) + kind.encode() + body


def full(kind, version, flags, body):
    return box(kind, number(version, 1) + number(flags, 3) + body)


def size_property(width, height):
    return ("ispe", number(0, 4) + number(width, 4) + number(height, 4))


def aperture(width, height, x=0, y=0):
    return ("clap", b"".join(number(value, 4) for value in (width, 1, height, 1, x, 1, y, 1)))


def auxiliary(name):
    return ("auxC", number(0, 4) + name.encode() + b"\0")


def grid(columns, rows, width, height):
    return bytes([0, 0, rows - 1, columns - 1]) + number(width, 2) + number(height, 2)


CONFIGURATION = ("hvcC", bytes([1] * 23))


class Item:
    def __init__(self, kind="hvc1", data=bytes([0, 0, 0, 2, 0x26, 0x01]), properties=(), essential=(), in_data=False,
                 hidden=False, protection=0, external=0, method=None, offset=None):
        self.kind, self.data, self.properties, self.essential = kind, data, list(properties), set(essential)
        self.in_data, self.hidden, self.protection, self.external = in_data, hidden, protection, external
        self.method, self.offset = method, offset

    def copy(self):
        item = Item(self.kind, self.data, self.properties, self.essential, self.in_data, self.hidden, self.protection,
                    self.external, self.method, self.offset)
        return item


class Writer:
    def __init__(self):
        self.major, self.compatible = "heic", ["mif1", "heic"]
        self.primary = 1
        self.items, self.properties, self.references = [], [], []
        self.more_associations = b""
        self.more_boxes = b""
        self.offset_width, self.extra_parts, self.places_version = 4, 0, 1

    def copy(self):
        other = Writer()
        other.major, other.compatible, other.primary = self.major, list(self.compatible), self.primary
        other.items = [item.copy() for item in self.items]
        other.properties, other.references = list(self.properties), [(k, f, list(t)) for k, f, t in self.references]
        other.more_associations, other.more_boxes = self.more_associations, self.more_boxes
        other.offset_width, other.extra_parts, other.places_version = self.offset_width, self.extra_parts, self.places_version
        return other

    @staticmethod
    def single(width=96, height=64, transforms=()):
        writer = Writer()
        writer.properties = [size_property(width, height), CONFIGURATION, *transforms]
        writer.items = [Item(properties=range(1, len(writer.properties) + 1))]
        return writer

    @staticmethod
    def tiles(columns, rows, width, height, side=512):
        writer = Writer()
        writer.properties = [size_property(side, side), CONFIGURATION, size_property(width, height)]
        writer.items = [Item(properties=[1, 2], hidden=True) for _ in range(columns * rows)]
        writer.items.append(Item(kind="grid", data=grid(columns, rows, width, height), properties=[3], in_data=True))
        writer.primary = columns * rows + 1
        writer.references = [("dimg", writer.primary, list(range(1, columns * rows + 1)))]
        return writer

    def written(self):
        brands = box("ftyp", self.major.encode() + bytes(4) + b"".join(brand.encode() for brand in self.compatible))
        inside = b"".join(item.data for item in self.items if item.in_data)

        def meta(start):
            file, data = start, 0
            places = b""
            for index, item in enumerate(self.items):
                method = item.method if item.method is not None else (1 if item.in_data else 0)
                at = item.offset if item.offset is not None else (data if item.in_data else file)
                places += number(index + 1, 2 if self.places_version < 2 else 4) + number(method, 2) + number(item.external, 2) + number(1, 2) + number(at, self.offset_width) + number(len(item.data), 4)
                if item.in_data:
                    data += len(item.data)
                else:
                    file += len(item.data)
            entries = b"".join(
                full("infe", 2, 1 if item.hidden else 0, number(index + 1, 2) + number(item.protection, 2) + item.kind.encode() + b"\0")
                for index, item in enumerate(self.items))
            links = b"".join(
                number(index + 1, 2) + bytes([len(item.properties)]) + bytes(p | (0x80 if p in item.essential else 0) for p in item.properties)
                for index, item in enumerate(self.items))
            body = full("hdlr", 0, 0, bytes(4) + b"pict" + bytes(13))
            body += full("pitm", 0, 0, number(self.primary, 2))
            body += full("iinf", 0, 0, number(len(self.items), 2) + entries)
            body += full("iref", 0, 0, b"".join(box(kind, number(frm, 2) + number(len(to), 2) + b"".join(number(t, 2) for t in to))
                                                 for kind, frm, to in self.references))
            associations = full("ipma", 0, 0, number(len(self.items), 4) + links)
            body += box("iprp", box("ipco", b"".join(box(k, b) for k, b in self.properties)) + associations + self.more_associations)
            body += box("idat", inside)
            extra = b""
            if self.extra_parts:
                part = number(0, self.offset_width) + number(1, 4)
                extra = number(200, 2) + bytes(4) + number(self.extra_parts, 2) + part * self.extra_parts
            body += full("iloc", self.places_version, 0, bytes([self.offset_width << 4 | 4, 0x00]) + number(len(self.items) + bool(self.extra_parts), 2 if self.places_version < 2 else 4) + places + extra)
            return full("meta", 0, 0, body + self.more_boxes)

        start = len(brands) + len(meta(0)) + 8
        return brands + meta(start) + box("mdat", b"".join(item.data for item in self.items if not item.in_data))


def turn(quarters):
    return ("irot", bytes([quarters]))


def mirror(axis):
    return ("imir", bytes([axis]))


def heif_variants():
    out = []
    for transforms in ([], [turn(0)], [turn(1)], [turn(2)], [turn(3)], [mirror(0)], [mirror(1)], [turn(1), mirror(0)], [mirror(1), turn(3)],
                       [turn(3), mirror(1)], [turn(255), mirror(255)]):
        out.append(Writer.single(transforms=transforms).written())
    for clap in (aperture(80, 60), aperture(80, 60, -8, -2), aperture(200, 60), aperture(80, 60, 9, 0), aperture(80, 60, -9, 0),
                 aperture(1, 1), aperture(96, 64), aperture(97, 64), aperture(0, 5), aperture(96, 64, 1, 1)):
        for order in ([clap], [clap, turn(1), mirror(0)], [turn(1), clap], [mirror(1), clap, turn(3)], [turn(2), clap]):
            out.append(Writer.single(transforms=order).written())
    for major, compatible in (("heic", ["mif1", "heic"]), ("heix", ["mif1"]), ("mif1", ["mif1", "heic"]), ("mif1", ["mif1", "miaf"]),
                              ("mif1", ["mif1", "avif"]), ("mif1", ["hevc"]), ("heim", ["mif1"]), ("heis", ["mif1"]), ("miaf", ["mif1", "heic"]),
                              ("avif", ["mif1", "miaf"]), ("avif", ["mif1", "heic"]), ("heic", ["mif1", "avif"]), ("isom", ["isom", "iso2"]),
                              ("msf1", ["mif1", "heic"]), ("avis", ["mif1", "avif"]), ("mif2", []), ("heic", ["xxxx"] * 70)):
        writer = Writer.single()
        writer.major, writer.compatible = major, compatible
        out.append(writer.written())
    for columns, rows, width, height, side in ((8, 6, 4032, 3024, 512), (7, 6, 4032, 3024, 512), (9, 6, 4032, 3024, 512), (8, 5, 4032, 3024, 512),
                                               (32, 33, 1024, 1056, 32), (32, 32, 1024, 1024, 32), (20, 20, 10000, 10000, 500),
                                               (20, 20, 10001, 10000, 512), (2, 2, 8001, 8001, 8000), (1, 1, 96, 64, 96), (4, 3, 2000, 1500, 512),
                                               (32, 32, 1024, 1024, 32), (3, 1, 100, 10, 40), (2, 2, 100, 100, 99), (2, 2, 100, 100, 50)):
        out.append(Writer.tiles(columns, rows, width, height, side).written())
    photo = Writer.tiles(8, 6, 4032, 3024)
    fewer = photo.copy()
    fewer.references[0][2].pop()
    out.append(fewer.written())
    other = photo.copy()
    other.properties.append(("av1C", bytes([0x81, 0, 0x0c, 0])))
    other.items[3] = Item(kind="av01", properties=[1, 4])
    out.append(other.written())
    uneven = photo.copy()
    uneven.properties.append(size_property(256, 512))
    uneven.items[3].properties = [4, 2]
    out.append(uneven.written())
    shared = photo.copy()
    shared.items[0].data = bytes([7]) * 4096
    out.append(shared.written())
    whole = shared.written()
    start = len(whole) - 4096 - 47 * 6
    for index in range(1, 48):
        shared.items[index].offset = start
        shared.items[index].data = shared.items[0].data
    out.append(shared.written()[:len(whole)])
    for width, height in ((65537, 1), (10001, 10000), (0, 64), (65536, 65536), (65536, 1), (1, 1), (10000, 10000)):
        out.append(Writer.single(width, height).written())
    alpha = Writer.single()
    alpha.properties.append(auxiliary("urn:mpeg:hevc:2015:auxid:1"))
    alpha.items.append(Item(properties=[1, 2, 3]))
    alpha.references = [("auxl", 2, [1])]
    out.append(alpha.written())
    for name in ("urn:mpeg:hevc:2015:auxid:2", "urn:mpeg:mpegB:cicp:systems:auxiliary:alpha", "urn:mpeg:hevc:2015:auxid:1x", ""):
        changed = alpha.copy()
        changed.properties[2] = auxiliary(name)
        out.append(changed.written())
    smaller = alpha.copy()
    smaller.properties.append(size_property(48, 32))
    smaller.items[1].properties = [4, 2, 3]
    out.append(smaller.written())
    swapped = alpha.copy()
    swapped.references = [("auxl", 1, [2])]
    out.append(swapped.written())
    both = alpha.copy()
    both.items.append(Item(properties=[1, 2, 3]))
    both.references = [("auxl", 2, [1]), ("auxl", 3, [1])]
    out.append(both.written())

    def without(change):
        writer = Writer.single()
        change(writer)
        out.append(writer.written())

    without(lambda w: None)
    without(lambda w: (w.properties.append(("lsel", bytes(2))), w.items[0].properties.append(3), w.items[0].essential.add(3)))
    without(lambda w: (w.properties.append(("zzzz", bytes(2))), w.items[0].properties.append(3)))
    without(lambda w: w.items[0].properties.append(9))
    without(lambda w: setattr(w.items[0], "kind", "jpeg"))
    without(lambda w: setattr(w.items[0], "protection", 1))
    without(lambda w: setattr(w.items[0], "external", 1))
    without(lambda w: setattr(w.items[0], "method", 2))
    without(lambda w: setattr(w.items[0], "method", 17))
    without(lambda w: setattr(w.items[0], "offset", 1 << 30))
    without(lambda w: setattr(w.items[0], "data", b""))
    without(lambda w: setattr(w, "primary", 2))
    without(lambda w: w.properties.__setitem__(0, size_property(0, 64)))
    without(lambda w: setattr(w.items[0], "properties", [1]))
    without(lambda w: setattr(w.items[0], "properties", [2]))
    for more in (full("pitm", 0, 0, number(1, 2)), full("iinf", 0, 0, bytes(2)), full("iloc", 1, 0, bytes([0x44, 0, 0, 0])), box("iprp", b""),
                 full("iref", 0, 0, b""), box("idat", b"xyz"), box("free", b"")):
        writer = Writer.single()
        writer.more_boxes = more
        out.append(writer.written())
    for count in (4094, 4095, 4096, 4097):
        writer = Writer.single()
        writer.more_associations = full("ipma", 1, 0, number(count, 4) + b"".join(number(100 + i, 4) + b"\0" for i in range(count)))
        out.append(writer.written())
    for links in (63, 64, 65):
        writer = Writer.single()
        writer.more_associations = full("ipma", 1, 0, number(1, 4) + number(1, 4) + bytes([links]) + bytes([1]) * links)
        out.append(writer.written())
    colors = Writer.single()
    colors.properties += [("colr", b"nclx" + number(12, 2) + number(13, 2) + number(6, 2) + bytes([0x80])), ("colr", b"nclx" + number(1, 2) + number(1, 2) + number(1, 2) + bytes([0])),
                          ("colr", b"prof" + b"ICCDATA"), ("colr", b"rICC" + b"MORE"), ("colr", b"zzzz"), ("colr", b"nclx" + bytes(3))]
    colors.items[0].properties += [3, 4, 5, 6, 7, 8]
    out.append(colors.written())
    for size in (65535, 65536, 65537):
        writer = Writer.single()
        writer.properties[1] = ("hvcC", bytes([1]) * size)
        out.append(writer.written())
    for before in (61, 62, 63):
        writer = Writer.single()
        writer.major, writer.compatible = "xxxx", ["xxxx"] * before + ["heic"]
        out.append(writer.written())
    for version in (b"\2", b"\3"):
        out.append(Writer.single().written().replace(b"iloc\1", b"iloc" + version))
    for version in (2, 3):
        writer = Writer.single()
        writer.places_version = version
        out.append(writer.written())
    for parts in (4094, 4095, 4096):
        writer = Writer.single()
        writer.extra_parts = parts
        out.append(writer.written())
    for offset in (None, (1 << 40) - 1, 1 << 40, 1 << 44, 1 << 63):
        writer = Writer.single()
        writer.offset_width = 8
        writer.items[0].offset = offset
        out.append(writer.written())
    for offset in (1 << 40, 1 << 44, 1 << 47, 1 << 48, 1 << 52):
        writer = Writer.single()
        writer.offset_width = 8
        writer.items.append(Item(hidden=True, offset=offset))
        out.append(writer.written())
    return out


def jpeg_segment(marker, body):
    return bytes([0xff, marker]) + number(len(body) + 2, 2) + body


def exif(value, kind=3, offset=8, count=1, little=False):
    order = b"II" + struct.pack("<H", 42) if little else b"MM" + struct.pack(">H", 42)
    fmt = "<" if little else ">"
    entries = struct.pack(fmt + "HHIHH", 0x0112, kind, count, value, 0)
    return jpeg_segment(0xe1, b"Exif\0\0" + order + struct.pack(fmt + "I", offset) + struct.pack(fmt + "H", 2) +
                        struct.pack(fmt + "HHIHH", 0x010f, 2, 1, 0, 0) + entries + bytes(4))


def jpeg(frame=0xc0, before=b"", width=512, height=256):
    return b"\xff\xd8" + before + jpeg_segment(frame, bytes([8]) + number(height, 2) + number(width, 2) + bytes([1, 0, 0x11, 0])) + jpeg_segment(0xda, bytes([1, 0, 0]))


def png_chunk(kind, body):
    return number(len(body), 4) + kind + body + bytes(4)


def png(width=64, height=32, color=2, chunks=()):
    header = number(width, 4) + number(height, 4) + bytes([8, color, 0, 0, 0])
    return b"\x89PNG\r\n\x1a\n" + number(13, 4) + b"IHDR" + header + bytes(4) + b"".join(chunks) + png_chunk(b"IDAT", b"x" * 8) + png_chunk(b"IEND", b"")


def riff(chunks):
    body = b"WEBP" + b"".join(chunks)
    return b"RIFF" + struct.pack("<I", len(body)) + body


def webp_chunk(kind, body):
    return kind + struct.pack("<I", len(body)) + body + (b"\0" if len(body) & 1 else b"")


def vp8x(flags, width, height):
    return webp_chunk(b"VP8X", bytes([flags, 0, 0, 0]) + struct.pack("<I", width - 1)[:3] + struct.pack("<I", height - 1)[:3])


def vp8(width, height, length=None):
    body = bytes([0x30, 0, 0, 0x9d, 1, 0x2a]) + struct.pack("<HH", width, height)
    chunk = b"VP8 " + struct.pack("<I", len(body) if length is None else length) + body
    return chunk


def vp8l(width, height, signature=0x2f, flags=0):
    bits = (width - 1) | (height - 1) << 14 | flags << 28
    return b"VP8L" + struct.pack("<I", 5) + bytes([signature]) + struct.pack("<I", bits & 0xffffffff) + b"\0"


def anmf(milliseconds, size=16):
    return webp_chunk(b"ANMF", bytes(12) + struct.pack("<I", milliseconds)[:3] + bytes(max(0, size - 15)))


def header_seeds(rng):
    out = []
    for frame in (0xc0, 0xc1, 0xc2, 0xc3, 0xc5, 0xc9, 0xcd, 0xcf):
        out.append(jpeg(frame))
    for value in range(0, 10):
        out.append(jpeg(before=exif(value)))
        out.append(jpeg(before=exif(value, little=True)))
    for segment in (exif(6, kind=4), exif(6, count=2), exif(6, offset=7), exif(6, offset=200), exif(3) + exif(6),
                    jpeg_segment(0xe1, b"http://ns") + exif(3), jpeg_segment(0xe2, bytes(100)) + exif(8, offset=0xffffffff)):
        out.append(jpeg(before=segment))
    out.append(jpeg(before=jpeg_segment(0xc0, bytes([8, 1, 0, 1, 0, 1, 0, 0x11, 0]))))
    for marker in (0x01, 0xd0, 0xd7, 0xd8, 0xd9):
        out.append(jpeg(before=bytes([0xff, marker])))
    out.append(jpeg(before=bytes([0xff, 0xe0, 0, 1])))
    out.append(jpeg(before=bytes([0xff, 0xe0, 0xff, 0xff])))
    out.append(jpeg(before=bytes([0xff, 0xff, 0xff, 0, 0xff, 0xe0, 0, 2])))
    for width, height in ((10000, 10000), (10001, 10000), (65537, 1), (0, 32), (1, 1), (65535, 1), (1, 65535)):
        out.append(jpeg(width=width % 65536, height=height % 65536))
        out.append(png(width, height))
    for color in (0, 2, 3, 4, 6):
        out.append(png(color=color))
    out.append(png(chunks=[png_chunk(b"tRNS", b"\0\0")]))
    out.append(png(chunks=[png_chunk(b"eXIf", b"MM\0*\0\0\0\x08\0\x01\x01\x12\0\x03\0\0\0\x01\0\x08\0\0"), png_chunk(b"eXIf", b"")]))
    out.append(png(chunks=[png_chunk(b"eXIf", b"")]))
    for length in (4095, 4096, 4097, 9000):
        out.append(png(chunks=[png_chunk(b"iCCP", b"x" * length), png_chunk(b"iCCP", b"y" * 5000)]))
    for version in (b"GIF87a", b"GIF89a", b"GIF88a", b"GIF89"):
        out.append(version + bytes([64, 1, 240, 0]))
        out.append(version + bytes([64, 1, 240]))
    out.append(riff([vp8(64, 32)]))
    out.append(riff([vp8l(64, 32, flags=1)]))
    out.append(riff([vp8l(64, 32)]))
    out.append(riff([vp8l(16384, 16384)]))
    for chunks in ([vp8(64, 32)], [vp8(65, 32)], [vp8(64, 33)], [vp8(64, 32), vp8(16, 16)], [vp8(64, 32, 9)], [vp8(64, 32, 11)], [vp8(65, 32, 200)],
                   [vp8l(64, 32)], [vp8l(65, 32)], [vp8l(64, 32), vp8l(16, 16)], [vp8l(64, 32, signature=0x2e)],
                   [webp_chunk(b"ALPH", bytes(9)), webp_chunk(b"EXIF", b"II"), webp_chunk(b"EXIF", b"")], [webp_chunk(b"EXIF", bytes([0x49, 0x49, 0x30]))],
                   [anmf(40), anmf(1), anmf(1000)], [anmf(40)] * 4096, [anmf(40)] * 4097, [anmf(65535, 20), anmf(0, 5)], [webp_chunk(b"ANMF", b"")],
                   [vp8(64, 32), webp_chunk(b"ANMF", bytes(3))]):
        for flags in (0, 0x02, 0x10, 0x12, 0x08):
            for canvas in ((64, 32), (65, 33), (1, 1), (16384, 16384)):
                if len(chunks) > 100 and flags != 0x02:
                    continue
                out.append(riff([vp8x(flags, *canvas)] + list(chunks)))
    odd = riff([webp_chunk(b"VP8X", bytes([0, 0, 0, 0]) + bytes([63, 0, 0, 31, 0, 0]) + b"\0\0\0"), vp8(64, 32)])
    out.append(odd)
    out.append(b"RIFF\0\0\0\0WAVEfmt ")
    out.append(b"RIFF\0\0\0\0WEBPALPH\0\0\0\0")
    out.append(b"%PDF-1.7")
    out.append(b"")
    out.append(b"\xff\xd8\xff\xe0ftyp" + bytes(0x6670) + jpeg(before=exif(6))[2:])
    out.append(b"RIFF" + number(0, 4) + b"WEBPVP8X" + bytes(14))
    return out


def jp2_seeds(rng):
    out = []

    def codestream(right=64, bottom=32, left=0, top=0, components=3, precision=7, length=None):
        body = bytes([0xff, 0x4f, 0xff, 0x51]) + number(38 + components * 3 if length is None else length, 2) + number(0, 2)
        body += number(right, 4) + number(bottom, 4) + number(left, 4) + number(top, 4) + bytes(16) + number(components, 2)
        body += bytes([precision, 1, 1]) * components
        return body

    def jbox(kind, body, length=None):
        return number(len(body) + 8 if length is None else length, 4) + kind + body

    def container(width=64, height=32, depth=7, code=None, extra=b"", header_length=None):
        ihdr = jbox(b"ihdr", number(height, 4) + number(width, 4) + number(3, 2) + bytes([depth, 7, 0, 0]))
        return (number(12, 4) + b"jP  " + number(0x0d0a870a, 4) + jbox(b"ftyp", b"jp2 \0\0\0\0jp2 ") + extra +
                jbox(b"jp2h", ihdr, header_length) + jbox(b"jp2c", code if code is not None else codestream()))

    for components in (0, 1, 3, 4):
        out.append(codestream(components=components))
    for right, bottom, left, top in ((64, 32, 0, 0), (10, 10, 10, 0), (5, 10, 10, 0), (65537, 1, 0, 0), (65536, 65536, 0, 0), (0xffffffff, 1, 0, 0)):
        out.append(codestream(right, bottom, left, top))
    for precision in (0, 7, 15, 31, 127, 128, 255):
        out.append(codestream(precision=precision))
    out.append(codestream(length=40))
    for depth in (0, 7, 31, 127, 128, 254, 255):
        out.append(container(depth=depth))
    for width, height in ((64, 32), (0, 32), (65536, 1), (65537, 1), (1, 1), (100, 100)):
        out.append(container(width, height))
    out.append(container(code=codestream(right=100, bottom=100, precision=15)))
    out.append(container(code=b"xx"))
    out.append(container(extra=jbox(b"free", b"abc")))
    out.append(container(extra=jbox(b"free", b"abc", 0)))
    out.append(container(extra=jbox(b"free", b"abc", 1) + number(0x10, 8)))
    out.append(container(extra=jbox(b"jp2h", b"")))
    out.append(container(header_length=0))
    out.append(container(header_length=1))
    out.append(container(header_length=7))
    out.append(container(header_length=0xffffffff))
    out.append(number(12, 4) + b"jP  " + number(0x0d0a870a, 4))
    for image in (jpeg(), jpeg(0xc2), jpeg(0xc9), jpeg(0xc4), jpeg(0xc3)):
        out.append(image)
    for components in (0, 1, 3, 255):
        frame = bytes([8]) + number(100, 2) + number(200, 2) + bytes([components]) + bytes(3 * components)
        for length in (8 + 3 * components, 9 + 3 * components, 0):
            out.append(b"\xff\xd8" + jpeg_segment(0xe0, b"JFIF\0") + bytes([0xff, 0xc0]) + number(length, 2) + frame + jpeg_segment(0xda, b"\1\0\0"))
    for depth in (0, 1, 8, 12, 16, 32, 33):
        out.append(b"\xff\xd8" + bytes([0xff, 0xc0]) + number(11, 2) + bytes([depth]) + number(10, 2) + number(10, 2) + bytes([1, 0, 0, 0]) + jpeg_segment(0xda, b"\1\0\0"))
    out.append(b"\xff\xd8" + jpeg()[2:] [: -len(jpeg_segment(0xda, bytes([1, 0, 0])))] + jpeg_segment(0xc0, bytes([8, 0, 1, 0, 1, 1, 0, 0x11, 0])) + jpeg_segment(0xda, b"\1\0\0"))
    out.append(b"\xff\xd8" + bytes([0xff, 0xdd, 0, 0, 0xff, 0xfe, 0, 1, 0xff, 0xc4, 0, 2]))
    out.append(b"\xff\xd8" + bytes([0xff, 0xff, 0xff, 0xd3, 0xff, 0x01]) + jpeg()[2:])
    return out
