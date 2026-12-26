import tempfile
import unittest
from pathlib import Path
import requirements

class CheckoutTests(unittest.TestCase):
    paths = ("packages/Loom/Devkit/gpui/Cargo.toml", "third-party/widget-sandbox/Package.swift",
             "submodules/tlottie/Cargo.toml", "submodules/tinyasr/Cargo.toml",
             "submodules/tg_owt/CMakeLists.txt", "submodules/tgcalls/tgcalls",
             "submodules/telegram-ios/submodules/.keep", "submodules/telegram-ios/third-party/td/td/CMakeLists.txt")

    def check(self, system, absent=(), calls=False):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            for name in self.paths:
                if not any(name.startswith(prefix + "/") for prefix in absent):
                    path = root / name
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.touch()
            return requirements.checkout_problems(root, system, True, calls, False)

    def expected(self, names):
        return [f"not checked out: {', '.join(names)}. No SSH key is needed with: {requirements.SSH_FREE} {' '.join(names)}"] if names else []

    def test_native_helper_checkouts(self):
        for system in ("Linux", "Windows", "Darwin"):
            for absent in ((), ("submodules/tlottie",), ("submodules/tinyasr",), ("submodules/tlottie", "submodules/tinyasr")):
                with self.subTest(system=system, absent=absent):
                    self.assertEqual(self.check(system, absent), self.expected(absent if system != "Darwin" else ()))

    def test_existing_checkout_diagnostics(self):
        absent = ("packages/Loom", "third-party/widget-sandbox")
        self.assertEqual(self.check("Windows", absent), self.expected(absent))

    def test_call_engine_checkout_diagnostics(self):
        absent = ("submodules/tg_owt", "submodules/tgcalls")
        self.assertEqual(self.check("Windows", absent, calls=True), self.expected(absent))
        self.assertEqual(self.check("Linux", calls=True), [])

if __name__ == "__main__":
    unittest.main()
