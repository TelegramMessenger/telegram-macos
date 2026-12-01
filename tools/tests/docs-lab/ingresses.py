from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[3]


def deferred_source(path):
    return subprocess.check_output(['git', 'show', 'ec3719164:' + path], cwd=ROOT, text=True)


def extract(text, start, end):
    return text[text.index(start):text.index(end, text.index(start))]


def sources():
    paths = ['TelegramShare/SESelectController.swift', 'packages/SettingsUI/Sources/SettingsUI/AccountViewController.swift', 'packages/TelegramTheme/Sources/TelegramTheme/MimeTypes.swift', 'Resources/data/mime-types.txt']
    originals = {path: subprocess.check_output(['git', 'show', '8c4109ea0:' + path], cwd=ROOT, text=True) for path in paths}
    share_path, settings_path, mime_path, mime_data_path = paths
    share_start, share_end = '    private func prepareMedia(', '    private func sendMedia('
    original_share = extract(originals[share_path], share_start, share_end).replace('private func prepareMedia(', 'func originalShareMedia(')
    current_share = extract(deferred_source(share_path), share_start, share_end).replace('private func prepareMedia(', 'func currentShareMedia(')
    original_settings = originals[settings_path]
    assert 'MediaBoxContent.read(path: iconPath).flatMap({ NSImage(data: $0) })' in original_settings
    assert original_settings.count('NSImage(data: $0)') == 2
    settings_helper = deferred_source('packages/SettingsUI/Sources/SettingsUI/SettingsBotIcon.swift')
    mime = extract(originals[mime_path], 'public func MIMEType(', 'public func fileExt(')
    mime = mime.replace('path.isDirectory', 'false').replace('path.nsstring', '(path as NSString)')
    mime_entries = dict(line.split(':') for line in originals[mime_data_path].splitlines() if len(line.split(':')) == 2)
    import json
    mime_map = ', '.join(json.dumps(key) + ': ' + json.dumps(value) for key, value in mime_entries.items())
    shared = '''import Cocoa
import CoreServices
import SwiftSignalKit

enum LabFileAttribute: Equatable { case FileName(fileName: String) }
enum StandaloneMedia: Equatable {
    case image(Data)
    case file(data: Data, mimeType: String, attributes: [LabFileAttribute])
}
private let queue = Queue(name: "docs-lab-share")
extension CGImage {
    var backingSize: NSSize { NSSize(width: CGFloat(width) / 2, height: CGFloat(height) / 2) }
}
'''
    shared += 'private let extensionstore: [String: String] = [' + mime_map + ']\n' + mime
    share = shared + original_share + current_share
    share = share.replace('path.path.nsstring', '(path.path as NSString)')
    settings = settings_helper + '''
func originalSettingsBotIcon(_ data: Data) -> CGImage? {
    guard NSImage(data: data) != nil else { return nil }
    return NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
}
'''
    audio_path = 'packages/AudioPlayerCore/Sources/AudioPlayerCore/AudioPlayerController.swift'
    dock_path = 'packages/SettingsUI/Sources/SettingsUI/Dock.swift'
    dock_row_path = 'packages/SettingsUI/Sources/SettingsUI/DockIconRowItem.swift'
    for path in [audio_path, dock_path, dock_row_path]:
        originals[path] = subprocess.check_output(['git', 'show', '8c4109ea0:' + path], cwd=ROOT, text=True)
    assert 'let image = data.read().flatMap { NSImage(data: $0) }' in originals[audio_path]
    assert 'MediaBoxContent.read(path: path).flatMap({ NSImage(data: $0) }), customIcon.isValid' in originals[dock_path]
    artwork = deferred_source('packages/AudioPlayerCore/Sources/AudioPlayerCore/AudioPlayerArtwork.swift').replace('import Postbox\n', '')
    artwork += '''
enum MediaBoxContent {
    final class Reader {
        let path: String
        let contentSize: Int64
        init?(path: String) {
            guard let size = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.fileSizeKey]).fileSize else { return nil }
            self.path = path
            self.contentSize = Int64(size)
        }
        func readAll() -> Data? { try? Data(contentsOf: URL(fileURLWithPath: path)) }
    }
    static func reader(path: String) -> Reader? { Reader(path: path) }
    static func read(path: String) -> Data? { reader(path: path)?.readAll() }
}
func originalAudioArtwork(path: String) -> NSImage? {
    MediaBoxContent.read(path: path).flatMap { NSImage(data: $0) }
}
'''
    dock = deferred_source('packages/SettingsUI/Sources/SettingsUI/DockIconImage.swift').replace('import Postbox\n', '')
    dock += extract(originals[dock_row_path], 'private func createNSImage(', 'public final class DockIconRowItem')
    dock += '''
func originalDockIcon(path: String, size: NSSize?) -> NSImage? {
    let data = MediaBoxContent.read(path: path)
    if let size { return createNSImage(fromIcnsData: data, withSize: size) }
    guard let image = data.flatMap({ NSImage(data: $0) }), image.isValid else { return nil }
    return image
}
'''
    photo_path = 'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchCachedRepresentations.swift'
    originals[photo_path] = subprocess.check_output(['git', 'show', '8c4109ea0:' + photo_path], cwd=ROOT, text=True)
    photo_start, photo_end = 'private func fetchCachedScaledImageRepresentation(', 'private func fetchCachedVideoFirstFrameRepresentation('
    original_photo = extract(originals[photo_path], photo_start, photo_end).replace('private func fetchCachedScaledImageRepresentation(', 'private func originalScaledPhotoRepresentation(')
    current_photo = extract((ROOT / photo_path).read_text(), 'private func cachedScaledPhotoImage(', photo_end).replace('private func fetchCachedScaledImageRepresentation(account: Account,', 'private func currentScaledPhotoRepresentation(account: Account, client: DocumentClient,')
    current_photo = current_photo.replace('cachedScaledPhotoImage(_ data: Data,', 'cachedScaledPhotoImage(_ data: Data, client: DocumentClient,').replace('cachedScaledPhotoImage(data, isLocal:', 'cachedScaledPhotoImage(data, client: client, isLocal:').replace('DocumentClient.shared', 'client')
    assert 'NSImage(data: data)' in original_photo
    assert 'DocumentReceivedMedia.requiresPDFService' in current_photo and 'renderReceivedPDFPreview(data: data)' in current_photo
    photo = '''import AppKit
import ImageIO
import CoreServices
import DocumentXPC
import SwiftSignalKit

private class MediaResource {}
private final class LocalFileMediaResource: MediaResource {}
private final class LocalFileReferenceMediaResource: MediaResource {}
private struct CachedScaledImageRepresentation { let size: CGSize }
private enum CachedMediaResourceRepresentationResult { case temporaryPath(String) }
private struct MediaResourceData {
    let path: String
    func read() -> Data? { MediaBoxContent.read(path: path) }
}
private final class MediaBox {
    let path: String
    init(_ path: String) { self.path = path }
    func resourceData(_ resource: MediaResource) -> Signal<MediaResourceData, NoError> { .single(MediaResourceData(path: path)) }
}
private final class Postbox {
    let mediaBox: MediaBox
    init(_ path: String) { mediaBox = MediaBox(path) }
}
private final class Account {
    let postbox: Postbox
    init(_ path: String) { postbox = Postbox(path) }
}
private let cacheThreadPool = ThreadPool(threadCount: 1, threadPriority: 0.1)
private func generateImage(_ size: CGSize, contextGenerator: (CGSize, CGContext) -> Void) -> CGImage? {
    let width = Int(max(size.width, 1) * 2)
    let height = Int(max(size.height, 1) * 2)
    let bytesPerRow = (width * 4 + 31) & ~0x1F
    let count = bytesPerRow * height
    guard let storage = malloc(count) else { return nil }
    let info = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
    guard let context = CGContext(data: storage, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info.rawValue, releaseCallback: nil, releaseInfo: nil) else { free(storage); return nil }
    context.scaleBy(x: 2, y: 2)
    contextGenerator(size, context)
    guard let provider = CGDataProvider(dataInfo: storage, data: storage, size: count, releaseData: { memory, _, _ in free(memory) }) else { free(storage); return nil }
    return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow, space: context.colorSpace!, bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
}
'''
    photo += original_photo + current_photo + '''
func scaledPhotoCache(path: String, client: DocumentClient?) -> Signal<String?, NoError> {
    let account = Account(path)
    let representation = CachedScaledImageRepresentation(size: CGSize(width: 160, height: 160))
    let signal = client.map { currentScaledPhotoRepresentation(account: account, client: $0, resource: MediaResource(), representation: representation) } ?? originalScaledPhotoRepresentation(account: account, resource: MediaResource(), representation: representation)
    return signal |> map { result in
        switch result { case let .temporaryPath(path): return path }
    }
}
'''
    return {'ShareMedia.swift': share, 'SettingsBot.swift': settings, 'Artwork.swift': artwork, 'DockIcon.swift': dock, 'ScaledPhoto.swift': photo}, originals
