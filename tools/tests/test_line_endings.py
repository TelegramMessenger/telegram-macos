import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TEXT = b"one\ntwo\n"


class LineEndingsTest(unittest.TestCase):
    def test_a_checkout_with_autocrlf_keeps_the_committed_bytes(self):
        with tempfile.TemporaryDirectory() as directory:
            repository = Path(directory)

            def git(*arguments):
                subprocess.run(["git", "-c", "core.autocrlf=true", "-c", "core.safecrlf=false", *arguments], cwd=repository, check=True, capture_output=True)

            git("init", "-q")
            (repository / ".gitattributes").write_bytes((ROOT / ".gitattributes").read_bytes())
            files = {"rust/encodings/src/tables/936.txt": TEXT, "tools/data.json": TEXT, "image.bin": b"\0\r\n\n"}
            for name, content in files.items():
                (repository / name).parent.mkdir(parents=True, exist_ok=True)
                (repository / name).write_bytes(content)
            git("add", ".")
            for name in files:
                (repository / name).unlink()
            git("checkout", "--", ".")
            for name, content in files.items():
                self.assertEqual((repository / name).read_bytes(), content, name)


if __name__ == "__main__":
    unittest.main()
