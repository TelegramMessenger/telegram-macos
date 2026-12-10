import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

lab = Path(__file__).resolve().parent
root = lab.parents[3]
parser = argparse.ArgumentParser()
parser.add_argument("--source", type=Path, default=root / "packages/EntertainmentUI/Sources/EntertainmentUI/EmojiesItemStore.swift")
parser.add_argument("--binary", type=Path, help="save the Release executable for repeated measurements")
parser.add_argument("--mode", choices=["single", "hits", "full", "churn", "mixed"], default="hits")
args = parser.parse_args()
with tempfile.TemporaryDirectory(prefix="emoji-file-resolver-") as temporary:
    package = Path(temporary)
    sources = package / "Sources"
    sources.mkdir()
    production = args.source.read_text()
    start = production.index("final class EmojiesFileResolver {")
    end = production.index("struct EmojiesInstalledPack {", start)
    (sources / "Resolver.swift").write_text("import Foundation\nimport SwiftSignalKit\n" + production[start:end])
    shutil.copyfile(lab / "main.swift", sources / "main.swift")
    signals = root / "submodules/telegram-ios/submodules/SSignalKit"
    (package / "Package.swift").write_text(
        '// swift-tools-version:5.9\nimport PackageDescription\n'
        'let package = Package(name: "EmojiFileResolver", platforms: [.macOS(.v10_13)], '
        'dependencies: [.package(path: ' + json.dumps(str(signals)) + ')], '
        'targets: [.executableTarget(name: "EmojiFileResolver", dependencies: '
        '[.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Sources")])\n'
    )
    command = ["swift", "build", "--package-path", temporary, "-c", "release", "-j", "3"]
    subprocess.run(command, check=True)
    products = subprocess.check_output(command + ["--show-bin-path"], text=True).strip()
    binary = Path(products) / "EmojiFileResolver"
    subprocess.run([binary, "verify"], check=True)
    if args.binary:
        shutil.copy2(binary, args.binary)
    else:
        subprocess.run([binary, args.mode], check=True)
