from __future__ import annotations

import argparse
from array import array
from dataclasses import dataclass
import hashlib
import json
from pathlib import Path
import random
import struct
import subprocess
import sys


ROOT = Path(__file__).resolve().parent
GOLDEN = ROOT / "swift-recorded.json"
SWIFT_SOURCE = "c5dcb77f2d5883cd37ebeca55a38e58f44a4e16b"
LOOM = "411869a86767ef95c17ab6398cb04ed27016e7f1"
DEFAULT_LIMIT = 100_000
HALF_WIDTH = 1.0 / 256.0
HEADER = struct.Struct("<fII")
MESH_HEADER = struct.Struct("<iIIII")
WORD = struct.Struct("<I")


@dataclass
class Mesh:
    positions: array
    normals: array
    texcoords: array
    indices: array
    material: int


@dataclass
class Case:
    width: float
    limit: int
    meshes: list[Mesh]


def mesh(positions=(), normals=(), texcoords=(), indices=(), material=-1) -> Mesh:
    return Mesh(array("f", positions), array("f", normals), array("f", texcoords), array("I", indices), material)


def grid(columns: int, rows: int, shift: int, attributes: bool, material: int = -1) -> Mesh:
    result = mesh(material=material)
    for y in range(rows + 1):
        for x in range(columns + 1):
            result.positions.extend(((shift + x) / 16, y / 16, 0))
            if attributes:
                result.texcoords.extend((x / columns, y / rows))
    if attributes:
        result.normals = array("f", (0, 0, 1)) * ((rows + 1) * (columns + 1))
    pitch = columns + 1
    for y in range(rows):
        for x in range(columns):
            first = y * pitch + x
            next_row = first + pitch
            result.indices.extend((first, first + 1, next_row, first + 1, next_row + 1, next_row))
    return result


def benchmark_cases() -> dict[str, Case]:
    return {
        "10k-full": Case(HALF_WIDTH, DEFAULT_LIMIT, [grid(100, 50, 0, True)]),
        "100k-positions": Case(HALF_WIDTH, DEFAULT_LIMIT, [grid(250, 200, 0, False)]),
        "100k-full": Case(HALF_WIDTH, DEFAULT_LIMIT, [grid(250, 200, 0, True)]),
        "500k-8-full": Case(HALF_WIDTH, DEFAULT_LIMIT, [grid(125, 250, n * 126, True) for n in range(8)]),
    }


def corpus() -> list[Case]:
    tetrahedron = mesh(
        (0, 0, 0, 2, 0, 0, 0, 1, 0, 0, 0, 3),
        (0, 0, 1, 1, 0, 0, 0, 1, 0, 0, 0, 1),
        (0, 0, 1, 0, 0, 1, 1, 1),
        (0, 2, 1, 0, 1, 3, 1, 2, 3, 0, 3, 2),
        2,
    )
    flat = mesh((0, 0, 0, 2, 0, 0, 4, 0, 0), indices=(0, 1, 2))
    mixed = mesh((0, 0, 0, 2, 0, 0, 0, 1, 0), indices=(0, 0, 1, 0, 1, 2))
    signed = mesh(
        (-0.0, -0.0, 0.0, 2.0, -0.0, -0.0, -0.0, 1.0, -0.0),
        (-0.0, 0.0, 1.0) * 3,
        (-0.0, -0.0, 1.0, 0.0, 0.0, 1.0),
        (0, 1, 2),
    )
    extreme = mesh(
        (-1e9, 0, 0, 1e9, 0, 0, 0, 1e9, 0, 1e-15, 1e-15, 0),
        indices=(0, 1, 2, 0, 3, 1, 0, 0, 1),
    )
    raw_partial = mesh((0, 0, 0, 2, 0, 0, 0, 1, 0), (0, 0, 1), (0, 0), (0, 1, 400, 0, 1, 2, 0))
    fixtures = [
        Case(HALF_WIDTH, DEFAULT_LIMIT, []),
        Case(HALF_WIDTH, DEFAULT_LIMIT, [mesh(), flat, tetrahedron, mixed]),
        Case(0.0, 1, [tetrahedron, tetrahedron]),
        Case(-0.0, 3, [signed, signed]),
        Case(HALF_WIDTH, DEFAULT_LIMIT, [signed, flat, signed]),
        Case(0.5, DEFAULT_LIMIT, [tetrahedron]),
        Case(HALF_WIDTH, DEFAULT_LIMIT, [extreme, raw_partial]),
        Case(HALF_WIDTH, 17, [grid(7, 4, 0, True, n) for n in range(5)]),
        Case(HALF_WIDTH, 0xFFFFFFFF, [tetrahedron]),
    ]
    rng = random.Random(4493)
    for n in range(2048):
        members = []
        for index in range(rng.randint(1, 5)):
            if n % 13 == 0:
                members.append(mesh())
                continue
            columns, rows = rng.randint(1, 8), rng.randint(1, 5)
            surface = grid(columns, rows, index * 17, rng.choice([True, False]), rng.randrange(-1, 11))
            for vertex in range(len(surface.positions) // 3):
                surface.positions[vertex * 3 + 2] = rng.randrange(-32, 33) / 512
            if surface.normals and n % 3 == 0:
                for i in range(0, len(surface.normals), 3):
                    surface.normals[i] = rng.randrange(-16, 17) / 256
                    surface.normals[i + 1] = rng.randrange(-16, 17) / 256
            if n % 7 == 0:
                surface.indices.extend((0, 0, 0))
            if n % 11 == 0:
                surface.indices.extend((0, 1, 0))
            if n % 17 == 0:
                del surface.texcoords[:]
            if n % 19 == 0:
                del surface.normals[:]
            members.append(surface)
        width = rng.choice([0.0, HALF_WIDTH, 1e-7, 0.03125, 0.25, 0.8])
        limit = rng.choice([1, 2, 17, 41, 73, DEFAULT_LIMIT])
        fixtures.append(Case(width, limit, members))
    for n in range(512):
        exponent = rng.randint(-120, 26)
        scale = 2.0 ** exponent
        values = [rng.randint(-4, 4) * scale for _ in range(9)]
        values[n % 9] = -0.0
        side = mesh(values, (-0.0, 0.0, 1.0) * 3, (-0.0, 0.0, 1.0, -0.0, -0.0, 1.0),
                    (0, 1, 2, 2, 1, 0), n % 8 - 1)
        fixtures.append(Case(HALF_WIDTH if n % 2 else 0.0, DEFAULT_LIMIT, [side]))
    return fixtures


def array_bytes(values: array) -> bytes:
    if values.itemsize != 4:
        raise ValueError("wireframe input requires four-byte values")
    if sys.byteorder == "little":
        return values.tobytes()
    copy = values[:]
    copy.byteswap()
    return copy.tobytes()


def write_cases(path: Path, cases: list[Case]) -> None:
    with path.open("wb") as stream:
        stream.write(WORD.pack(len(cases)))
        for case in cases:
            stream.write(HEADER.pack(case.width, case.limit, len(case.meshes)))
            for m in case.meshes:
                arrays = (m.positions, m.normals, m.texcoords, m.indices)
                stream.write(MESH_HEADER.pack(m.material, *(len(values) for values in arrays)))
                for values in arrays:
                    stream.write(array_bytes(values))


def digest(path: Path) -> str:
    checksum = hashlib.sha256()
    with path.open("rb") as stream:
        while block := stream.read(1024 * 1024):
            checksum.update(block)
    return checksum.hexdigest()


def check_equal(first: Path, second: Path) -> None:
    with first.open("rb") as a, second.open("rb") as b:
        offset = 0
        while True:
            left, right = a.read(1024 * 1024), b.read(1024 * 1024)
            if left != right:
                mismatch = next((i for i, (x, y) in enumerate(zip(left, right)) if x != y), min(len(left), len(right)))
                raise ValueError(f"{first.name} and {second.name} differ at byte {offset + mismatch}")
            if not left:
                break
            offset += len(left)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--rust", type=Path, required=True)
    parser.add_argument("--swift", type=Path)
    parser.add_argument("--directory", type=Path, required=True)
    parser.add_argument("--record", action="store_true")
    parser.add_argument("--check-copies", action="store_true")
    args = parser.parse_args()
    if args.record and args.swift is None:
        parser.error("--record requires --swift")
    args.directory.mkdir(parents=True, exist_ok=True)
    expected = None if args.record else json.loads(GOLDEN.read_text(encoding="utf-8"))
    if expected is not None and (expected["swift_source_blob"] != SWIFT_SOURCE or expected["loom"] != LOOM):
        raise ValueError("the wireframe record uses a different Swift source or Loom revision")
    recorded = {"swift_source_blob": SWIFT_SOURCE, "loom": LOOM, "cases": {}}
    generated = {"corpus": corpus(), **{key: [case] for key, case in benchmark_cases().items()}}
    for name, cases in generated.items():
        source = args.directory / f"{name}.input"
        rust = args.directory / f"{name}.rust"
        swift = args.directory / f"{name}.swift"
        write_cases(source, cases)
        subprocess.run([str(args.rust.resolve()), "compare", str(source), str(rust)], check=True)
        if args.swift is not None:
            subprocess.run([str(args.swift.resolve()), "compare", str(source), str(swift)], check=True)
            check_equal(swift, rust)
        if args.check_copies:
            copied = args.directory / f"{name}.copies"
            subprocess.run([str(args.rust.resolve()), "compare-copies", str(source), str(copied)], check=True)
            check_equal(rust, copied)
        outcome = {
            "cases": len(cases),
            "input_sha256": digest(source),
            "output_bytes": rust.stat().st_size,
            "output_sha256": digest(swift if args.swift is not None else rust),
        }
        if expected is not None and outcome != expected["cases"][name]:
            raise ValueError(f"{name} differs from the recorded Swift result")
        recorded["cases"][name] = outcome
        print(f"{name}: {len(cases)} cases, {outcome['output_bytes']} output bytes, equal", flush=True)
    if args.record:
        GOLDEN.write_text(json.dumps(recorded, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
