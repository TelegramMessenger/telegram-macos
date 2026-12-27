"""Writes HEIF files for compare_canvas.py."""


def number(value, width):
    return (value & ((1 << (8 * width)) - 1)).to_bytes(width, "big")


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
