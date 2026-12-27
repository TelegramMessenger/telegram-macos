from random import Random

from compare_fonts import stream


RGB = b"/ColorSpace/DeviceRGB"
RAMP = b"/Function<</FunctionType 2/Domain[0 1]/C0[1 .1 0]/C1[0 .6 1]/N 1>>"
DECODE = b"/Decode[0 40 0 20 0 1 0 1 0 1]"


def shade(fields, data=None, ops=b"/S sh"):
    if data is None:
        return ops, b"/Shading<</S<<" + fields + b">>>>", []
    return ops, b"/Shading<</S 5 0 R>>", [stream(data, fields)]


def packed(fields):
    word = 0
    size = 0
    for value, bits in fields:
        word = (word << bits) | value
        size += bits
    return (word << (-size % 8)).to_bytes((size + 7) // 8, "big")


def mesh(kind, coordinate, component, flag, ramp=False):
    fields = b"/ShadingType %d/BitsPerCoordinate %d/BitsPerComponent %d/BitsPerFlag %d" % (
        kind, coordinate, component, flag)
    fields += RGB + DECODE + (RAMP if ramp else b"")
    if kind == 5:
        fields += b"/VerticesPerRow 3"
        flag = 0
    levels = (1 << component) - 1
    limit = (1 << coordinate) - 1
    points = [(0, 0), (1, 7), (2, 12), (0, 20), (7, 18), (12, 17),
              (20, 20), (19, 12), (18, 7), (20, 0), (14, 3), (6, 2),
              (7, 6), (6, 13), (14, 14), (12, 8)]

    def position(x, y):
        return [(x * limit // 20, coordinate), (y * limit // 20, coordinate)]

    def color(i):
        channels = [i * levels // 5] if ramp else [levels if j == i % 4 else 0 for j in range(3)]
        return [(channel, component) for channel in channels]

    output = bytearray()
    if kind < 6:
        for i, (x, y) in enumerate([(0, 0), (12, 1), (20, 0), (2, 20), (10, 18), (20, 20)]):
            code = [0, 0, 0, 1, 2, 3][i] if flag else 0
            output.extend(packed([(code, flag)] + position(x, y) + color(i)))
    else:
        for code in ([0, 1, 2, 3] if flag else [0]):
            items = [(code, flag)]
            for x, y in points[(4 if code else 0):(12 if kind == 6 else 16)]:
                items.extend(position(x, y))
            for i in range(2 if code else 4):
                items.extend(color(i + (2 if code else 0)))
            output.extend(packed(items))
    return fields, bytes(output)


def cases():
    yield shade(b"/ShadingType 1/Function/Identity/Matrix[40 0 0 20 0 0]" + RGB)
    yield shade(b"/ShadingType 1/Function/Identity/Domain[0 25 0 7]/Background[1 0 1]" + RGB,
                ops=b"2 0 14 20 re W n /S sh")
    yield shade(b"/ShadingType 1/Function/Identity/Matrix[0 0 0 0 0 0]" + RGB)
    yield shade(b"/ShadingType 1/Matrix[10 2 -2 10 10 1]/BBox[10 0 25 15]" + RGB + RAMP)
    for kind, coords in [(2, b"0 0 0 0"), (2, b"10 1 24 16"), (3, b"8 6 2 18 6 12"),
                         (3, b"20 10 0 20 10 9"), (3, b"14 6 9 16 10 1"), (3, b"12 8 1 30 12 7")]:
        fields = b"/ShadingType %d/Coords[" % kind + coords + b"]" + RGB + RAMP
        for extend in [b"true false", b"false true", b"false false", b"true true"]:
            yield shade(fields + b"/Extend[" + extend + b"]/Domain[1 0]/Background[.3 .6 .7]/BBox[3 2 37 19]")
        yield (b"/Pattern cs /P scn 0 0 40 20 re f",
               b"/Pattern<</P<</PatternType 2/Matrix[1 .2 -.1 1 3 0]/Shading<<" + fields + b">>>>>>", [])
    rng = Random(4529)
    for kind in range(4, 8):
        for i, coordinate in enumerate((1, 2, 4, 8, 12, 16, 24, 32)):
            fields, data = mesh(kind, coordinate, (1, 2, 4, 8, 12, 16)[i % 6], (0, 2, 4, 8)[i % 4], i % 3 == 1)
            yield shade(fields, data)
            yield shade(fields + b"/BBox[1 2 38 17]/Background[.8 .2 .4]", data, b".9 0 .1 1 2 0 cm /S sh")
            if coordinate == 8:
                for n in range(len(data)):
                    yield shade(fields, data[:n])
                for n in range(len(data)):
                    damaged = bytearray(data)
                    damaged[n] ^= rng.randrange(1, 256)
                    yield shade(fields, bytes(damaged))
                for old, new in [(b"/BitsPerCoordinate 8", b"/BitsPerCoordinate 33"),
                                 (b"/BitsPerComponent 8", b"/BitsPerComponent 0"),
                                 (b"/Decode", b"/Unknown"),
                                 (b"/VerticesPerRow 3", b"/VerticesPerRow 65536"),
                                 (b"/BitsPerFlag 8", b"/BitsPerFlag 6")]:
                    if old in fields:
                        yield shade(fields.replace(old, new), data)
