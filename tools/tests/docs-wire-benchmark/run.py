import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

if len(sys.argv) != 2:
    raise SystemExit("usage: run.py OUTPUT_DIRECTORY")

root = Path(__file__).resolve().parents[3]
here = Path(__file__).resolve().parent
output = Path(sys.argv[1]).resolve()
package = output / "package"
sources = package / "Sources/DocsWireBenchmark"
sources.mkdir(parents=True, exist_ok=True)
(output / "metrics.json").unlink(missing_ok=True)
shutil.copyfile(here / "main.swift", sources / "main.swift")
manifest = '''// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "DocsWireBenchmark",
    platforms: [.macOS(.v10_15)],
    dependencies: [.package(name: "DocumentXPC", path: DOCUMENT_PATH)],
    targets: [.executableTarget(name: "DocsWireBenchmark", dependencies: [.product(name: "DocumentXPC", package: "DocumentXPC"), .product(name: "DocumentServer", package: "DocumentXPC")])]
)
'''
(package / "Package.swift").write_text(manifest.replace("DOCUMENT_PATH", json.dumps(str(root / "packages/DocumentXPC"))))
environment = dict(os.environ)
environment["CLANG_MODULE_CACHE_PATH"] = str(output / "module-cache")
environment["SWIFTPM_MODULECACHE_OVERRIDE"] = str(output / "module-cache")
command = ["swift", "build", "--package-path", str(package), "--scratch-path", str(output / "build"), "--cache-path", str(output / "cache"), "--config-path", str(output / "config"), "--security-path", str(output / "security"), "--disable-sandbox", "--build-system", "native", "-debug-info-format", "none", "-c", "release", "-Xswiftc", "-O", "-Xswiftc", "-Xfrontend", "-Xswiftc", "-disable-reflection-metadata", "-j", "4"]
with (output / "build.log").open("w") as log:
    subprocess.run(command, env=environment, stdout=log, stderr=subprocess.STDOUT, check=True)
binary = Path(subprocess.check_output(command + ["--show-bin-path"], env=environment, text=True).strip()) / "DocsWireBenchmark"
with (output / "run.log").open("w") as log:
    process = subprocess.Popen([str(binary), str(output)], env=environment, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    for line in process.stdout:
        print(line, end="", flush=True)
        log.write(line)
    result = process.wait()
print(f"Evidence: {output / 'metrics.json'}")
raise SystemExit(result)
