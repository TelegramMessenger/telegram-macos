import math
import struct
import sys
from array import array
from pathlib import Path

out = Path(sys.argv[1])
out.mkdir(parents=True, exist_ok=True)
side = int(sys.argv[2]) if len(sys.argv) > 2 else 708
step = 1.0 / side

def height(x, y):
    return 0.1 * math.sin(x * 37.0) * math.cos(y * 29.0)

def f32(value):
    return struct.unpack("<f", struct.pack("<f", value))[0]

width = side + 1
points = []
normals = []
for j in range(width):
    for i in range(width):
        x, y = i * step, j * step
        z = height(x, y)
        dx = 0.1 * 37.0 * math.cos(x * 37.0) * math.cos(y * 29.0)
        dy = -0.1 * 29.0 * math.sin(x * 37.0) * math.sin(y * 29.0)
        length = math.sqrt(dx * dx + dy * dy + 1.0)
        points.append((f32(x), f32(y), f32(z)))
        normals.append((f32(-dx / length), f32(-dy / length), f32(1.0 / length)))

quads = [(j * width + i, j * width + i + 1, (j + 1) * width + i + 1, (j + 1) * width + i) for j in range(side) for i in range(side)]
triangles = []
for a, b, c, d in quads:
    triangles.append((a, b, c))
    triangles.append((a, c, d))
print("triangles", len(triangles), "vertices", len(points), flush=True)

def facet(a, b, c):
    ux, uy, uz = (points[b][k] - points[a][k] for k in range(3))
    vx, vy, vz = (points[c][k] - points[a][k] for k in range(3))
    nx, ny, nz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
    length = math.sqrt(nx * nx + ny * ny + nz * nz) or 1.0
    return nx / length, ny / length, nz / length

with open(out / "stl-binary.stl", "wb") as file:
    file.write(bytes(80) + struct.pack("<I", len(triangles)))
    for a, b, c in triangles:
        file.write(struct.pack("<12fH", *facet(a, b, c), *points[a], *points[b], *points[c], 0))

with open(out / "stl-text.stl", "w") as file:
    file.write("solid bench\n")
    for a, b, c in triangles:
        n = facet(a, b, c)
        file.write("  facet normal %.6e %.6e %.6e\n    outer loop\n" % n)
        for index in (a, b, c):
            file.write("      vertex %.6e %.6e %.6e\n" % points[index])
        file.write("    endloop\n  endfacet\n")
    file.write("endsolid bench\n")

def ply_header(kind, vertices, faces, with_normals):
    lines = ["ply", "format " + kind + " 1.0", "element vertex %d" % vertices, "property float x", "property float y", "property float z"]
    if with_normals:
        lines += ["property float nx", "property float ny", "property float nz"]
    lines += ["element face %d" % faces, "property list uchar int vertex_indices", "end_header"]
    return ("\n".join(lines) + "\n").encode()

def ply_binary(name, endian, with_normals, separate):
    code = "<" if endian == "le" else ">"
    kind = "binary_little_endian" if endian == "le" else "binary_big_endian"
    with open(out / name, "wb") as file:
        if separate:
            file.write(ply_header(kind, len(triangles) * 3, len(triangles), with_normals))
            vertex = struct.Struct(code + ("6f" if with_normals else "3f"))
            for a, b, c in triangles:
                n = facet(a, b, c)
                for index in (a, b, c):
                    file.write(vertex.pack(*points[index], *n) if with_normals else vertex.pack(*points[index]))
            face = struct.Struct(code + "Bi" + "ii")
            file.write(b"".join(face.pack(3, 3 * i, 3 * i + 1, 3 * i + 2) for i in range(len(triangles))))
        else:
            file.write(ply_header(kind, len(points), len(triangles), with_normals))
            vertex = struct.Struct(code + ("6f" if with_normals else "3f"))
            file.write(b"".join(vertex.pack(*points[i], *normals[i]) if with_normals else vertex.pack(*points[i]) for i in range(len(points))))
            face = struct.Struct(code + "B3i")
            file.write(b"".join(face.pack(3, *t) for t in triangles))

ply_binary("ply-le-normals.ply", "le", True, False)
ply_binary("ply-le-plain.ply", "le", False, False)
ply_binary("ply-be-normals.ply", "be", True, False)
ply_binary("ply-le-separate.ply", "le", True, True)
with open(out / "ply-text-normals.ply", "wb") as file:
    file.write(ply_header("ascii", len(points), len(triangles), True))
    file.write("".join("%.6f %.6f %.6f %.6f %.6f %.6f\n" % (*points[i], *normals[i]) for i in range(len(points))).encode())
    file.write("".join("3 %d %d %d\n" % t for t in triangles).encode())

def obj(name, with_normals, polygons, separate):
    with open(out / name, "w") as file:
        if separate:
            for a, b, c in triangles:
                for index in (a, b, c):
                    file.write("v %.6f %.6f %.6f\n" % points[index])
            if with_normals:
                for a, b, c in triangles:
                    n = facet(a, b, c)
                    file.write("vn %.6f %.6f %.6f\n" % n)
                for i in range(len(triangles)):
                    file.write("f %d//%d %d//%d %d//%d\n" % (3 * i + 1, i + 1, 3 * i + 2, i + 1, 3 * i + 3, i + 1))
            else:
                for i in range(len(triangles)):
                    file.write("f %d %d %d\n" % (3 * i + 1, 3 * i + 2, 3 * i + 3))
            return
        file.write("".join("v %.6f %.6f %.6f\n" % p for p in points))
        if with_normals:
            file.write("".join("vn %.6f %.6f %.6f\n" % n for n in normals))
        faces = quads if polygons else triangles
        if with_normals:
            file.write("".join("f " + " ".join("%d//%d" % (i + 1, i + 1) for i in face) + "\n" for face in faces))
        else:
            file.write("".join("f " + " ".join("%d" % (i + 1) for i in face) + "\n" for face in faces))

obj("obj-normals.obj", True, False, False)
obj("obj-plain.obj", False, False, False)
obj("obj-quads-normals.obj", True, True, False)
obj("obj-separate.obj", True, False, True)
print("done")
