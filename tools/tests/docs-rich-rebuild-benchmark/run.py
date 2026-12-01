import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[3]
HERE = Path(__file__).resolve().parent
PREVIOUS = "7d527fefca8432b27ea98903a702765641737de8"
UNCHANGED = "8c4109ea0"
TEXT_PATH = "packages/DocumentXPC/Sources/DocumentXPC/DocumentAttributedText.swift"
PASTE_PATH = "packages/ChatUI/Sources/ChatUI/ChatInputView.swift"


def original(revision, path):
    return subprocess.check_output(["git", "show", f"{revision}:{path}"], cwd=ROOT, text=True)


if len(sys.argv) != 2:
    raise SystemExit("usage: run.py OUTPUT_DIRECTORY")
output = Path(sys.argv[1]).resolve()
package = output / "package"
sources = package / "Sources/DocsRichRebuildBenchmark"
sources.mkdir(parents=True, exist_ok=True)
(output / "results.json").unlink(missing_ok=True)
previous = original(PREVIOUS, TEXT_PATH)
attachment = previous[previous.index("final class DocumentOpaqueAttachment:"):previous.index("public struct DocumentTextRun:")]
attachment = attachment.replace("DocumentOpaqueAttachment", "PreviousOpaqueAttachment")
method = previous[previous.index("    public func makeAttributedString()"):previous.rindex("\n}")]
method = method.replace("public func makeAttributedString()", "func previousAttributedString()")
method = method.replace("DocumentOpaqueAttachment", "PreviousOpaqueAttachment")
(sources / "Previous.swift").write_text("import AppKit\nimport DocumentXPC\n" + attachment + "extension DocumentAttributedText {\n" + method + "\n}\n")
paste = original(UNCHANGED, PASTE_PATH)
start = paste.index("(try? NSAttributedString(data: data, options:")
expression = paste[start:paste.index("  {", start)]
(sources / "Original.swift").write_text("import AppKit\nfunc originalRichText(_ data: Data) -> NSAttributedString? {\nreturn " + expression + "\n}\n")
shutil.copyfile(HERE / "main.swift", sources / "main.swift")
manifest = '''// swift-tools-version:5.5
import PackageDescription
let package = Package(
    name: "DocsRichRebuildBenchmark",
    platforms: [.macOS(.v10_15)],
    dependencies: [.package(name: "DocumentXPC", path: DOCUMENT_PATH)],
    targets: [.executableTarget(name: "DocsRichRebuildBenchmark", dependencies: [
        .product(name: "DocumentXPC", package: "DocumentXPC"),
        .product(name: "DocumentServer", package: "DocumentXPC")
    ])]
)
'''
(package / "Package.swift").write_text(manifest.replace("DOCUMENT_PATH", json.dumps(str(ROOT / "packages/DocumentXPC"))))
(output / "provenance.json").write_text(json.dumps({
    "previous_revision": PREVIOUS,
    "previous_source": TEXT_PATH,
    "previous_sha256": hashlib.sha256(previous.encode()).hexdigest(),
    "current_sha256": hashlib.sha256((ROOT / TEXT_PATH).read_bytes()).hexdigest(),
    "unchanged_revision": UNCHANGED,
    "unchanged_source": PASTE_PATH,
    "unchanged_sha256": hashlib.sha256(paste.encode()).hexdigest(),
    "adaptation": "Previous reconstruction method and opaque attachment subclass renamed to coexist with current public types. Unchanged native RTF import expression extracted verbatim. Both comparisons run in the same release process; IPC, launch, admission and sandbox costs are excluded. The stage gate requires at least 10% less reconstruction CPU than the previous implementation, and cannot establish the separate signed 1.10x acceptance budget."
}, indent=2) + "\n")
environment = dict(os.environ)
environment["CLANG_MODULE_CACHE_PATH"] = str(output / "module-cache")
environment["SWIFT_MODULECACHE_PATH"] = str(output / "module-cache")
command = ["swift", "build", "--package-path", str(package), "--scratch-path", str(output / "build"), "--cache-path", str(output / "cache"), "--config-path", str(output / "config"), "--security-path", str(output / "security"), "--disable-sandbox", "--build-system", "native", "-debug-info-format", "none", "--jobs", "4", "-c", "release", "-Xswiftc", "-O", "-Xswiftc", "-Xfrontend", "-Xswiftc", "-disable-reflection-metadata"]
with (output / "build.log").open("w") as log:
    subprocess.run(command, env=environment, stdout=log, stderr=subprocess.STDOUT, check=True)
binary = Path(subprocess.check_output(command + ["--show-bin-path"], env=environment, text=True).strip()) / "DocsRichRebuildBenchmark"
result = subprocess.run([str(binary), str(output / "results.json")], env=environment)
print("Evidence:", output, flush=True)
raise SystemExit(result.returncode)
