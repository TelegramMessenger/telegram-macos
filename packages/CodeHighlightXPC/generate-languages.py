import pathlib
import struct

package = pathlib.Path(__file__).resolve().parent
data = (package.parent.parent / "submodules/libprisma/libprisma/grammars.dat").read_bytes()
offset = 0


def uint8():
    global offset
    value = data[offset]
    offset += 1
    return value


def uint16():
    global offset
    value = struct.unpack_from("<H", data, offset)[0]
    offset += 2
    return value


def string():
    global offset
    length = uint8()
    if length >= 254:
        length = uint8() | uint8() << 8 | uint8() << 16
    value = data[offset:offset + length].decode("utf-8")
    offset += length
    return value


for _ in range(uint16()):
    string()
for _ in range(uint16()):
    for _ in range(uint8()):
        string()
        for _ in range(uint8()):
            uint16()
languages = []
for _ in range(uint16()):
    languages.append(string())
    string()
    uint16()
assert offset == len(data)
assert all(name.isascii() and all(character.isalnum() or character in "-+_#" for character in name) for name in languages)
destination = package / "Sources/CodeHighlightXPC/CodeHighlightLanguages.swift"
destination.write_text(
    "import Foundation\n\npublic enum CodeHighlightLanguages {\n    public static let supported: Set<String> = [\n"
    + "".join('        "' + name + '",\n' for name in sorted(languages))
    + "    ]\n}\n"
)
