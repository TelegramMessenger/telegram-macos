from pathlib import Path
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
sources = root / 'packages/OnDeviceSpeech/Sources/OnDeviceSpeech'
with tempfile.TemporaryDirectory(prefix='on-device-speech-') as directory:
    directory = Path(directory)
    tests = directory / 'Tests'
    tests.mkdir()
    for name in ['SpeechModelPolicy.swift', 'SpeechRouting.swift']:
        shutil.copy(sources / name, tests / name)
    shutil.copy(Path(__file__).with_name('SpeechTests.swift'), tests / 'SpeechTests.swift')
    (directory / 'Package.swift').write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "OnDeviceSpeechLab", platforms: [.macOS(.v10_15)], targets: [.testTarget(name: "SpeechTests", path: "Tests")])\n')
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4']).returncode)
