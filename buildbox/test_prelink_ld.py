from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import unittest


WRAPPERS = [Path(__file__).with_name(name) for name in ("prelink-ld.sh", "prelink-ld++.sh")]
TARGETS = {"x86_64": "x86_64-apple-macos10.13", "arm64": "arm64-apple-macos11.0"}
CONSTANT = 255

SHARED = """
    .section __TEXT,__const
    .private_extern _shared
    .globl _shared
    .weak_definition _shared
    .p2align 2
_shared:
    .long 0x10000000
"""
LOADS = {
    "x86_64": ("LCPI0_0", "movzwl LCPI0_0(%rip), %eax"),
    "arm64": ("lCPI0_0", "adrp x8, lCPI0_0@PAGE\n    ldrh w0, [x8, lCPI0_0@PAGEOFF]"),
}


def keeper():
    return SHARED + """
    .globl _neighbour
    .p2align 2
_neighbour:
    .long 0x4c0ac8
    .subsections_via_symbols
"""


def first():
    return SHARED + "    .subsections_via_symbols\n"


def second(arch):
    label, load = LOADS[arch]
    return f"""
    .section __TEXT,__text,regular,pure_instructions
    .globl _load
    .p2align 2
_load:
    {load}
    ret
    .section __TEXT,__const
    .p2align 1
{label}:
    .short {CONSTANT}
    .subsections_via_symbols
"""


@unittest.skipUnless(shutil.which("xcrun"), "needs Xcode command line tools")
class PrelinkConstantTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)

    def run_tool(self, *command):
        return subprocess.run([str(word) for word in command], check=True, capture_output=True, text=True).stdout

    def assemble(self, arch, name, source):
        path = self.root / f"{name}-{arch}.s"
        path.write_text(source)
        output = path.with_suffix(".o")
        self.run_tool("xcrun", "clang", "-target", TARGETS[arch], "-c", path, "-o", output)
        return output

    def linked(self, arch, wrapper, *flags):
        package = self.root / f"package-{arch}.o"
        self.run_tool(wrapper, "-target", TARGETS[arch], "-r", "-nostdlib",
                      self.assemble(arch, "first", first()), self.assemble(arch, "second", second(arch)), "-o", package)
        image = self.root / f"image-{arch}.dylib"
        self.run_tool("xcrun", "clang", "-target", TARGETS[arch], "-dynamiclib", *flags,
                      self.assemble(arch, "keeper", keeper()), package, "-o", image)
        return image

    def loaded_constant(self, arch, image):
        symbols = {line.split()[-1]: int(line.split()[0], 16) for line in self.run_tool("xcrun", "nm", image).splitlines() if len(line.split()) == 3}
        load = symbols["_load"]
        data = image.read_bytes()
        if arch == "x86_64":
            self.assertEqual(data[load:load + 3], b"\x0f\xb7\x05")
            address = load + 7 + struct.unpack_from("<i", data, load + 3)[0]
        else:
            page, offset = struct.unpack_from("<II", data, load)
            pages = (page >> 5 & 0x7ffff) << 2 | page >> 29 & 3
            address = (load & ~0xfff) + (pages << 12) + (offset >> 10 & 0xfff) * 2
        return struct.unpack_from("<H", data, address)[0]

    def test_constants_after_a_shared_symbol_survive_the_final_link(self):
        for arch in TARGETS:
            for wrapper in WRAPPERS:
                for flags in ((), ("-Wl,-dead_strip",)):
                    with self.subTest(arch=arch, wrapper=wrapper.name, flags=flags):
                        self.assertEqual(self.loaded_constant(arch, self.linked(arch, wrapper, *flags)), CONSTANT)


if __name__ == "__main__":
    unittest.main()
