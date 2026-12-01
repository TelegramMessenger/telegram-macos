#!/usr/bin/env python3
import os
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[3]
here = Path(__file__).resolve().parent
output = Path(sys.argv[1]).resolve() if len(sys.argv) == 2 else Path(tempfile.mkdtemp(prefix="docs-recognition-"))
if len(sys.argv) > 2:
    raise SystemExit("usage: run.py [output-directory]")
output.mkdir(parents=True, exist_ok=True)
package = output / "package"
sources = package / "Sources" / "RecognitionHarness"
tests = package / "Tests" / "RecognitionHarnessTests"
sources.mkdir(parents=True, exist_ok=True)
tests.mkdir(parents=True, exist_ok=True)
source = (root / "packages/TextRecognizing/Sources/TextRecognizing/TextRecognizing.swift").read_text()
marker = "@available(macOS 10.15, *)\ninternal extension TextRecognizing"
if source.count(marker) != 1 or source.count("public static func recognize(") != 1:
    raise SystemExit("recognition source extraction no longer matches")
source = source.split(marker)[0]
source = "\n".join(line for line in source.splitlines() if line not in {"import Postbox", "import TelegramCore", "import Translate"})
(sources / "TextRecognizing.swift").write_text(source)
(sources / "Stubs.swift").write_text((here / "Stubs.swift").read_text())
(tests / "RecognitionTests.swift").write_text((here / "RecognitionTests.swift").read_text())
manifest = '''// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "RecognitionHarness",
    platforms: [.macOS(.v10_15)],
    products: [.library(name: "RecognitionHarness", targets: ["RecognitionHarness"])],
    dependencies: [
        .package(name: "SSignalKit", path: SIGNAL_PATH),
        .package(name: "DocumentXPC", path: DOCUMENT_PATH)
    ],
    targets: [
        .target(name: "RecognitionHarness", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit"), .product(name: "DocumentXPC", package: "DocumentXPC")]),
        .testTarget(name: "RecognitionHarnessTests", dependencies: ["RecognitionHarness"])
    ]
)
'''
import json
manifest = manifest.replace("SIGNAL_PATH", json.dumps(str(root / "submodules/telegram-ios/submodules/SSignalKit"))).replace("DOCUMENT_PATH", json.dumps(str(root / "packages/DocumentXPC")))
(package / "Package.swift").write_text(manifest)
environment = dict(os.environ)
environment["CLANG_MODULE_CACHE_PATH"] = str(output / "clang-cache")
command = ["swift", "test", "--package-path", str(package), "--scratch-path", str(output / "build"), "--disable-sandbox", "-j", "4"]
with (output / "tests.log").open("w") as log:
    process = subprocess.Popen(command, env=environment, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    for line in process.stdout:
        print(line, end="", flush=True)
        log.write(line)
    result = process.wait()
print(f"Evidence: {output / 'tests.log'}")
raise SystemExit(result)
