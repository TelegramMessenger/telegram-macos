import contextlib
import hashlib
import io
import os
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
SENTINEL = b"last verified answers\n"


class CompleteLineTests(unittest.TestCase):
    def run_command(self, name, fault, record=True):
        previous = Path.cwd()
        try:
            with tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                script = root / "rust" / name / "compare.py"
                golden = script.parent / "tests/swift.txt"
                golden.parent.mkdir(parents=True)
                golden.write_bytes(SENTINEL)
                shutil.copyfile(ROOT / "rust" / name / "compare.py", script)
                platform = root / "packages/PlatformServices/Sources/PlatformServices"
                contract = root / "packages/WidgetRenderXPC/Sources/WidgetRenderContract"
                for folder, files in ((platform, {"IsolatedPayload":"", "PlatformRemoteWidget":"public protocol", "IsolatedMessage":"public struct IsolatedMessage", "PlatformGeometry":"    public func covers"}), (contract, {"WidgetFrameGeometry":"", "WidgetSurfaceLayout":"", "WidgetRenderMessages":"", "WidgetRenderChannel":"", "WidgetInputTrust":"", "WidgetRemoteMessages":"public struct WidgetRemoteResizeDiff\npublic struct WidgetRemoteMenu"})):
                    folder.mkdir(parents=True)
                    for filename, contents in files.items(): (folder/(filename+".swift")).write_text(contents)
                calls = []

                def response(n, side, benchmark=False):
                    if (not benchmark and fault in ("both-short", side + "-short")) or (benchmark and fault == "bench-short"):
                        n -= 1
                    if not benchmark and fault in ("both-extra",side+"-extra"):
                        n += 1
                    output = "answer\n" * max(0,n)
                    if (not benchmark and fault == "unterminated") or (benchmark and fault == "bench-unterminated"):
                        output = output[:-1]
                    return output

                def run(args, **kwargs):
                    if args[0] in ("swiftc", "cargo"):
                        return subprocess.CompletedProcess(args, 0)
                    side = "swift" if Path(args[0]).name == "swift-rich" else "rust"
                    benchmark = "20000" in args
                    calls.append((side,benchmark))
                    return subprocess.CompletedProcess(args, 0, response(len(kwargs["input"].splitlines()), side, benchmark))

                def out(args, **kwargs):
                    if args[0] == "git":
                        namespace = runpy.run_path(str(script))
                        return "\n".join(n + " {\n}" for n in namespace["names"])
                    side = "swift" if Path(args[0]).name == "main" else "rust"
                    calls.append((side,False))
                    return response(len(kwargs["input"].splitlines()),side)

                class Digest:
                    def hexdigest(self):
                        return "90ed3e39713f1346b33dcb997e477afc7a2ec8dc6c933ff80d6a3946f4b7b447"
                argv = [str(script)] + (["rust-rich"] if name == "rich-rows" else [])
                if record: argv.append("--record" if name == "rich-rows" else "record")
                code = 0
                with patch.object(sys,"argv",argv),patch.dict(os.environ,{"WIDGET_RENDER_SWIFT_REFERENCE":str(root/"packages")}),patch.object(subprocess,"run",side_effect=run),patch.object(subprocess,"check_output",side_effect=out),patch.object(hashlib,"sha256",return_value=Digest()),contextlib.redirect_stdout(io.StringIO()),contextlib.redirect_stderr(io.StringIO()):
                    try:
                        runpy.run_path(str(script),run_name="__main__")
                    except SystemExit as error:
                        code=error.code
                    except (AssertionError,IndexError) as error:
                        code=type(error).__name__
                return code,calls,golden.read_bytes()
        finally:
            os.chdir(previous)

    def test_complete_replies(self):
        for name in ("rich-rows","widget-render-wire"):
            with self.subTest(name=name):
                code,calls,data=self.run_command(name,"")
                self.assertEqual(code,0)
                self.assertNotEqual(data,SENTINEL)
                self.assertIn(("swift",False),calls)
                self.assertIn(("rust",False),calls)

    def test_incomplete_replies_keep_previous_record(self):
        for name in ("rich-rows","widget-render-wire"):
            for fault in ("both-short","both-extra","rust-short","rust-extra","swift-extra","unterminated"):
                with self.subTest(name=name,fault=fault):
                    code,calls,data=self.run_command(name,fault)
                    self.assertNotEqual(code,0)
                    self.assertEqual(data,SENTINEL)
        for fault in ("bench-short","bench-unterminated"):
            with self.subTest(benchmark=fault):
                code,calls,data=self.run_command("rich-rows",fault)
                self.assertNotEqual(code,0)
                self.assertEqual(data,SENTINEL)


if __name__ == "__main__": unittest.main()
