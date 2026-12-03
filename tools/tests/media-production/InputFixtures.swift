import Foundation
import CoreMedia
import SwiftSignalKit

final class MediaBoxFileReader {
    let contentSize: Int64
    private let file: FileHandle
    init?(path: String) {
        guard let file = FileHandle(forReadingAtPath: path), let size = try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int64 else { return nil }
        self.file = file
        self.contentSize = size
    }
    func read(_ buffer: UnsafeMutableRawPointer, count: Int, at offset: Int64) -> Int { pread(file.fileDescriptor, buffer, count, offset) }
}

enum MediaBoxContent {
    static func reader(path: String) -> MediaBoxFileReader? { MediaBoxFileReader(path: path) }
    static func isProtected(path: String) -> Bool { false }
}

struct MediaResourceId { let stringRepresentation: String }
struct MediaResource { let id: MediaResourceId; var size: Int64? = nil }
struct MediaResourceData { let storagePath: String; let complete: Bool }
struct MediaResourceReference { let resource: MediaResource }
enum MediaResourceUserLocation { case other }
enum MediaResourceUserContentType { case other }
enum MediaBoxFetchPriority { case elevated }
enum MediaResourceStatsCategory { case generic }
enum ResourceDataRangeMode { case complete, partial }

final class MediaBox {
    var requested: ((Range<Int64>, @escaping ((Data, Bool)) -> Void) -> Void)?
    var fetched: ((Range<Int64>) -> Void)?
    var fetchDisposed: (() -> Void)?
    var fetchedDisposable: ((Range<Int64>) -> Disposable)?
    var disposed: (() -> Void)?
    var kept: (() -> Void)?
    var released: (() -> Void)?
    func keepResource(id: MediaResourceId) -> Signal<Void, NoError> {
        Signal { _ in
            self.kept?()
            return ActionDisposable { self.released?() }
        }
    }
    func resourceData(_ resource: MediaResource) -> Signal<MediaResourceData, NoError> { .never() }
    func resourceData(_ resource: MediaResource, size: Int64, in range: Range<Int64>, mode: ResourceDataRangeMode, notifyAboutIncomplete: Bool = false) -> Signal<(Data, Bool), NoError> {
        Signal { subscriber in
            self.requested?(range, { subscriber.putNext($0) })
            return ActionDisposable { self.disposed?() }
        }
    }
}

final class Postbox {
    let mediaBox = MediaBox()
}

func fetchedMediaResource(mediaBox: MediaBox, userLocation: MediaResourceUserLocation, userContentType: MediaResourceUserContentType, reference: MediaResourceReference, range: (Range<Int64>, MediaBoxFetchPriority)? = nil, statsCategory: MediaResourceStatsCategory) -> Signal<Void, NoError> {
    Signal { _ in
        if let range, let disposable = mediaBox.fetchedDisposable?(range.0) { return disposable }
        if let range { mediaBox.fetched?(range.0) }
        return ActionDisposable { mediaBox.fetchDisposed?() }
    }
}

public enum MediaTrackFrameType { case video, audio }
public struct MediaTrackDecodableFrame {
    public let type: MediaTrackFrameType
    public let pts: CMTime
    public let duration: CMTime
}
