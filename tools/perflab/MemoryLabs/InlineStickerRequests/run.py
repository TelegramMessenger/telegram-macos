import argparse
import json
import shutil
import subprocess
import tempfile
from pathlib import Path

lab = Path(__file__).resolve().parent
root = lab.parents[3]
parser = argparse.ArgumentParser()
parser.add_argument("--binary", type=Path, help="save the Release executable for repeated measurements")
parser.add_argument("--check", action="store_true", help="require cleanup and check result sharing and retry")
parser.add_argument("--source", type=Path, default=root / "packages/InlineStickers/Sources/InlineStickers/InlineStickersContext.swift")
args = parser.parse_args()
with tempfile.TemporaryDirectory(prefix="inline-sticker-requests-") as workspace:
    package = Path(workspace)
    sources = package / "Sources"
    sources.mkdir()
    production = args.source
    source = production.read_text().replace("import Postbox\n", "").replace("import TelegramCore\n", "")
    (sources / production.name).write_text(source)
    shutil.copyfile(lab / "main.swift", sources / "main.swift")
    signals = root / "submodules/telegram-ios/submodules/SSignalKit"
    (package / "Package.swift").write_text(
        '// swift-tools-version:5.9\nimport PackageDescription\n'
        'let package = Package(name: "StickerRequests", platforms: [.macOS(.v10_13)], '
        'dependencies: [.package(path: ' + json.dumps(str(signals)) + ')], '
        'targets: [.executableTarget(name: "StickerRequests", dependencies: '
        '[.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Sources")])\n'
    )
    command = ["swift", "build", "--package-path", workspace, "-c", "release", "-j", "4"]
    subprocess.run(command, check=True)
    products = subprocess.check_output(command + ["--show-bin-path"], text=True).strip()
    binary = Path(products) / "StickerRequests"
    if args.binary:
        shutil.copy2(binary, args.binary)
    if args.check or not args.binary:
        subprocess.run([binary] + (["--check"] if args.check else []), check=True)
