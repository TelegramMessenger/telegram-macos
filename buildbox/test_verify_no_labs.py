import importlib.util
import subprocess
import shutil
import tempfile
import unittest
from pathlib import Path


spec = importlib.util.spec_from_file_location("verify_no_labs", Path(__file__).with_name("verify-no-labs.py"))
verifier = importlib.util.module_from_spec(spec)
spec.loader.exec_module(verifier)


needs_xcrun = unittest.skipUnless(shutil.which("xcrun"), "reads Mach-O binaries with xcrun strip, lipo and nm: needs a Mac")


class LabExclusionTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.app = self.root / "Telegram.app"
        self.mac = self.app / "Contents" / "MacOS"
        self.mac.mkdir(parents=True)

    @needs_xcrun
    def compile(self, source, destination=None, debug=False, source_name="fixture.c"):
        path = self.root / source_name
        path.write_text(source)
        destination = destination or self.mac / "Telegram"
        destination.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(["xcrun", "clang", *(["-g"] if debug else []), str(path), "-o", str(destination)], check=True, capture_output=True)
        symbols = Path(str(destination) + ".dSYM")
        if symbols.exists():
            shutil.move(str(symbols), str(self.root / "fixture.dSYM"))
        return destination

    def test_clean_binary(self):
        self.compile("int main(void) { return 0; }")
        verifier.verify(self.app)

    @needs_xcrun
    def compile_symbol_with_invalid_utf8(self, name):
        source = self.root / "fixture.s"
        symbol = b'"_' + name + b'_\xc3(end"'
        source.write_bytes(
            b".text\n.globl _main\n_main:\nmovl $0, %eax\nretq\n"
            + b".globl " + symbol + b"\n" + symbol + b":\nretq\n"
        )
        subprocess.run(
            ["xcrun", "clang", "-arch", "x86_64", "-mmacosx-version-min=10.13",
             str(source), "-o", str(self.mac / "Telegram")],
            check=True, capture_output=True,
        )

    def test_non_utf8_symbol_in_clean_binary(self):
        self.compile_symbol_with_invalid_utf8(b"fixture")
        verifier.verify(self.app)

    def test_non_utf8_symbol_does_not_hide_lab_marker(self):
        self.compile_symbol_with_invalid_utf8(b"PerfLabLeak")
        with self.assertRaisesRegex(ValueError, "lab code.*PerfLab"):
            verifier.verify(self.app)

    def test_debug_source_reference_is_not_lab_code(self):
        self.compile("int main(void) { return 0; }", debug=True, source_name="PerfLabFixture.c")
        verifier.verify(self.app)

    def test_lab_symbol(self):
        self.compile("void PerfLabLeak(void) {} int main(void) { PerfLabLeak(); return 0; }")
        with self.assertRaisesRegex(ValueError, "lab code"):
            verifier.verify(self.app)

    def test_stripped_launch_argument(self):
        binary = self.compile('#include <stdio.h>\nint main(void) { puts("-PerfLabScenarios"); return 0; }')
        subprocess.run(["xcrun", "strip", "-x", str(binary)], check=True, capture_output=True)
        with self.assertRaisesRegex(ValueError, "lab code"):
            verifier.verify(self.app)

    def test_nested_binary(self):
        self.compile("int main(void) { return 0; }")
        self.compile("void NetworkLabLeak(void) {} int main(void) { return 0; }", self.app / "Contents/PlugIns/Share.appex/Contents/MacOS/Share")
        with self.assertRaisesRegex(ValueError, "lab code"):
            verifier.verify(self.app)

    def test_named_artifact(self):
        self.compile("int main(void) { return 0; }")
        (self.app / "Contents/PerfLab.bundle").mkdir()
        with self.assertRaisesRegex(ValueError, "lab artifact"):
            verifier.verify(self.app)

    def test_missing_binaries(self):
        with self.assertRaisesRegex(ValueError, "no Mach-O"):
            verifier.verify(self.app)


if __name__ == "__main__":
    unittest.main()
