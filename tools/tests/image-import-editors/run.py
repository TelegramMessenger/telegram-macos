from pathlib import Path
import json
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
rendering = (root / 'packages/StoriesUI/Sources/StoriesUI/StoryCreationRendering.swift').read_text()
start = rendering.index('    static func readPhoto(')
end = rendering.index('\n    static func photo(', start)
location = (root / 'packages/StoriesUI/Sources/StoriesUI/StoryCreationSourceLocation.swift').read_text()
fixture = Path(__file__).with_name('ImportTests.swift').read_text().replace('__READ_PHOTO__', rendering[start:end]).replace('__LOCATION__', location)
editor = (root / 'packages/AvatarEditorUI/Sources/AvatarEditorUI/EditImageModalController.swift').read_text()
start = editor.index('    private func paste()')
end = editor.index('    private func addPastedImages(', start)
paste = editor[start:end].replace('private func', 'func')
start = paste.index('        let decode = Signal<')
end = paste.index('        pasteDisposable.set(decode.start', start)
paste = paste[:start] + '        let decode = decoded.signal()\n' + paste[end:]
paste_fixture = Path(__file__).with_name('PasteTests.swift').read_text().replace('__PASTE__', paste)
media = (root / 'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FileImages.swift').read_text()
start = media.index('public func putToTemp(image:NSImage,')
end = media.find('\npublic func ', start + 1)
end = len(media) if end < 0 else end
encoding_fixture = Path(__file__).with_name('ClipboardEncodingTests.swift').read_text().replace('__ENCODER__', media[start:end])
editor_load = editor[editor.index('    public static func load('):editor.index('    public init?(', editor.index('    public static func load('))]
editor_load = editor_load.replace('isolatedImage(contentsOf: path)', 'isolatedImage(contentsOf: path, client: editorClient)').replace('isolatedEditorImage(contentsOf: path)', 'isolatedEditorImage(contentsOf: path, client: editorClient)')
preview = (root / 'packages/PreviewSenderUI/Sources/PreviewSenderUI/PreviewSenderLoomLibrary.swift').read_text()
start = preview.index('            let decoded: Signal<CGImage?, NoError>')
end = preview.index('            self.editorDisposable.set(decoded.start', start)
preview_decode = preview[start:end].replace('NSImage(isolatedContentsOf: data.originalUrl, preservingSourceColorSpace: true)?._cgImage', 'isolatedImageData(contentsOf: data.originalUrl).flatMap { isolatedCGImage(data: $0, client: editorClient, preservingSourceColorSpace: true) }').replace('isolatedEditorImage(contentsOf: data.originalUrl)', 'isolatedEditorImage(contentsOf: data.originalUrl, client: editorClient)')
editor_fixture = Path(__file__).with_name('EditorLoadTests.swift').read_text().replace('__EDITOR_LOAD__', editor_load).replace('__PREVIEW_DECODE__', preview_decode)
export = (root / 'packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageControls.swift').read_text()
export = export[export.index('    public static func generateNewUrl('):export.index('    public func renderAnimatedPhoto(')]
still_export = export.split('let image = ', 1)[1].split(' else {', 1)[0]
animated_export = export.split('let video = renderAnimatedPhoto(data: data) {\n', 1)[1].split('\n', 1)[0].strip()
for marker, expression in [('__STILL_EXPORT_IMAGE__', still_export), ('__ANIMATED_EXPORT_IMAGE__', animated_export)]:
    expression = expression.replace('NSImage(isolatedContentsOf: data.originalUrl, preservingSourceColorSpace: true)?.cgImage(forProposedRect: nil, context: nil, hints: nil)', 'isolatedImageData(contentsOf: data.originalUrl).flatMap { isolatedCGImage(data: $0, client: editorClient, preservingSourceColorSpace: true) }').replace('isolatedEditorImage(contentsOf: data.originalUrl)', 'isolatedEditorImage(contentsOf: data.originalUrl, client: editorClient)')
    editor_fixture = editor_fixture.replace(marker, expression)
local_import = (root / 'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/LocalImageImport.swift').read_text()
local_import = local_import[local_import.index('public func isolatedImageSignal'):]
local_import = local_import.replace('fallbackTypeIdentifier: typeIdentifier ?? (isTIFF ? "public.tiff" : nil))', 'fallbackTypeIdentifier: typeIdentifier ?? (isTIFF ? "public.tiff" : nil), client: clipboardClient)')
local_import = local_import.replace('isolatedImage(data: data)', 'isolatedImage(data: data, client: clipboardClient)').replace('isolatedImage(contentsOf: url)', 'isolatedImage(contentsOf: url, client: clipboardClient)')
parser = (root / 'packages/ChatUI/Sources/ChatUI/InputPasteboardParser.swift').read_text()
parser = parser[parser.index('    public class func getPasteboardUrls('):parser.rfind('\n}')].replace('NSPasteboard', 'TestClipboardPasteboard')
lifecycle = (root / 'packages/ImageDecodeXPC/Tests/ImageDecodeXPCTests/ImageDecodeClientLifecycleTests.swift').read_text()
lifecycle = lifecycle[lifecycle.index('private final class LifecycleService:'):lifecycle.index('final class ImageDecodeClientLifecycleTests:')]
clipboard_fixture = Path(__file__).with_name('ClipboardImportFailureTests.swift').read_text().replace('__LOCAL_IMPORT__', local_import).replace('__POISON_SERVICE__', lifecycle).replace('__PROCESS__', parser)
with tempfile.TemporaryDirectory(prefix='image-import-editors-') as directory:
    directory = Path(directory)
    (directory / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "ImageImportEditors", platforms: [.macOS(.v10_13)], dependencies: [.package(path: ''' + json.dumps(str(root / 'packages/ImageDecodeXPC')) + '''), .package(path: ''' + json.dumps(str(root / 'submodules/telegram-ios/submodules/SSignalKit')) + ''')], targets: [.testTarget(name: "ImageImportEditorsTests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit"), .product(name: "ImageDecodeXPC", package: "ImageDecodeXPC"), .product(name: "ImageDecodeServer", package: "ImageDecodeXPC")], path: "Tests")])
''')
    (directory / 'Tests').mkdir()
    (directory / 'Tests/ImportTests.swift').write_text(fixture)
    (directory / 'Tests/EditorLoadTests.swift').write_text(editor_fixture)
    (directory / 'Tests/PasteTests.swift').write_text(paste_fixture)
    (directory / 'Tests/ClipboardEncodingTests.swift').write_text(encoding_fixture)
    (directory / 'Tests/ClipboardImportFailureTests.swift').write_text(clipboard_fixture)
    environment = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(directory / 'module-cache'), SWIFTPM_MODULECACHE_OVERRIDE=str(directory / 'module-cache'))
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--build-system', 'native', '--jobs', '4', '--cache-path', str(directory / 'cache'), '-c', 'release'], env=environment).returncode)
