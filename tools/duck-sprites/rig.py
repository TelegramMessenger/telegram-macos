import bpy, sys, json, struct, math, hashlib
import numpy as np
import mathutils

args = sys.argv[sys.argv.index("--") + 1:]
out = args[0]
FIRST, LAST, STEP = 10, 190, 0.5
HALF = 0.18
YAW = -30.0
TOLERANCE = 1e-3
POSES = [
    ("chat", "duck.001"),
    ("laptop", "duck.002"),
    ("detective", "duck.003"),
    ("yellow-chat", "duck.007"),
    ("yellow-laptop", "duck.008"),
    ("yellow-detective", "duck.009"),
]
CENTRES = {"duck.001": (0.166, 0.7763), "duck.002": (0.4744, 0.7775), "duck.003": (0.783, 0.7775), "duck.004": (0.166, 0.4678), "duck.005": (0.4744, 0.469), "duck.006": (0.783, 0.469), "duck.007": (0.1659, 0.1593), "duck.008": (0.4744, 0.1605), "duck.009": (0.783, 0.1605)}
COUNT = int(round((LAST - FIRST) / STEP)) + 1
scene = bpy.context.scene
camera = scene.camera
ortho = camera.data.ortho_scale
blob = bytearray()


def put(array):
    while len(blob) % 16:
        blob.append(0)
    offset = len(blob)
    blob.extend(np.ascontiguousarray(array).tobytes())
    return offset


def ducks(name):
    return bpy.data.collections["ducks"].children[name]


def roots_of(collection):
    members = list(collection.all_objects)
    return [o for o in members if o.parent is None or o.parent not in members]


def pivot_matrix(collection):
    root = roots_of(collection)[0]
    bpy.context.view_layer.update()
    p = root.matrix_world.translation.copy()
    return mathutils.Matrix.Translation(p) @ mathutils.Matrix.Rotation(math.radians(YAW), 4, 'Z') @ mathutils.Matrix.Translation(-p)


def local_matrix(cx, cy, depth):
    return mathutils.Matrix.Translation(((0.5 - cx) * ortho, (0.5 - cy) * ortho, depth)) @ camera.matrix_world.inverted()


def projection(depth_range):
    return [[1 / (ortho * HALF), 0, 0, 0], [0, 1 / (ortho * HALF), 0, 0], [0, 0, -1 / depth_range, 0.5], [0, 0, 0, 1]]


def mesh_objects(collection):
    return sorted([o for o in collection.all_objects if o.type in ('MESH', 'CURVE')], key=lambda o: o.name)


def short_name(o):
    parts = o.name.rsplit(".", 1)
    return parts[0] if len(parts) == 2 and parts[1].isdigit() else o.name


def family(name):
    parts = name.rsplit(".", 1)
    base = parts[0] if len(parts) == 2 and parts[1].isdigit() else name
    return "lens" if name == "rim.011" else base


def frame_at(index):
    time = FIRST + index * STEP
    frame = int(time)
    scene.frame_set(frame, subframe=time - frame)


def evaluate(o):
    depsgraph = bpy.context.evaluated_depsgraph_get()
    evaluated = o.evaluated_get(depsgraph)
    mesh = evaluated.to_mesh()
    mesh.calc_loop_triangles()
    positions = np.zeros(len(mesh.vertices) * 3, dtype=np.float64)
    mesh.vertices.foreach_get("co", positions)
    normals = np.zeros(len(mesh.loops) * 3, dtype=np.float64)
    mesh.corner_normals.foreach_get("vector", normals)
    triangles = [(tuple(t.vertices), tuple(t.loops), t.material_index) for t in mesh.loop_triangles]
    evaluated.to_mesh_clear()
    return positions.reshape(-1, 3), normals.reshape(-1, 3), triangles


def with_keys(o, values):
    keys = o.data.shape_keys if o.type == 'MESH' else None
    held = None
    if keys and keys.animation_data:
        held = keys.animation_data.action
        keys.animation_data.action = None
    saved = [k.value for k in keys.key_blocks] if keys else []
    if keys:
        for k in keys.key_blocks[1:]:
            k.value = values.get(k.name, 0.0)
        o.data.update()
    bpy.context.view_layer.update()
    result = evaluate(o)
    if keys:
        for k, v in zip(keys.key_blocks, saved):
            k.value = v
        if held is not None:
            keys.animation_data.action = held
        o.data.update()
    bpy.context.view_layer.update()
    return result


def key_blocks(o):
    if o.type != 'MESH' or not o.data.shape_keys:
        return []
    return list(o.data.shape_keys.key_blocks[1:])


class Part:
    def __init__(self, o):
        self.object = o
        base_positions, base_normals, triangles = with_keys(o, {})
        self.vertex_count = len(base_positions)
        materials = [family(s.material.name) if s.material else "-" for s in o.material_slots] or ["-"]
        index_of = {}
        corner_vertex = []
        corner_loop = []
        by_material = {}
        for vertices, loops, material in triangles:
            tri = []
            for v, l in zip(vertices, loops):
                n = base_normals[l]
                key = (v, round(n[0], 3), round(n[1], 3), round(n[2], 3))
                index = index_of.get(key)
                if index is None:
                    index = len(corner_vertex)
                    index_of[key] = index
                    corner_vertex.append(v)
                    corner_loop.append(l)
                tri.append(index)
            by_material.setdefault(min(material, len(materials) - 1), []).append(tri)
        self.indices = []
        self.submeshes = []
        for material, tris in sorted(by_material.items()):
            start = len(self.indices)
            for tri in tris:
                self.indices.extend(tri)
            self.submeshes.append({"material": materials[material], "start": start, "count": len(self.indices) - start})
        self.cv = np.array(corner_vertex)
        self.cl = np.array(corner_loop)
        self.positions = base_positions[self.cv]
        self.normals = base_normals[self.cl]
        self.keys = []
        deltas = []
        normal_deltas = []
        for k in key_blocks(o):
            context = {}
            relative = k.relative_key
            while relative != o.data.shape_keys.key_blocks[0] and relative.name not in context:
                context[relative.name] = 1.0
                relative = relative.relative_key
            before = with_keys(o, context) if context else (base_positions, base_normals, None)
            after = with_keys(o, dict(context, **{k.name: 1.0}))
            if len(before[0]) != self.vertex_count or len(after[0]) != self.vertex_count:
                raise RuntimeError("%s key %s changes the topology" % (o.name, k.name))
            deltas.append((after[0] - before[0])[self.cv])
            normal_deltas.append((after[1] - before[1])[self.cl])
            self.keys.append(k.name)
        self.deltas = np.array(deltas).reshape(len(deltas), -1, 3) if deltas else np.zeros((0, len(self.cv), 3))
        self.normal_deltas = np.array(normal_deltas).reshape(len(normal_deltas), -1, 3) if normal_deltas else np.zeros((0, len(self.cv), 3))
        self.matrices = np.zeros((COUNT, 3, 4))
        self.weights = np.zeros((COUNT, len(self.keys)))

    def rebuilt(self, weights):
        return self.positions + np.tensordot(weights, self.deltas, axes=1)

    def rebuilt_normals(self, weights):
        return self.normals + np.tensordot(weights, self.normal_deltas, axes=1)

    def residual(self, index):
        actual, normals, _ = evaluate(self.object)
        if len(actual) != self.vertex_count:
            raise RuntimeError("%s changes topology over time" % self.object.name)
        return actual[self.cv] - self.rebuilt(self.weights[index]), normals[self.cl] - self.rebuilt_normals(self.weights[index])

    def bake(self):
        residuals = []
        normal_residuals = []
        for index in range(COUNT):
            frame_at(index)
            r, n = self.residual(index)
            residuals.append(r.reshape(-1))
            normal_residuals.append(n.reshape(-1))
        R = np.array(residuals)
        N = np.array(normal_residuals)
        U, S, Vt = np.linalg.svd(R, full_matrices=False)
        rank = 1
        while rank < min(12, len(S)):
            approx = (U[:, :rank] * S[:rank]) @ Vt[:rank]
            if np.abs(approx - R).max() < TOLERANCE:
                break
            rank += 1
        C = U[:, :rank] * S[:rank]
        B = Vt[:rank].reshape(rank, -1, 3)
        BN = np.linalg.lstsq(C, N, rcond=None)[0].reshape(rank, -1, 3)
        error = np.abs(C @ Vt[:rank] - R).max()
        self.deltas = np.concatenate([self.deltas, B])
        self.normal_deltas = np.concatenate([self.normal_deltas, BN])
        self.keys += ["_bake%d" % i for i in range(rank)]
        self.weights = np.concatenate([self.weights, C], axis=1)
        print("BAKE", self.object.name, "rank", rank, "left", float(error))

    def mesh_json(self):
        count = len(self.cv)
        indices = np.array(self.indices, dtype=np.uint16 if count < 65536 else np.uint32)
        fields = [self.positions.astype(np.float16), self.normals.astype(np.float16), self.deltas.astype(np.float16), self.normal_deltas.astype(np.float16), indices]
        digest = hashlib.sha1(b"".join(f.tobytes() for f in fields) + json.dumps(self.submeshes).encode() + json.dumps(self.keys).encode()).hexdigest()
        return digest, fields, {"vertices": count, "indices": len(self.indices), "submeshes": self.submeshes, "keys": self.keys, "wide": count >= 65536}


meshes = []
mesh_ids = {}
poses = []
for name, collection_name in POSES:
    collection = ducks(collection_name)
    cx, cy = CENTRES[collection_name]
    pivot = pivot_matrix(collection)
    frame_at(0)
    view = camera.matrix_world.inverted()
    depsgraph = bpy.context.evaluated_depsgraph_get()
    depths = [-(view @ pivot @ o.evaluated_get(depsgraph).matrix_world @ mathutils.Vector(c)).z for o in mesh_objects(collection) for c in o.evaluated_get(depsgraph).bound_box]
    near, far = min(depths), max(depths)
    span = (far - near) * 3 + 4
    crop = local_matrix(cx, cy, (near + far) / 2)
    parts = [Part(o) for o in mesh_objects(collection)]
    for index in range(COUNT):
        frame_at(index)
        depsgraph = bpy.context.evaluated_depsgraph_get()
        for part in parts:
            evaluated = part.object.evaluated_get(depsgraph)
            matrix = crop @ pivot @ evaluated.matrix_world
            part.matrices[index] = np.array([[matrix[r][c] for c in range(4)] for r in range(3)])
            if part.keys:
                keys = part.object.data.shape_keys.evaluated_get(depsgraph)
                part.weights[index] = [k.value for k in keys.key_blocks[1:]]
    for part in parts:
        worst = 0.0
        for index in (0, 60, 120, 180, 240, 300, 360):
            frame_at(index)
            worst = max(worst, float(np.abs(part.residual(index)[0]).max()))
        if worst > TOLERANCE:
            print("RESIDUAL", name, part.object.name, worst)
            part.bake()
    pose_parts = []
    for part in parts:
        digest, fields, info = part.mesh_json()
        if digest not in mesh_ids:
            offsets = [put(f) if f.size else -1 for f in fields]
            info.update({"positions": offsets[0], "normals": offsets[1], "deltas": offsets[2], "normalDeltas": offsets[3], "index": offsets[4]})
            mesh_ids[digest] = len(meshes)
            meshes.append(info)
        pose_parts.append({
            "object": short_name(part.object),
            "mesh": mesh_ids[digest],
            "matrices": put(part.matrices.astype(np.float16)),
            "weights": put(part.weights.astype(np.float32)) if part.weights.size else -1,
        })
    poses.append({"name": name, "projection": [v for row in projection(span) for v in row], "parts": pose_parts})
    print("POSE", name, "parts", [p["object"] for p in pose_parts])

header = json.dumps({"version": 1, "fps": 60, "samples": COUNT, "first": FIRST, "step": STEP, "meshes": meshes, "poses": poses}, separators=(",", ":")).encode()
payload = bytearray(b"DUCK")
payload += struct.pack("<I", len(header))
payload += header
while len(payload) % 16:
    payload.append(0)
payload += blob
if out.endswith(".xz"):
    import lzma
    payload = lzma.compress(bytes(payload), format=lzma.FORMAT_XZ, check=lzma.CHECK_NONE, preset=9 | lzma.PRESET_EXTREME)
with open(out, "wb") as f:
    f.write(payload)
print("WROTE", out, len(payload), "bytes, header", len(header), "blob", len(blob), "meshes", len(meshes), "vertices", sum(m["vertices"] for m in meshes))
