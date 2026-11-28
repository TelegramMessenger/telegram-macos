import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

root = Path(__file__).resolve().parents[3]
here = Path(__file__).resolve().parent
if len(sys.argv) != 2:
    raise SystemExit('usage: run.py OUTPUT_DIRECTORY')
output = Path(sys.argv[1]).resolve()
output.mkdir(parents=True, exist_ok=True)
spec = importlib.util.spec_from_file_location('docs_lab_prepare', root / 'tools/tests/docs-lab/prepare.py')
prepare = importlib.util.module_from_spec(spec)
spec.loader.exec_module(prepare)
prepare.prepare(output)
package = output / 'preview-package'
sources = package / 'Sources/DocsPreviewBenchmark'
sources.mkdir(parents=True, exist_ok=True)
shutil.copyfile(output / 'lab-package/Sources/DocsLab/Original.swift', sources / 'Original.swift')
shutil.copyfile(here / 'main.swift', sources / 'main.swift')
lab_source = (root / 'tools/tests/docs-lab/Sources/DocsLab/main.swift').read_text()
helpers = lab_source[lab_source.index('@available(macOS 12.0, *)\nfunc markdownSignature'):lab_source.index('struct PDFPixels:')]
(sources / 'PreviewParity.swift').write_text('import AppKit\nimport DocumentXPC\n' + helpers)

passport_source = prepare.source('packages/PassportUI/Sources/PassportUI/PassportController.swift')
assert 'let image = NSImage(contentsOfFile: path)' in passport_source
natural = """import AppKit
func originalNaturalFile(_ path: String) -> CGImage? {
    guard let image = NSImage(contentsOfFile: path) else { return nil }
    return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
}
"""
(sources / 'OriginalNatural.swift').write_text(natural)
(output / 'natural-baseline-provenance.json').write_text(json.dumps({
    'revision': prepare.REVISION,
    'source': 'packages/PassportUI/Sources/PassportUI/PassportController.swift',
    'source_sha256': hashlib.sha256(passport_source.encode()).hexdigest(),
    'generated_sha256': hashlib.sha256(natural.encode()).hexdigest(),
    'adaptation': 'Pinned selfie NSImage(contentsOfFile:path) followed by the CGImage rasterization performed for putToTemp; file reads are inside both timings. This local diagnostic cannot access the pasteboard in the tool sandbox. The signed lab retains the unchanged pasteboard baseline.'
}, indent=2) + '\n')
manifest = '''// swift-tools-version:5.5
import PackageDescription
let package = Package(
    name: "DocsPreviewBenchmark",
    platforms: [.macOS(.v10_15)],
    dependencies: [.package(path: DOCUMENT_PATH), .package(path: PHONE_PATH), .package(path: OCR_PATH), .package(path: MRZ_PATH)],
    targets: [.executableTarget(name: "DocsPreviewBenchmark", dependencies: [
        .product(name: "DocumentXPC", package: "DocumentXPC"),
        .product(name: "DocumentServer", package: "DocumentXPC"),
        .product(name: "libphonenumber", package: "libphonenumber"),
        .product(name: "OCR", package: "OCR"),
        .product(name: "TGPassportMRZ", package: "TGPassportMRZ")
    ])]
)
'''
for token, path in [('DOCUMENT_PATH', 'packages/DocumentXPC'), ('PHONE_PATH', 'submodules/telegram-ios/submodules/libphonenumber'), ('OCR_PATH', 'packages/OCR'), ('MRZ_PATH', 'packages/TGPassportMRZ')]:
    manifest = manifest.replace(token, json.dumps(str(root / path)))
(package / 'Package.swift').write_text(manifest)
environment = dict(os.environ)
environment['CLANG_MODULE_CACHE_PATH'] = str(output / 'clang-cache')
environment['SWIFT_MODULECACHE_PATH'] = str(output / 'swift-cache')
command = ['swift', 'build', '--package-path', str(package), '--scratch-path', str(output / 'build'), '--cache-path', str(output / 'cache'), '--config-path', str(output / 'config'), '--security-path', str(output / 'security'), '--disable-sandbox', '--build-system', 'native', '-debug-info-format', 'none', '--jobs', '4', '-c', 'release', '-Xswiftc', '-enable-testing', '-Xswiftc', '-O', '-Xswiftc', '-Xfrontend', '-Xswiftc', '-disable-reflection-metadata']
with (output / 'build.log').open('w') as log:
    subprocess.run(command, env=environment, stdout=log, stderr=subprocess.STDOUT, check=True)
binary_directory = subprocess.check_output(command + ['--show-bin-path'], env=environment, text=True).strip()
subprocess.run([str(Path(binary_directory) / 'DocsPreviewBenchmark'), str(output / 'results.json')], env=environment, check=True)
print('Evidence:', output)
