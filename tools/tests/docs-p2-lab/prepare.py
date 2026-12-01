import hashlib
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[3]
LAB = Path(__file__).resolve().parent
REVISION = '8c4109ea0'


def historical(path):
    return subprocess.check_output(['git', 'show', REVISION + ':' + path], cwd=ROOT, text=True)


def prepare(output):
    package = output / 'package'
    shutil.copytree(LAB / 'Sources', package / 'Sources', dirs_exist_ok=True)
    dependencies = ', '.join('.package(path: ' + json.dumps(str(ROOT / 'packages' / name)) + ')' for name in ['DocumentXPC'])
    (package / 'Package.swift').write_text('// swift-tools-version:5.5\nimport PackageDescription\nlet package = Package(name: "DocsP2Lab", platforms: [.macOS(.v10_13)], dependencies: [' + dependencies + '], targets: [.target(name: "BaselineSvg", path: "Sources/BaselineSvg", publicHeadersPath: "PublicHeaders/Svg"), .executableTarget(name: "DocsP2Lab", dependencies: [.product(name: "DocumentXPC", package: "DocumentXPC"), "BaselineSvg"]), .executableTarget(name: "DocsP2Service", dependencies: [.product(name: "DocumentServer", package: "DocumentXPC")])])\n')
    git_svg_sources = subprocess.check_output(['git', 'ls-tree', '-r', '--name-only', REVISION, 'packages/Svg'], cwd=ROOT, text=True).splitlines()
    svg_hashes = {}
    for path in git_svg_sources:
        if path.endswith(('Package.swift', '.gitignore')):
            continue
        contents = subprocess.check_output(['git', 'show', REVISION + ':' + path], cwd=ROOT)
        destination = package / 'Sources/BaselineSvg' / Path(path).relative_to('packages/Svg')
        destination.parent.mkdir(parents=True, exist_ok=True)
        destination.write_bytes(contents)
        svg_hashes[path] = hashlib.sha256(contents).hexdigest()
    paste_path = 'packages/ChatUI/Sources/ChatUI/ChatInputView.swift'
    source = historical(paste_path)
    start = source.index('if let attributed = (try? NSAttributedString(data: data, options:')
    expression = source[start + len('if let attributed = '):source.index('  {', start)].strip()
    svg_path = 'packages/WebAppUI/Sources/WebAppUI/WebsiteController.swift'
    svg = historical(svg_path)
    svg_start = svg.index('            if let image = NSImage(data: data)')
    svg_end = svg.index('            return nil', svg_start)
    svg_body = svg[svg_start:svg_end].replace('url.lowercased().contains(".svg")', 'allowSVG').replace('System.backingScale', 'scale')
    svg_function = 'func originalFavicon(_ data: Data, size: CGSize, scale: CGFloat, allowSVG: Bool = true) -> NSImage? {\n' + svg_body + '    return nil\n}\n'
    assert 'if let image = NSImage(data: data)' in svg_function
    assert 'renderPreparedImage(preparedData, size, .clear, scale)' in svg_function
    markdown_path = 'packages/InstantPageUI/Sources/InstantPageUI/MarkdownInstantPage.swift'
    markdown = historical(markdown_path)
    assert 'NSAttributedString(markdown: Data(preparedSource.text.utf8), options: .init(), baseURL: documentURL.deletingLastPathComponent())' in markdown
    constants = markdown[markdown.index('private let markdownRawHTMLTagRegex'):markdown.index('private final class MarkdownConversionBudget')]
    types = markdown[markdown.index('private enum MarkdownFormulaMode'):markdown.index('private enum MarkdownInlineTextSegment')]
    functions = markdown[markdown.index('private func markdownPassesPreflight(data:'):markdown.index('public func markdownWebpage(context:')]
    preparation = 'import Foundation\n' + constants + types + functions + """
@available(macOS 12.0, *)
func originalPreparedMarkdown(_ data: Data) -> NSAttributedString? {
    guard markdownPassesPreflight(data: data, limits: markdownSafetyLimits), let source = markdownDecodedSourceText(data) else { return nil }
    let prepared = markdownPreparedSource(text: source, limits: markdownSafetyLimits)
    return originalMarkdown(Data(prepared.text.utf8))
}
"""
    (package / 'Sources/DocsP2Lab/OriginalPreparation.swift').write_text(preparation)
    original = 'import AppKit\nimport BaselineSvg\n\nfunc originalRich(_ data: Data) -> NSAttributedString? {\n    return ' + expression + '\n}\n\n@available(macOS 12.0, *)\nfunc originalMarkdown(_ data: Data) -> NSAttributedString? {\n    return try? NSAttributedString(markdown: data, options: .init(), baseURL: nil)\n}\n\n' + svg_function + '\nfunc originalSVG(_ data: Data, size: CGSize, scale: CGFloat) -> CGImage? {\n    return originalFavicon(data, size: size, scale: scale)?.cgImage(forProposedRect: nil, context: nil, hints: nil)\n}\n'
    (package / 'Sources/DocsP2Lab/Original.swift').write_text(original)
    provenance = {'revision': REVISION, 'resolved_revision': subprocess.check_output(['git', 'rev-parse', REVISION], cwd=ROOT, text=True).strip(), 'pinned_svg_sha256': svg_hashes, 'baseline_sha256': {path: hashlib.sha256(text.encode()).hexdigest() for path, text in [(paste_path, source), (svg_path, svg), (markdown_path, markdown)]}, 'generated_sha256': hashlib.sha256(original.encode()).hexdigest(), 'prepared_baseline_sha256': hashlib.sha256(preparation.encode()).hexdigest(), 'scope': 'Parser-boundary latency: unchanged native RTF/RTFD expression, native Markdown import and the unchanged WebsiteController favicon branch (NSImage first, pinned prepared-SVG fallback) including raster extraction. Baseline and isolated run in the same signed process with the same bytes. Resource reads, UI layout and image cache lookup are excluded on both sides. The markdown-prepared case includes pinned source preflight and formula preparation; markdown-document measures only native import. Semantic comparison occurs outside timing. Rich fixtures contain no attachments; attachment removal is separately covered by unit tests. No result caching. First pair recorded without explicit prewarm, then 30 alternating pairs. SIGABRT is sent only after the real service marks the payload busy; terminal replay and unrelated recovery are required.'}
    (output / 'baseline-provenance.json').write_text(json.dumps(provenance, indent=2) + '\n')
    app = output / 'DocsP2Lab.app'
    common = {'CFBundleVersion': '1', 'CFBundleShortVersionString': '1', 'CFBundleInfoDictionaryVersion': '6.0', 'LSMinimumSystemVersion': '10.13'}
    application = dict(common, CFBundleExecutable='DocsP2Lab', CFBundleIdentifier='org.telegram.docs-p2-lab', CFBundleName='DocsP2Lab', CFBundlePackageType='APPL', LSUIElement=True)
    service = plistlib.loads((ROOT / 'Telegram-Mac/DocumentService/Info.plist').read_bytes())
    substitutions = {'$(EXECUTABLE_NAME)': 'DocumentFastService', '$(PRODUCT_NAME)': 'DocumentFastService', '$(PRODUCT_BUNDLE_IDENTIFIER)': 'org.telegram.docs-p2-lab.DocumentFastService', '$(MACOSX_DEPLOYMENT_TARGET)': '10.13'}
    service = {key: substitutions.get(value, value) if isinstance(value, str) else value for key, value in service.items()}
    for path, value in [(app / 'Contents/Info.plist', application), (app / 'Contents/XPCServices/DocumentFastService.xpc/Contents/Info.plist', service)]:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(plistlib.dumps(value))


if __name__ == '__main__':
    if len(sys.argv) != 2:
        raise SystemExit('Usage: prepare.py OUTPUT_DIRECTORY')
    prepare(Path(sys.argv[1]).resolve())
