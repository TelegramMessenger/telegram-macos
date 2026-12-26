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
