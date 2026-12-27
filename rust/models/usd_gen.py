import copy
import math
import random
import struct
import sys
import tempfile
from array import array
from pathlib import Path

KINDS = {name: index + 1 for index, name in enumerate(
    "bool uchar int uint int64 uint64 half float double string token asset matrix2d matrix3d matrix4d quatd quatf quath "
    "vec2d vec2f vec2h vec2i vec3d vec3f vec3h vec3i vec4d vec4f vec4h vec4i dictionary tokenListOp stringListOp pathListOp "
    "referenceListOp intListOp int64ListOp uintListOp uint64ListOp pathVector tokenVector specifier permission variability "
    "variantSelectionMap timeSamples payload doubleVector layerOffsetVector stringVector valueBlock value unregisteredValue "
    "unregisteredValueListOp payloadListOp timeCode".split())}
ARRAY, INLINED, COMPRESSED = 1 << 63, 1 << 62, 1 << 61


def f32(value):
    return struct.unpack("<f", struct.pack("<f", value))[0]


def lz4_block(data):
    out = bytearray()
    size = len(data)
    table = {}
    anchor = 0
    index = 0
    limit = size - 12

    def emit(literal_end, match_length, offset):
        literals = literal_end - anchor
        token = min(literals, 15) << 4
        if match_length is not None:
            token |= min(match_length - 4, 15)
        out.append(token)
        if literals >= 15:
            rest = literals - 15
            while rest >= 255:
                out.append(255)
                rest -= 255
            out.append(rest)
        out.extend(data[anchor:literal_end])
        if match_length is not None:
            out.extend(struct.pack("<H", offset))
            if match_length - 4 >= 15:
                rest = match_length - 4 - 15
                while rest >= 255:
                    out.append(255)
                    rest -= 255
                out.append(rest)

    while index < limit:
        key = data[index:index + 4]
        found = table.get(key)
        table[key] = index
        if found is not None and index - found <= 65535:
            length = 4
            while index + length < size - 5 and data[found + length] == data[index + length]:
                length += 1
            emit(index, length, index - found)
            index += length
            anchor = index
        else:
            index += 1
    emit(size, None, 0)
    return bytes(out)


def compress(data):
    return b"\0" + lz4_block(bytes(data))


def literal_compress(data):
    data = bytes(data)
    out = bytearray(b"\0")
    literals = len(data)
    out.append(min(literals, 15) << 4)
    if literals >= 15:
        rest = literals - 15
        while rest >= 255:
            out.append(255)
            rest -= 255
        out.append(rest)
    out.extend(data)
    return bytes(out)


def encode_integers(values, wide=False):
    width = 8 if wide else 4
    counts = {}
    previous = 0
    deltas = []
    for value in values:
        delta = value - previous
        if not wide:
            delta = (delta + (1 << 31)) % (1 << 32) - (1 << 31)
        deltas.append(delta)
        previous = value
        counts[delta] = counts.get(delta, 0) + 1
    common = max(counts, key=counts.get) if counts else 0
    codes = bytearray((len(values) * 2 + 7) // 8)
    body = bytearray()
    small, medium = (2, 4) if wide else (1, 2)
    for index, delta in enumerate(deltas):
        if delta == common:
            code = 0
        elif -(1 << (small * 8 - 1)) <= delta < (1 << (small * 8 - 1)):
            code = 1
            body += delta.to_bytes(small, "little", signed=True)
        elif -(1 << (medium * 8 - 1)) <= delta < (1 << (medium * 8 - 1)):
            code = 2
            body += delta.to_bytes(medium, "little", signed=True)
        else:
            code = 3
            body += delta.to_bytes(width, "little", signed=True)
        codes[index >> 2] |= code << ((index & 3) * 2)
    return common.to_bytes(width, "little", signed=True) + bytes(codes) + bytes(body)


def block(data, level=1):
    packed = compress(data) if level else literal_compress(data)
    return struct.pack("<Q", len(packed)) + packed


class Attr:
    def __init__(self, name, kind, value, interpolation=None, element_size=None, samples=None, usd=None, connect=None):
        self.name, self.kind, self.value, self.interpolation, self.element_size, self.samples = name, kind, value, interpolation, element_size, samples
        self.usd = usd
        self.connect = connect
        self.pathonly = False


class Node:
    def __init__(self, name, type_name="", attrs=None, rels=None, children=None, meta=None):
        self.name, self.type_name = name, type_name
        self.attrs, self.rels, self.children = attrs or [], rels or {}, children or []
        self.meta = meta or {}
        self.rel_meta = {}
        self.pathonly = False
        self.refs, self.payloads, self.inherits, self.specializes = [], [], [], []
        self.variant_sets, self.selection = {}, {}

    def add(self, child):
        self.children.append(child)
        return child


TOKEN_ATTR = {"token", "token[]"}
COMPONENTS = {"float3[]": 3, "float2[]": 2, "int[]": 1, "float[]": 1, "double3": 3, "matrix4d[]": 16, "quatf[]": 4, "float3": 3, "half3[]": 3}
USDA_TYPE = {"matrix4d": "matrix4d", "quatf": "quatf", "float3[]": "point3f[]", "float2[]": "texCoord2f[]", "int[]": "int[]", "float[]": "float[]", "double3": "double3", "matrix4d[]": "matrix4d[]",
             "quatf[]": "quatf[]", "token[]": "token[]", "token": "token", "float3": "color3f", "half3[]": "half3[]", "double": "double", "bool": "bool", "string": "string"}


def number(value):
    if isinstance(value, int):
        return str(value)
    return repr(value) if value == value and abs(value) != math.inf else "0"


def single(value):
    if isinstance(value, int) or value != value or abs(value) == math.inf:
        return number(value)
    return "%.9g" % value


def tuples(flat, width):
    return "[" + ", ".join("(" + ", ".join(single(v) for v in flat[i:i + width]) + ")" for i in range(0, len(flat), width)) + "]"


def usda_value(kind, value):
    if kind in ("token[]",):
        return "[" + ", ".join('"%s"' % item for item in value) + "]"
    if kind == "token" or kind == "string":
        return '"%s"' % value
    if kind == "int[]":
        return "[" + ", ".join(number(v) for v in value) + "]"
    if kind == "float[]":
        return "[" + ", ".join(single(v) for v in value) + "]"
    if kind in ("float3[]", "float2[]", "quatf[]", "half3[]"):
        return tuples(value, COMPONENTS[kind])
    if kind == "float3":
        return "(" + ", ".join(single(v) for v in value) + ")"
    if kind == "double3":
        return "(" + ", ".join(number(v) for v in value) + ")"
    if kind == "matrix4d[]":
        rows = []
        for start in range(0, len(value), 16):
            rows.append("( " + ", ".join("(" + ", ".join(number(v) for v in value[start + r * 4:start + r * 4 + 4]) + ")" for r in range(4)) + " )")
        return "[" + ", ".join(rows) + "]"
    if kind == "matrix4d":
        return "( " + ", ".join("(" + ", ".join(number(v) for v in value[r * 4:r * 4 + 4]) + ")" for r in range(4)) + " )"
    if kind == "quatf":
        return "(" + ", ".join(number(v) for v in value) + ")"
    if kind == "double":
        return number(value)
    if kind == "bool":
        return "true" if value else "false"
    raise ValueError(kind)


def write_usda(root, path, default_prim=None, meta=None, sublayers=None):
    out = ["#usda 1.0\n(\n"]
    if default_prim:
        out.append('    defaultPrim = "%s"\n' % default_prim)
    if sublayers:
        out.append("    subLayers = [%s]\n" % ", ".join("@%s@" % item for item in sublayers))
    for key, value in (meta or {}).items():
        out.append("    %s = %s\n" % (key, number(value)))
    out.append(")\n\n")

    def ref_text(asset, target):
        return ("@%s@" % asset if asset else "") + ("<%s>" % target if target else "")

    def statements(node, pad):
        for attr in node.attrs:
            type_name = attr.usd or USDA_TYPE.get(attr.kind, attr.kind)
            metadata = []
            if attr.interpolation:
                metadata.append('interpolation = "%s"' % attr.interpolation)
            if attr.element_size:
                metadata.append("elementSize = %d" % attr.element_size)
            suffix = ""
            if metadata:
                suffix = " (\n%s    %s\n%s)" % (pad, ("\n" + pad + "    ").join(metadata), pad)
            if attr.samples is not None:
                out.append("%s    %s %s.timeSamples = {\n" % (pad, type_name, attr.name))
                for time, value in attr.samples:
                    out.append("%s        %s: %s,\n" % (pad, number(time), usda_value(attr.kind, value)))
                out.append("%s    }\n" % pad)
            elif attr.value is None:
                out.append("%s    %s %s%s\n" % (pad, type_name, attr.name, suffix))
                if attr.connect:
                    targets = ", ".join("<%s>" % t for t in attr.connect)
                    out.append("%s    %s %s.connect = %s\n" % (pad, type_name, attr.name, targets if len(attr.connect) != 1 else "<%s>" % attr.connect[0]))
            else:
                value = "@%s@" % attr.value if attr.kind == "asset" else usda_value(attr.kind, attr.value)
                out.append("%s    %s %s = %s%s\n" % (pad, type_name, attr.name, value, suffix))
                if attr.connect:
                    out.append("%s    %s %s.connect = <%s>\n" % (pad, type_name, attr.name, attr.connect[0]))
        for name, targets in node.rels.items():
            suffix = ""
            if name in node.rel_meta:
                suffix = ' (\n%s        bindMaterialAs = "%s"\n%s    )' % (pad, node.rel_meta[name], pad)
            body = "[%s]" % ", ".join("<%s>" % t for t in targets) if len(targets) != 1 else "<%s>" % targets[0]
            out.append("%s    rel %s = %s%s\n" % (pad, name, body, suffix))
        for child in node.children:
            emit(child, len(pad) // 4 + 1)
        for set_name, variants in node.variant_sets.items():
            out.append('%s    variantSet "%s" = {\n' % (pad, set_name))
            for name, variant in variants.items():
                out.append('%s        "%s" {\n' % (pad, name))
                statements(variant, pad + "        ")
                out.append("%s        }\n" % pad)
            out.append("%s    }\n" % pad)

    def emit(node, depth):
        pad = "    " * depth
        type_name = node.type_name + " " if node.type_name else ""
        entries = ["%s    %s = %s\n" % (pad, key, "true" if flag else "false") for key, flag in node.meta.items()]
        refs = [ref_text(*item) for item in node.refs if ref_text(*item)]
        if refs:
            entries.append("%s    references = [%s]\n" % (pad, ", ".join(refs)))
        payloads = [ref_text(*item) for item in node.payloads if ref_text(*item)]
        if payloads:
            entries.append("%s    payload = %s\n" % (pad, payloads[0]))
        if node.inherits:
            entries.append("%s    inherits = [%s]\n" % (pad, ", ".join("<%s>" % t for t in node.inherits)))
        if node.specializes:
            entries.append("%s    specializes = [%s]\n" % (pad, ", ".join("<%s>" % t for t in node.specializes)))
        if node.selection:
            entries.append("%s    variants = {\n%s}\n" % (pad, "".join('%s        string %s = "%s"\n' % (pad, key, value) for key, value in node.selection.items())))
        meta_text = " (\n" + "".join(entries) + pad + ")" if entries else ""
        out.append('%sdef %s"%s"%s\n%s{\n' % (pad, type_name, node.name, meta_text, pad))
        statements(node, pad)
        out.append("%s}\n" % pad)

    emit(root, 0)
    Path(path).write_text("".join(out))


class Crate:
    def __init__(self, minor=8, compression=1):
        self.minor, self.compression = minor, compression
        self.tokens = {"": 0}
        self.token_list = [""]
        self.blob = bytearray()
        self.fields = {}
        self.field_list = []
        self.field_sets = []
        self.field_set_index = {}
        self.specs = []
        self.nodes = []
        self.strings = []
        self.string_index = {}

    def token(self, text):
        found = self.tokens.get(text)
        if found is None:
            found = self.tokens[text] = len(self.token_list)
            self.token_list.append(text)
        return found

    def field(self, name, rep):
        key = (name, rep)
        self.token(name)
        found = self.fields.get(key)
        if found is None:
            found = self.fields[key] = len(self.field_list)
            self.field_list.append(key)
        return found

    def field_set(self, fields):
        key = tuple(self.field(name, rep) for name, rep in fields)
        found = self.field_set_index.get(key)
        if found is None:
            found = self.field_set_index[key] = len(self.field_sets)
            self.field_sets.extend(key)
            self.field_sets.append(-1)
        return found

    def string(self, text):
        found = self.string_index.get(text)
        if found is None:
            found = self.string_index[text] = len(self.strings)
            self.strings.append(self.token(text))
        return found

    def offset(self):
        return 88 + len(self.blob)

    def put(self, data):
        at = self.offset()
        self.blob += data
        return at

    def inline_token(self, text):
        return KINDS["token"] << 48 | INLINED | self.token(text)

    def token_vector(self, items, kind="tokenVector"):
        at = self.put(struct.pack("<Q", len(items)) + struct.pack("<%dI" % len(items), *[self.token(i) for i in items]))
        return KINDS[kind] << 48 | at

    def path_vector(self, items, paths):
        at = self.put(struct.pack("<Q", len(items)) + struct.pack("<%dI" % len(items), *[paths[i] for i in items]))
        return at

    def array_header(self, count):
        return struct.pack("<I", 0) * (self.minor < 5) + (struct.pack("<I", count) if self.minor < 7 else struct.pack("<Q", count))

    def double_bytes(self, values):
        return struct.pack("<%dd" % len(values), *values)

    def value(self, kind, value):
        if kind == "token":
            return self.inline_token(value)
        if kind == "asset":
            return KINDS["asset"] << 48 | INLINED | self.token(value)
        if kind == "token[]":
            data = self.array_header(len(value)) + struct.pack("<%dI" % len(value), *[self.token(i) for i in value])
            return ARRAY | KINDS["token"] << 48 | self.put(data)
        if kind == "double":
            return KINDS["double"] << 48 | self.put(struct.pack("<d", value))
        if kind == "bool":
            return KINDS["bool"] << 48 | INLINED | int(bool(value))
        if kind == "double3":
            return KINDS["vec3d"] << 48 | self.put(self.double_bytes(value))
        if kind == "matrix4d":
            return KINDS["matrix4d"] << 48 | self.put(self.double_bytes(value))
        if kind == "quatf":
            w, x, y, z = value
            return KINDS["quatf"] << 48 | self.put(struct.pack("<4f", x, y, z, w))
        if kind == "float3":
            return KINDS["vec3f"] << 48 | self.put(struct.pack("<3f", *value))
        if kind == "int[]":
            if len(value) >= 16 and self.compression:
                data = self.array_header(len(value)) + block(encode_integers(value), self.compression)
                return ARRAY | COMPRESSED | KINDS["int"] << 48 | self.put(data)
            data = self.array_header(len(value)) + struct.pack("<%di" % len(value), *value)
            return ARRAY | KINDS["int"] << 48 | self.put(data)
        if kind == "float[]":
            if len(value) >= 16 and self.compression and all(v == int(v) and abs(v) < 1e6 for v in value):
                data = self.array_header(len(value)) + b"i" + block(encode_integers([int(v) for v in value]), self.compression)
                return ARRAY | COMPRESSED | KINDS["float"] << 48 | self.put(data)
            data = self.array_header(len(value)) + struct.pack("<%df" % len(value), *value)
            return ARRAY | KINDS["float"] << 48 | self.put(data)
        names = {"float3[]": "vec3f", "float2[]": "vec2f", "matrix4d[]": "matrix4d", "quatf[]": "quatf", "half3[]": "vec3h"}
        name = names[kind]
        if kind == "matrix4d[]":
            data = self.array_header(len(value) // 16) + self.double_bytes(value)
        elif kind == "quatf[]":
            swapped = []
            for start in range(0, len(value), 4):
                w, x, y, z = value[start:start + 4]
                swapped += [x, y, z, w]
            data = self.array_header(len(value) // 4) + struct.pack("<%df" % len(swapped), *swapped)
        elif kind == "half3[]":
            data = self.array_header(len(value) // 3) + struct.pack("<%de" % len(value), *value)
        else:
            width = COMPONENTS[kind]
            data = self.array_header(len(value) // width) + struct.pack("<%df" % len(value), *value)
        return ARRAY | KINDS[name] << 48 | self.put(data)

    def time_samples(self, attr):
        times = [t for t, _ in attr.samples]
        times_rep = ARRAY | KINDS["double"] << 48 | self.put(self.array_header(len(times)) + self.double_bytes(times))
        reps = [self.value(attr.kind, v) for _, v in attr.samples]
        at = self.offset()
        data = struct.pack("<q", 8) + struct.pack("<Q", times_rep) + struct.pack("<q", 8) + struct.pack("<Q", len(reps)) + struct.pack("<%dQ" % len(reps), *reps)
        self.put(data)
        return KINDS["timeSamples"] << 48 | at

    def build(self, root, default_prim=None, meta=None):
        order = []
        paths = {}

        def walk(node, path, parent_path):
            order.append((node, path))
            paths[path] = len(order) - 1
            kids = []
            for attr in node.attrs:
                kids.append(("a", attr, path + "." + attr.name))
            for name in node.rels:
                kids.append(("r", name, path + "." + name))
            for child in node.children:
                kids.append(("p", child, (path if path != "/" else "") + "/" + child.name))
            return kids

        records = []

        def visit(entry, parent_index):
            kind, thing, path = entry
            index = len(records)
            records.append([kind, thing, path, parent_index, 0])
            paths[path] = index
            if kind in ("p", "v"):
                for item in self_children(thing, path):
                    visit(item, index)
            elif kind == "vs":
                for item in variant_children(entry):
                    visit(item, index)

        def self_children(node, path):
            kids = []
            for attr in node.attrs:
                kids.append(("a", (node, attr), path + "." + attr.name))
            for name in node.rels:
                kids.append(("r", (node, name), path + "." + name))
            for child in node.children:
                kids.append(("p", child, path + "/" + child.name))
            for set_name in node.variant_sets:
                kids.append(("vs", (node, set_name), path + "{%s=}" % set_name))
            return kids

        def variant_children(entry):
            node, set_name = entry[1]
            kids = []
            for name, variant in node.variant_sets[set_name].items():
                kids.append(("v", variant, entry[2] + "{%s=%s}" % (set_name, name)))
            return kids

        records.append(["root", root, "/", -1, 0])
        paths["/"] = 0
        for item in [("p", root, "/" + root.name)]:
            visit(item, 0)
        count = len(records)
        children = [[] for _ in range(count)]
        for index, record in enumerate(records):
            if record[3] >= 0:
                children[record[3]].append(index)
        size = [1] * count
        for index in range(count - 1, -1, -1):
            for child in children[index]:
                size[index] += size[child]
        jumps = [0] * count
        for index in range(count):
            has_child = bool(children[index])
            parent = records[index][3]
            has_sibling = parent >= 0 and children[parent][-1] != index
            if has_child and has_sibling:
                jumps[index] = size[index]
            elif has_child:
                jumps[index] = -1
            elif has_sibling:
                jumps[index] = 0
            else:
                jumps[index] = -2
        elements = []
        for index, (kind, thing, path, parent, _) in enumerate(records):
            if kind == "root":
                elements.append(0)
            elif kind == "p":
                elements.append(self.token(thing.name))
            elif kind == "vs":
                elements.append(self.token("{%s=}" % thing[1]))
            elif kind == "v":
                elements.append(self.token(path[path.rindex("{"):]))
            elif kind == "a":
                elements.append(-self.token(thing[1].name))
            else:
                elements.append(-self.token(thing[1]))
        for index, (kind, thing, path, parent, _) in enumerate(records):
            if kind == "p" and thing.pathonly or kind == "a" and thing[1].pathonly:
                continue
            if kind == "root":
                fields = [("primChildren", self.token_vector([root.name]))]
                if default_prim:
                    fields.append(("defaultPrim", self.inline_token(default_prim)))
                for key, value in (meta or {}).items():
                    fields.append((key, self.value("double", value)))
                if getattr(self, "sublayers", None):
                    data = struct.pack("<Q", len(self.sublayers)) + struct.pack("<%dI" % len(self.sublayers), *[self.string(item) for item in self.sublayers])
                    fields.append(("subLayers", KINDS["stringVector"] << 48 | self.put(data)))
                self.specs.append((index, self.field_set(fields), 7))
            elif kind == "vs":
                continue
            elif kind in ("p", "v"):
                fields = [("specifier", KINDS["specifier"] << 48 | INLINED | 0)]
                fields += self.arc_fields(thing, paths)
                if thing.type_name:
                    fields.append(("typeName", self.inline_token(thing.type_name)))
                for key, flag in thing.meta.items():
                    fields.append((key, KINDS["bool"] << 48 | INLINED | int(bool(flag))))
                if [c for c in thing.children if not c.pathonly]:
                    fields.append(("primChildren", self.token_vector([c.name for c in thing.children if not c.pathonly])))
                self.specs.append((index, self.field_set(fields), 6 if kind == "p" else 10))
            elif kind == "a":
                attr = thing[1]
                fields = [("typeName", self.inline_token(USDA_TYPE.get(attr.kind, attr.kind) if not attr.usd else attr.usd))]
                if attr.samples is not None:
                    fields.append(("timeSamples", self.time_samples(attr)))
                elif attr.value is not None:
                    fields.append(("default", self.value(attr.kind, attr.value)))
                if attr.connect:
                    at = self.put(struct.pack("<B", 3) + struct.pack("<Q", len(attr.connect)) + struct.pack("<%dI" % len(attr.connect), *[paths[t] for t in attr.connect]))
                    fields.append(("connectionPaths", KINDS["pathListOp"] << 48 | at))
                if attr.interpolation:
                    fields.append(("interpolation", self.inline_token(attr.interpolation)))
                if attr.element_size:
                    fields.append(("elementSize", KINDS["int"] << 48 | INLINED | attr.element_size))
                self.specs.append((index, self.field_set(fields), 1))
            else:
                targets = thing[0].rels[thing[1]]
                at = self.put(struct.pack("<B", 3) + struct.pack("<Q", len(targets)) + struct.pack("<%dI" % len(targets), *[paths[t] for t in targets]))
                rel_fields = [("targetPaths", KINDS["pathListOp"] << 48 | at)]
                if thing[1] in thing[0].rel_meta:
                    rel_fields.append(("bindMaterialAs", self.inline_token(thing[0].rel_meta[thing[1]])))
                self.specs.append((index, self.field_set(rel_fields), 8))
        return count, elements, jumps

    def arc_fields(self, node, paths):
        fields = []

        def refs(items, payload):
            data = struct.pack("<B", 3) + struct.pack("<Q", len(items))
            for asset, target in items:
                data += struct.pack("<II", self.string(asset), paths.get(target, 0) if target else 0)
                if not payload or self.minor >= 8:
                    data += struct.pack("<dd", 0.0, 1.0)
                if not payload:
                    data += struct.pack("<Q", 0)
            return self.put(data)

        if node.refs:
            fields.append(("references", KINDS["referenceListOp"] << 48 | refs(node.refs, False)))
        if node.payloads:
            fields.append(("payload", KINDS["payloadListOp"] << 48 | refs(node.payloads, True)))
        for name, key in ((node.inherits, "inheritPaths"), (node.specializes, "specializes")):
            if name:
                at = self.put(struct.pack("<B", 3) + struct.pack("<Q", len(name)) + struct.pack("<%dI" % len(name), *[paths.get(t, 0) for t in name]))
                fields.append((key, KINDS["pathListOp"] << 48 | at))
        if node.selection:
            data = struct.pack("<Q", len(node.selection))
            for key, value in node.selection.items():
                data += struct.pack("<II", self.string(key), self.string(value))
            fields.append(("variantSelection", KINDS["variantSelectionMap"] << 48 | self.put(data)))
        return fields

    def ensure_paths(self, root):
        known = set()

        def walk(node, path):
            known.add(path)
            for attr in node.attrs:
                known.add(path + "." + attr.name)
            for name in node.rels:
                known.add(path + "." + name)
            for child in node.children:
                walk(child, path + "/" + child.name)

        top = Node("", "")
        top.children = [root]
        walk(root, "/" + root.name)
        wanted = []

        def collect(node, path):
            for name, targets in node.rels.items():
                wanted.extend(targets)
            for attr in node.attrs:
                wanted.extend(attr.connect or [])
            for child in node.children:
                collect(child, path + "/" + child.name)

        collect(root, "/" + root.name)
        for target in wanted:
            if target in known:
                continue
            prim_path, _, prop = target.partition(".")
            parts = [part for part in prim_path.split("/") if part]
            node, current = None, ""
            for part in parts:
                current += "/" + part
                if current == "/" + root.name:
                    node = root
                    continue
                if node is None:
                    break
                child = next((c for c in node.children if c.name == part), None)
                if child is None:
                    child = Node(part, "")
                    child.pathonly = True
                    node.children.append(child)
                    known.add(current)
                node = child
            if prop and node is not None and (prim_path + "." + prop) not in known:
                attr = Attr(prop, "token", None)
                attr.pathonly = True
                node.attrs.append(attr)
                known.add(prim_path + "." + prop)

    def write(self, path, root, default_prim=None, meta=None, sublayers=None):
        root = copy.deepcopy(root)
        self.sublayers = sublayers
        self.ensure_paths(root)
        count, elements, jumps = self.build(root, default_prim, meta)
        level = self.compression

        def ints(values):
            return block(encode_integers(values), level)

        sections = []
        tokens = b"".join(t.encode() + b"\0" for t in self.token_list)
        sections.append((b"TOKENS", struct.pack("<QQ", len(self.token_list), len(tokens)) + block(tokens, level)))
        sections.append((b"STRINGS", struct.pack("<Q", len(self.strings)) + struct.pack("<%dI" % len(self.strings), *self.strings)))
        reps = b"".join(struct.pack("<Q", rep) for _, rep in self.field_list)
        sections.append((b"FIELDS", struct.pack("<Q", len(self.field_list)) + ints([self.token(n) for n, _ in self.field_list]) + block(reps, level)))
        sections.append((b"FIELDSETS", struct.pack("<Q", len(self.field_sets)) + ints(self.field_sets)))
        sections.append((b"PATHS", struct.pack("<QQ", count, count) + ints(list(range(count))) + ints(elements) + ints(jumps)))
        sections.append((b"SPECS", struct.pack("<Q", len(self.specs)) + ints([s[0] for s in self.specs]) + ints([s[1] for s in self.specs]) + ints([s[2] for s in self.specs])))
        data = bytearray(88) + self.blob
        table = []
        for name, body in sections:
            table.append((name, len(data), len(body)))
            data += body
        toc = len(data)
        data += struct.pack("<Q", len(table))
        for name, offset, size in table:
            data += name.ljust(16, b"\0") + struct.pack("<QQ", offset, size)
        data[0:8] = b"PXR-USDC"
        data[8] = 0
        data[9] = self.minor
        data[16:24] = struct.pack("<Q", toc)
        Path(path).write_bytes(bytes(data))


def grid_mesh(side, name="Mesh", seed=1, normals=True, texcoords=True):
    width = side + 1
    points = []
    nrm = []
    st = []
    for j in range(width):
        for i in range(width):
            x, y = i / side, j / side
            z = 0.1 * math.sin(x * 37.0) * math.cos(y * 29.0)
            dx = 0.1 * 37.0 * math.cos(x * 37.0) * math.cos(y * 29.0)
            dy = -0.1 * 29.0 * math.sin(x * 37.0) * math.sin(y * 29.0)
            length = math.sqrt(dx * dx + dy * dy + 1.0)
            points += [f32(x), f32(y), f32(z)]
            nrm += [f32(-dx / length), f32(-dy / length), f32(1.0 / length)]
            st += [f32(x), f32(y)]
    indices = []
    for j in range(side):
        for i in range(side):
            a, b, c, d = j * width + i, j * width + i + 1, (j + 1) * width + i + 1, (j + 1) * width + i
            indices += [a, b, c, a, c, d]
    attrs = [Attr("faceVertexCounts", "int[]", [3] * (len(indices) // 3), usd="int[]"),
             Attr("faceVertexIndices", "int[]", indices), Attr("points", "float3[]", points)]
    if normals:
        attrs.append(Attr("normals", "float3[]", nrm, interpolation="vertex", usd="normal3f[]"))
    if texcoords:
        attrs.append(Attr("primvars:st", "float2[]", st, interpolation="vertex"))
    return Node(name, "Mesh", attrs)


def cube_mesh(name, rng, size=0.05):
    signs = [(1, 1, 1), (-1, 1, 1), (-1, -1, 1), (1, -1, 1), (-1, -1, -1), (-1, 1, -1), (1, 1, -1), (1, -1, -1)]
    points = []
    for s in signs:
        points += [f32(s[0] * size), f32(s[1] * size), f32(s[2] * size)]
    indices = []
    for face in ([0, 1, 2, 3], [4, 5, 6, 7], [0, 6, 5, 1], [4, 7, 3, 2], [0, 3, 7, 6], [4, 2, 1, 5]):
        indices += face
    return Node(name, "Mesh", [Attr("faceVertexCounts", "int[]", [4] * 6), Attr("faceVertexIndices", "int[]", indices),
                               Attr("points", "float3[]", points)])


def deep_tree(parts, rng, bind=True):
    root = Node("Root", "Xform")
    materials = Node("Looks", "Scope")
    for index in range(8):
        shader = Node("Surface", "Shader", [Attr("info:id", "token", "UsdPreviewSurface", usd="uniform token"),
                                              Attr("inputs:diffuseColor", "float3", (f32(rng.random()), f32(rng.random()), f32(rng.random())), usd="color3f"),
                                              Attr("inputs:roughness", "double", 0.25 + index / 16, usd="float")])
        materials.add(Node("M%d" % index, "Material", children=[shader]))
    root.add(materials)
    queue = [root]
    made = 0
    while made < parts:
        parent = queue.pop(0)
        for slot in range(4):
            if made >= parts:
                break
            group = Node("g%d" % made, "Xform", [Attr("xformOp:translate", "double3", (rng.random(), rng.random(), rng.random()), usd="double3"),
                                                  Attr("xformOpOrder", "token[]", ["xformOp:translate"], usd="uniform token[]")])
            mesh = cube_mesh("part", rng)
            if bind:
                mesh.rels["material:binding"] = ["/World/Root/Looks/M%d" % (made % 8)]
            group.add(mesh)
            parent.add(group)
            queue.append(group)
            made += 1
    return root


def skinned(joints, frames, side, rng):
    root = Node("Model", "SkelRoot")
    names = ["j0"]
    parents = [-1]
    for index in range(1, joints):
        parent = (index - 1) // 2
        names.append(names[parent] + "/j%d" % index)
        parents.append(parent)
    binds = []
    rests = []
    for index in range(joints):
        m = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0.01 * index, 0.0, 0.01 * (index % 7), 1]
        binds += m
        r = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0.0, 0.1, 0.0, 1]
        rests += r
    skeleton = Node("Skel", "Skeleton", [Attr("joints", "token[]", names, usd="uniform token[]"), Attr("bindTransforms", "matrix4d[]", binds, usd="uniform matrix4d[]"),
                                         Attr("restTransforms", "matrix4d[]", rests, usd="uniform matrix4d[]")])
    translations, rotations, scales = [], [], []
    for frame in range(frames):
        t, r, s = [], [], []
        for index in range(joints):
            t += [f32(0.01 * math.sin(frame * 0.3 + index)), f32(0.1), f32(0.01 * math.cos(frame * 0.2 + index))]
            angle = 0.2 * math.sin(frame * 0.1 + index)
            r += [f32(math.cos(angle / 2)), f32(math.sin(angle / 2)), 0.0, 0.0]
            s += [1.0, 1.0, 1.0]
        translations.append((float(frame), t))
        rotations.append((float(frame), r))
        scales.append((float(frame), s))
    anim = Node("Anim", "SkelAnimation", [Attr("joints", "token[]", names, usd="uniform token[]"),
                                          Attr("translations", "float3[]", None, samples=translations, usd="float3[]"),
                                          Attr("rotations", "quatf[]", None, samples=rotations, usd="quatf[]"),
                                          Attr("scales", "half3[]", None, samples=[(t, [1.0] * len(v)) for t, v in scales], usd="half3[]")])
    mesh = grid_mesh(side, "Skin", texcoords=False)
    vertices = (side + 1) ** 2
    indices, weights = [], []
    for v in range(vertices):
        base = rng.randrange(joints)
        indices += [base, (base + 1) % joints, (base + 2) % joints, (base + 3) % joints]
        weights += [0.5, 0.25, 0.125, 0.125]
    mesh.attrs.append(Attr("primvars:skel:jointIndices", "int[]", indices, interpolation="vertex", element_size=4, usd="int[]"))
    mesh.attrs.append(Attr("primvars:skel:jointWeights", "float[]", weights, interpolation="vertex", element_size=4, usd="float[]"))
    mesh.rels["skel:skeleton"] = ["/World/Model/Skel"]
    skeleton.rels["skel:animationSource"] = ["/World/Model/Skel/Anim"]
    skeleton.add(anim)
    root.add(skeleton)
    root.add(mesh)
    return root


def random_materials(rng, top, files):
    looks = Node("Looks", "Scope")
    count = rng.randrange(1, 5)
    for index in range(count):
        base = "/World/Looks/M%d" % index
        material = Node("M%d" % index, rng.choice(["Material", "Material", "Material", "Scope"]))
        surface = Node("S", "Shader", [Attr("info:id", "token", rng.choice(["UsdPreviewSurface", "UsdPreviewSurface", "Other"]), usd="uniform token")])
        if rng.random() < 0.8:
            surface.attrs.append(Attr("outputs:surface", "token", None, usd="token"))
        textured = rng.random() < 0.5
        for name, kind in (("diffuseColor", "float3"), ("metallic", "double"), ("roughness", "double")):
            if textured and rng.random() < 0.6:
                surface.attrs.append(Attr("inputs:" + name, kind, None, connect=[base + "/T.outputs:rgb"], usd="color3f" if kind == "float3" else "float"))
            elif textured and rng.random() < 0.2:
                surface.attrs.append(Attr("inputs:" + name, kind, None, connect=[base + "/S.inputs:roughness"], usd="color3f" if kind == "float3" else "float"))
            elif rng.random() < 0.8:
                value = (f32(rng.uniform(-0.5, 1.5)), f32(rng.random()), f32(rng.random())) if kind == "float3" else rng.choice([0.0, 0.3, 1.0, 2.0, -1.0, rng.random()])
                surface.attrs.append(Attr("inputs:" + name, kind, value, usd="color3f" if kind == "float3" else "float"))
        material.add(surface)
        if textured:
            file = rng.choice(["tex/a.png", "a.png", "../b.png", "/abs.png", "x://y.png", "tex/./c.png", "missing.png"])
            for name in ("tex/a.png", "a.png", "b.png", "tex/c.png"):
                files.setdefault(name, bytes(rng.randrange(256) for _ in range(rng.randrange(1, 40))))
            material.add(Node("T", "Shader", [Attr("info:id", "token", rng.choice(["UsdUVTexture", "UsdUVTexture", "UsdPrimvarReader"]), usd="uniform token"), Attr("inputs:file", "asset", file, usd="asset")]))
        if rng.random() < 0.9:
            material.attrs.append(Attr("outputs:surface", "token", None, connect=[base + "/S.outputs:surface"], usd="token"))
        looks.add(material)
    top.add(looks)
    return count


def bind(rng, node, count):
    if rng.random() < 0.5:
        target = rng.choice(["/World/Looks/M%d" % rng.randrange(count), "/World/Looks/M%d" % rng.randrange(count), "/World/Missing", "/World/Looks/M0/S"])
        node.rels["material:binding"] = [target] if rng.random() < 0.95 else []
        if rng.random() < 0.25:
            node.rel_meta["material:binding"] = rng.choice(["strongerThanDescendants", "weakerThanDescendants"])


def random_scene(rng, files=None):
    top = Node("World", "Xform")
    count = random_materials(rng, top, files) if files is not None and rng.random() < 0.8 else 0
    for index in range(rng.randrange(1, 6)):
        child = random_prim(rng, "p%d" % index)
        top.add(child)
        if count:
            bind(rng, child, count)
        if rng.random() < 0.3:
            inner = random_prim(rng, "inner")
            child.add(inner)
            if count:
                bind(rng, inner, count)
                for subset in inner.children:
                    bind(rng, subset, count)
        if count:
            for subset in child.children:
                if subset.type_name == "GeomSubset":
                    bind(rng, subset, count)
    return top


def random_ops(rng, node):
    names = []
    for slot in range(rng.randrange(0, 5)):
        kind = rng.choice(["translate", "scale", "rotateX", "rotateY", "rotateZ", "rotateXYZ", "rotateZYX", "orient", "transform", "translate"])
        suffix = rng.choice(["", "", ":extra", ":a"])
        name = "xformOp:%s%s%s" % (kind, suffix, "" if slot == 0 else str(slot))
        value_kind, value = {
            "translate": ("double3", [rng.uniform(-3, 3) for _ in range(3)]),
            "scale": ("double3", [rng.choice([1.0, 2.0, 0.5, -1.0, 0.0, rng.uniform(-2, 2)]) for _ in range(3)]),
            "rotateX": ("double", rng.uniform(-180, 180)),
            "rotateY": ("double", rng.uniform(-180, 180)),
            "rotateZ": ("double", rng.uniform(-180, 180)),
            "rotateXYZ": ("double3", [rng.uniform(-180, 180) for _ in range(3)]),
            "rotateZYX": ("double3", [rng.uniform(-180, 180) for _ in range(3)]),
            "orient": ("quatf", [f32(rng.uniform(-1, 1)) for _ in range(4)]),
            "transform": ("matrix4d", [rng.uniform(-2, 2) if rng.random() < 0.5 else (1.0 if i % 5 == 0 else 0.0) for i in range(16)]),
        }[kind]
        node.attrs.append(Attr(name, value_kind, value, usd=None if value_kind != "double" else "double"))
        names.append(("!invert!" if rng.random() < 0.15 else "") + name)
    if rng.random() < 0.1:
        names.insert(rng.randrange(len(names) + 1), "!resetXformStack!")
    if rng.random() < 0.05:
        names.append("xformOp:missing")
    if names or rng.random() < 0.1:
        node.attrs.append(Attr("xformOpOrder", "token[]", names, usd="uniform token[]"))


def random_prim(rng, name):
    roll = rng.random()
    meta = {"active": False} if rng.random() < 0.05 else {}
    if roll < 0.25:
        kind = rng.choice(["Cube", "Sphere", "Cylinder", "Cone", "Capsule"])
        node = Node(name, kind, meta=meta)
        for key in rng.sample(["size", "radius", "height"], rng.randrange(0, 3)):
            node.attrs.append(Attr(key, "double", rng.choice([0.0, 0.5, 1.0, 2.5, -1.0, 100.0, rng.uniform(0, 4)]), usd="double"))
        if rng.random() < 0.5:
            node.attrs.append(Attr("axis", "token", rng.choice(["X", "Y", "Z", "W"]), usd="uniform token"))
    elif roll < 0.3:
        node = Node(name, rng.choice(["Xform", "Scope", ""]), meta=meta)
    else:
        node = Node(name, "Mesh", meta=meta)
        vertices = rng.randrange(0, 30)
        points = []
        for _ in range(vertices * 3):
            points.append(f32(rng.choice([rng.uniform(-2, 2), rng.uniform(-2, 2), rng.uniform(-2, 2), 0.0, 1.0, 1e30]) if rng.random() < 0.98 else rng.choice([float("inf"), float("nan"), -0.0])))
        faces = []
        counts = []
        for _ in range(rng.randrange(0, 12)):
            count = rng.choice([3, 3, 3, 4, 4, 5, 6, 2, 1, 0, 7])
            counts.append(count)
            faces += [rng.randrange(0, max(1, vertices) + (2 if rng.random() < 0.02 else 0)) for _ in range(count)]
        if rng.random() < 0.03 and counts:
            counts[0] += rng.choice([-1, 5, 100])
        node.attrs += [Attr("points", "float3[]", points), Attr("faceVertexCounts", "int[]", counts), Attr("faceVertexIndices", "int[]", faces)]
        interpolations = ["constant", "uniform", "vertex", "faceVarying", "varying", None, "bogus"]

        def primvar(name, kind, width, usd):
            interpolation = rng.choice(interpolations)
            amount = rng.choice([1, len(counts), vertices, len(faces), rng.randrange(0, 20)])
            values = [f32(rng.uniform(-1, 1)) for _ in range(amount * width)]
            node.attrs.append(Attr(name, kind, values, interpolation=interpolation, usd=usd))
            if rng.random() < 0.4:
                node.attrs.append(Attr(name + ":indices", "int[]", [rng.randrange(-1, amount + 2) for _ in range(rng.randrange(0, len(faces) + 5))]))
        if rng.random() < 0.6:
            primvar(rng.choice(["normals", "primvars:normals"]), "float3[]", 3, "normal3f[]")
        if rng.random() < 0.6:
            primvar(rng.choice(["primvars:st", "primvars:st0", "primvars:UVMap", "primvars:other"]), "float2[]", 2, rng.choice(["texCoord2f[]", "float2[]"]))
        if rng.random() < 0.3:
            node.attrs.append(Attr("orientation", "token", rng.choice(["leftHanded", "rightHanded", "x"]), usd="uniform token"))
        if rng.random() < 0.3:
            node.attrs.append(Attr("doubleSided", "bool", rng.random() < 0.5, usd="uniform bool"))
        for index in range(rng.randrange(0, 3) if rng.random() < 0.3 else 0):
            node.add(Node("subset%d" % index, "GeomSubset", [Attr("indices", "int[]", [rng.randrange(-1, len(counts) + 2) for _ in range(rng.randrange(0, 8))])]))
    if rng.random() < 0.1:
        node.attrs.append(Attr("visibility", "token", rng.choice(["invisible", "inherited"]), usd="uniform token"))
    if rng.random() < 0.1:
        node.attrs.append(Attr("purpose", "token", rng.choice(["guide", "render", "proxy"]), usd="uniform token"))
    random_ops(rng, node)
    return node


def random_skeleton_scene(rng):
    top = Node("World", "Xform")
    root = Node("Rig", rng.choice(["SkelRoot", "Xform"]))
    top.add(root)
    count = rng.randrange(1, 9)
    names = ["j0"]
    for index in range(1, count):
        names.append(rng.choice(names) + "/j%d" % index if rng.random() < 0.9 else "k%d/j%d" % (index, index))
    if rng.random() < 0.1:
        names.append(rng.choice(names))
    joints = len(names)

    def matrices(bad=False):
        values = []
        for _ in range(joints if not bad else joints + 1):
            values += [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, rng.uniform(-2, 2), rng.uniform(-2, 2), rng.uniform(-2, 2), 1] if rng.random() < 0.9 else [rng.choice([0.0, 1.0, 2.0]) for _ in range(16)]
        return values

    skeleton = Node("Skel", "Skeleton", [Attr("joints", "token[]", names, usd="uniform token[]")])
    if rng.random() < 0.85:
        skeleton.attrs.append(Attr("bindTransforms", "matrix4d[]", matrices(rng.random() < 0.05), usd="uniform matrix4d[]"))
    if rng.random() < 0.5:
        skeleton.attrs.append(Attr("restTransforms", "matrix4d[]", matrices(rng.random() < 0.05), usd="uniform matrix4d[]"))
    root.add(skeleton)
    for index in range(rng.randrange(0, 4)):
        used = rng.sample(names, rng.randrange(1, len(names) + 1)) if rng.random() < 0.5 else list(names)
        clip = Node("clip%d" % index if rng.random() < 0.8 else "clip", "SkelAnimation", [Attr("joints", "token[]", used, usd="uniform token[]")])
        times = sorted({float(rng.randrange(0, 40)) / rng.choice([1, 2, 4]) for _ in range(rng.randrange(0, 6))})
        for name, kind, width in (("translations", "float3[]", 3), ("rotations", "quatf[]", 4), ("scales", "half3[]", 3)):
            if rng.random() < 0.3:
                continue
            if rng.random() < 0.5:
                times = sorted({float(rng.randrange(0, 40)) / rng.choice([1, 2, 4]) for _ in range(rng.randrange(0, 6))})
            amount = len(used) if rng.random() < 0.95 else len(used) + 1

            def values():
                if kind == "quatf[]":
                    return [f32(rng.uniform(-1, 1)) for _ in range(amount * 4)]
                if kind == "half3[]":
                    return [rng.choice([0.5, 1.0, 2.0, 0.25]) for _ in range(amount * 3)]
                return [f32(rng.uniform(-2, 2)) for _ in range(amount * 3)]
            if times and rng.random() < 0.8:
                clip.attrs.append(Attr(name, kind, None, samples=[(time, values()) for time in times], usd=kind))
            else:
                clip.attrs.append(Attr(name, kind, values(), usd=kind))
        root.add(clip)
    for index in range(rng.randrange(1, 3)):
        mesh = random_prim(rng, "skin%d" % index)
        if mesh.type_name != "Mesh":
            continue
        vertices = len(next(a for a in mesh.attrs if a.name == "points").value) // 3
        width = rng.choice([1, 2, 4, 4, 6])
        constant = rng.random() < 0.15
        rows = 1 if constant else vertices
        mesh.attrs.append(Attr("primvars:skel:jointIndices", "int[]", [rng.randrange(-1, joints + 1) for _ in range(rows * width + (1 if rng.random() < 0.03 else 0))], interpolation="constant" if constant else "vertex", element_size=width, usd="int[]"))
        mesh.attrs.append(Attr("primvars:skel:jointWeights", "float[]", [rng.choice([0.0, 0.25, 0.5, 1.0, -1.0, f32(rng.random())]) for _ in range(rows * width)], interpolation="constant" if constant else "vertex", element_size=width, usd="float[]"))
        if rng.random() < 0.7:
            mesh.rels["skel:skeleton"] = ["/World/Rig/Skel"]
        if rng.random() < 0.2:
            mesh.attrs.append(Attr("skel:joints", "token[]", rng.sample(names, len(names)), usd="uniform token[]"))
        if rng.random() < 0.3:
            mesh.attrs.append(Attr("primvars:skel:geomBindTransform", "matrix4d", [rng.uniform(-1, 1) if i % 5 else 1.0 for i in range(16)], usd="matrix4d"))
        root.add(mesh)
    if rng.random() < 0.3:
        top.meta = {}
    return top


def chain_scene(length, usd_text=False):
    top = Node("World", "Xform")
    for index in range(length + 1):
        node = Node("c%d" % index, "Xform")
        if index < length:
            node.refs = [("", "/World/c%d" % (index + 1))]
        else:
            node.add(cube_mesh("m", random.Random(index)))
        top.add(node)
    return top


def cycle_scene(length):
    top = Node("World", "Xform")
    for index in range(length):
        node = Node("c%d" % index, "Xform")
        node.refs = [("", "/World/c%d" % ((index + 1) % length))]
        if index == 0:
            node.add(cube_mesh("m", random.Random(index)))
        top.add(node)
    return top


def order_scene():
    top = Node("World", "Xform")
    for index, name in enumerate(("A", "B", "C", "D")):
        top.add(Node(name, "Cube", [Attr("size", "double", float(index * 2 + 1), usd="double")]))
    holder = Node("R", "")
    holder.refs = [("", "/World/A")]
    holder.payloads = [("", "/World/B")]
    holder.inherits = ["/World/C"]
    holder.specializes = ["/World/D"]
    top.add(holder)
    for name, refs, payloads, inherits, specializes in (
        ("R2", ["/World/A"], ["/World/B"], [], []),
        ("R3", [], ["/World/B"], [], ["/World/D"]),
        ("R4", ["/World/A"], [], [], ["/World/D"]),
        ("R5", ["/World/A"], [], ["/World/C"], []),
        ("R6", ["/World/D", "/World/A"], ["/World/C", "/World/B"], [], []),
    ):
        node = Node(name, "")
        node.refs = [("", path) for path in refs]
        node.payloads = [("", path) for path in payloads]
        node.inherits, node.specializes = inherits, specializes
        top.add(node)
    return top


def walk_nodes(node, path, found):
    found.append((node, path))
    for child in node.children:
        walk_nodes(child, path + "/" + child.name, found)
    return found


def random_composition(rng):
    pool = ["a.usdc", "sub/b.usdc", "c.usdc", "../up.usdc", "sub/../d.usdc"]
    layers = {}
    for name in [None] + pool[:rng.randrange(1, 5)]:
        files = {}
        top = random_scene(rng, files)
        layers[name] = [top, files]
    contents = {}
    for name, (top, files) in layers.items():
        nodes = walk_nodes(top, "/World", [])
        paths = [path for _, path in nodes]
        for node, path in nodes:
            if rng.random() < 0.25:
                node.refs = [(rng.choice(pool + [""]), rng.choice(paths + [""])) for _ in range(rng.randrange(1, 3))]
            if rng.random() < 0.1:
                node.payloads = [(rng.choice(pool + [""]), rng.choice(paths + [""]))]
            if rng.random() < 0.1:
                node.inherits = [rng.choice(paths)]
            if rng.random() < 0.08:
                node.specializes = [rng.choice(paths)]
            if rng.random() < 0.2:
                node.variant_sets = {"v%d" % index: {name: random_prim(rng, node.name) for name in rng.sample(["a", "b", "c"], rng.randrange(1, 3))} for index in range(rng.randrange(1, 3))}
                node.selection = {key: rng.choice(["a", "b", "c", ""]) for key in node.variant_sets if rng.random() < 0.8}
        sublayers = rng.sample(pool, rng.randrange(0, 3)) if rng.random() < 0.4 else None
        minor = rng.choice((4, 7, 8))
        data_path = Path(tempfile.gettempdir()) / "usd-composition.usdc"
        usd_crate = Crate(minor=minor, compression=rng.choice((0, 1)))
        default = "World" if rng.random() < 0.7 else None
        usd_crate.write(data_path, top, default_prim=default, meta={"timeCodesPerSecond": 24.0}, sublayers=sublayers)
        contents[name] = (Path(data_path).read_bytes(), files)
        if name is None:
            text_path = Path(tempfile.gettempdir()) / "usd-composition.usda"
            write_usda(top, text_path, default_prim=default, meta={"timeCodesPerSecond": 24.0}, sublayers=sublayers)
            text = text_path.read_bytes()
    root, root_files = contents.pop(None)
    resources = dict(root_files)

    def normalized(name):
        parts = []
        for part in name.split("/"):
            if part in ("", "."):
                continue
            if part == "..":
                if not parts:
                    return None
                parts.pop()
            else:
                parts.append(part)
        return "/".join(parts) or None

    for name, (data, files) in contents.items():
        key = normalized(name)
        if key:
            resources[key] = data
        resources.update(files)
    return root, resources, text


def make_usdz(root, resources, rng, name="scene.usdc"):
    import io
    import zipfile

    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w", zipfile.ZIP_STORED) as archive:
        if rng.random() < 0.2:
            archive.writestr("folder/", b"")
        archive.writestr(name, root)
        for key, data in resources.items():
            if rng.random() < 0.9:
                archive.writestr(key, data)
    return buffer.getvalue()


def make(out, which):
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    rng = random.Random(7)
    scenes = {}
    if which in ("all", "grid"):
        scenes["grid1m"] = grid_mesh(708, "Mesh")
    if which in ("all", "tree"):
        scenes["tree10k"] = deep_tree(10000, rng)
    if which in ("all", "parts"):
        scenes["parts10k"] = deep_tree(10000, rng, bind=False)
    if which in ("all", "skin"):
        scenes["skin1000"] = skinned(1000, 100, 150, rng)
    for name, root in scenes.items():
        top = Node("World", "Xform", children=[root])
        meta = {"timeCodesPerSecond": 24.0}
        write_usda(top, out / (name + ".usda"), default_prim="World", meta=meta)
        Crate().write(out / (name + ".usdc"), top, default_prim="World", meta=meta)
        print(name, flush=True)


if __name__ == "__main__":
    make(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else "all")
