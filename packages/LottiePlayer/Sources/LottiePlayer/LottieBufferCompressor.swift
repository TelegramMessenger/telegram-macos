import Foundation
import LottieFrameStorage
import Postbox
import SwiftSignalKit
import FoundationUtils
import ApiCredentials

private enum WriteResult {
    case success
    case failed
}

private var sharedData:Atomic<[LottieAnimationEntryKey:Weak<LottieData>]> = Atomic(value: [:])

private let version = 73

final class LottieData {
    fileprivate var map = LottieFrameIndex()
    fileprivate let bufferSize: Int
    
    private let mapPath: String
    private let dataPath: String
    var isFinished: Bool = false {
        didSet {
            assert(queue.isCurrent())
            _ = finishedFlag.swap(isFinished)
            map.isComplete = isFinished
            self.save()
        }
    }
    fileprivate let finishedFlag: Atomic<Bool> = Atomic(value: false)
    
    private var readBuffer: [UInt8] = []
    
    private var reader: MediaBoxFileReader?
    private var writer: MediaBoxAppendWriter?
    private var isDirty: Bool = false
    private let key: LottieAnimationEntryKey
    fileprivate let queue: Queue
    
    fileprivate func hasAlreadyFrame(_ frame: Int) -> Bool {
        assert(queue.isCurrent())
        return map.dest[frame] != nil
    }

    fileprivate func readCompressedFrame(frame: Int) -> (bytes: [UInt8], count: Int)? {
        assert(queue.isCurrent())
        writer = nil
        guard isFinished, let dest = map.dest[frame] else { return nil }
        if reader == nil { reader = MediaBoxContent.reader(path: dataPath) }
        guard let reader else {
            map.dest.removeAll()
            isDirty = true
            return nil
        }
        guard dest.length > 0, dest.length <= bufferSize else {
            forgetFrame(frame)
            return nil
        }
        if readBuffer.count < dest.length {
            readBuffer = [UInt8](repeating: 0, count: dest.length)
        }
        guard reader.read(&readBuffer, count: dest.length, at: Int64(dest.offset)) == dest.length else {
            forgetFrame(frame)
            return nil
        }
        return (readBuffer, dest.length)
    }

    fileprivate func forgetFrame(_ frame: Int) {
        assert(queue.isCurrent())
        if self.map.dest.removeValue(forKey: frame) != nil {
            self.isDirty = true
        }
    }

    private func save() {
        queue.sync {
            self.isDirty = false
            let data = try? PropertyListEncoder().encode(self.map)
            if let data = data {
                MediaBoxContent.write(NSKeyedArchiver.archivedData(withRootObject: data), to: self.mapPath)
            }
        }
    }
    
    deinit {
        if isDirty {
            save()
        }
        _ = sharedData.modify { value in
            var value = value
            if value[self.key]?.value == nil {
                value.removeValue(forKey: self.key)
            }
            return value
        }
    }
    
    fileprivate func writeFrame(frame: Int, data:Data) -> WriteResult {
        self.reader = nil
        assert(queue.isCurrent())
        if map.dest[frame] == nil {
            let dataWriter: MediaBoxAppendWriter?
            if let writer = self.writer {
                dataWriter = writer
            } else {
                dataWriter = MediaBoxAppendWriter.open(path: self.dataPath)
                self.writer = dataWriter
            }
            
            guard let dataWriter, let position = dataWriter.append(data), let offset = Int(exactly: position), offset >= 0 else {
                return .failed
            }
            map.record(frame, offset: offset, length: data.count, finished: isFinished)
            self.isDirty = true
        }

        return .success
    }
    
    
    fileprivate static var directory: String {
        let path = defaultDirectory
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: nil)
        return path
    }

    fileprivate static var movedLegacyDirectory = false

    fileprivate static let defaultDirectory: String = {
        let container = ApiEnvironment.containerURL!.path
        let path = container + "/lottie-animations"
        let legacy = container + "/trlottie-animations"
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: legacy) {
            if !fileManager.fileExists(atPath: path), (try? fileManager.moveItem(atPath: legacy, toPath: path)) != nil {
                movedLegacyDirectory = true
            } else {
                DispatchQueue.global(qos: .utility).async {
                    try? FileManager.default.removeItem(atPath: legacy)
                }
            }
        }
        return path + "/"
    }()
    
    
    init(_ animation: LottieAnimation, bufferSize: Int, queue: Queue, directory: String?) {
        self.queue = queue
        let path = (directory ?? LottieData.directory) + animation.cacheKey + "-v\(version)-lz4-bs\(bufferSize)-lt\(animation.liveTime)"
        self.mapPath = path + "-map"
        self.dataPath = path + "-data"
        self.key = animation.key
        self.bufferSize = bufferSize

        let files = FileManager.default
        if files.isReadableFile(atPath: mapPath), let archive = MediaBoxContent.read(path: mapPath), !archive.isEmpty,
           let data = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSData.self, from: archive),
           let index = LottieFrameIndex.decode(data as Data, frameSize: bufferSize) {
            map = index
            isFinished = index.isComplete
            _ = finishedFlag.swap(isFinished)
        }

        for path in [mapPath, dataPath] {
            if !files.fileExists(atPath: path) {
                files.createFile(atPath: path, contents: nil)
            }
            try? files.setAttributes([.modificationDate: Date()], ofItemAtPath: path)
        }
    }

    func initialize(fps: Int32, startFrame: Int32, endFrame: Int32) {
        self.map.fps = fps
        self.map.startFrame = startFrame
        self.map.endFrame = endFrame
        self.isDirty = true
    }
    
}

private let cacheCleanerQueue = Queue(name: "Lottie Cache Cleaner Queue", qos: DispatchQoS.default)


enum LottieCachedFrame {
    case decoded([UInt8])
    case sameAsPrevious
}

final class LottieFileSupplyment {
    fileprivate let bufferSize: Int
    fileprivate let data:LottieData
    fileprivate let queue: Queue
    private let comparesFrames: Bool
    private var lastCompressed: [UInt8] = []
    private var lastCompressedLength: Int = 0
    private var lastCompressedFrame: Int?
    
    init(_ animation:LottieAnimation, bufferSize: Int, queue: Queue, comparesFrames: Bool = true, directory: String? = nil) {
        self.comparesFrames = comparesFrames
        let key = animation.key
        let data: LottieData
        if let cached = sharedData.with({ $0[key]?.value }) {
            data = cached
        } else {
            let created = LottieData(animation, bufferSize: bufferSize, queue: queue, directory: directory)
            var registered: LottieData = created
            _ = sharedData.modify { value in
                var value = value
                if let existing = value[key]?.value {
                    registered = existing
                } else {
                    value[key] = Weak(created)
                }
                return value
            }
            data = registered
        }
        self.data = data
        self.queue = data.queue
        self.bufferSize = bufferSize
    }
    
    func initialize(fps: Int32, startFrame: Int32, endFrame: Int32) {
        queue.sync {
            self.data.initialize(fps: fps, startFrame: startFrame, endFrame: endFrame)
        }

    }
    
    var fps: Int32 {
        var fps: Int32 = 0
        queue.sync {
            fps = self.data.map.fps
        }
        return fps
    }
    var endFrame: Int32 {
        var endFrame: Int32 = 0
        queue.sync {
            endFrame = self.data.map.endFrame
        }
        return endFrame
    }
    var startFrame: Int32 {
        var startFrame: Int32 = 0
        queue.sync {
            startFrame = self.data.map.startFrame
        }
        return startFrame
    }

    func markFinished() {
        _ = self.data.finishedFlag.swap(true)
        queue.async {
            if !self.data.isFinished {
                self.data.isFinished = true
            }
        }
    }
    var isFinished: Bool {
        return self.data.finishedFlag.with { $0 }
    }

    func addFrame(pixels: [UInt8], frame: Int32) {
        queue.async {
            guard !self.data.hasAlreadyFrame(Int(frame)), pixels.count >= self.bufferSize else {
                return
            }
            let pool = LottieFrameBufferPool.shared
            guard var destination = pool.take(self.bufferSize) else {
                return
            }
            let stored = LottieFrameCodec.encode(pixels, frameSize: self.bufferSize, into: &destination)
            pool.give(destination, size: self.bufferSize)
            if let stored {
                let _ = self.data.writeFrame(frame: Int(frame), data: stored)
            }
        }
    }

    func readFrame(frame: Int) -> [UInt8]? {
        switch self.readFrame(frame: frame, previousFrame: nil) {
        case let .decoded(pixels):
            return pixels
        case .sameAsPrevious, .none:
            return nil
        }
    }

    private func rememberCompressed(_ compressed: (bytes: [UInt8], count: Int), frame: Int) {
        self.lastCompressedLength = compressed.count
        guard self.comparesFrames else {
            self.lastCompressedFrame = nil
            return
        }
        if self.lastCompressed.count < max(compressed.count, 1) {
            self.lastCompressed = [UInt8](repeating: 0, count: max(compressed.count, 1))
        }
        self.lastCompressed.replaceSubrange(0 ..< compressed.count, with: compressed.bytes[0 ..< compressed.count])
        self.lastCompressedFrame = frame
    }

    private func matchesLastCompressed(_ compressed: (bytes: [UInt8], count: Int), previousFrame: Int?) -> Bool {
        guard self.comparesFrames, let previousFrame, previousFrame == self.lastCompressedFrame, compressed.count == self.lastCompressedLength else {
            return false
        }
        return compressed.bytes[0 ..< compressed.count] == self.lastCompressed[0 ..< compressed.count]
    }

    func readFrame(frame: Int, previousFrame: Int?) -> LottieCachedFrame? {
        if !self.data.finishedFlag.with({ $0 }) {
            return nil
        }
        var rendered: LottieCachedFrame? = nil
        queue.sync {
            guard self.data.isFinished else {
                return
            }
            guard let compressed = self.data.readCompressedFrame(frame: frame) else {
                self.lastCompressedFrame = nil
                return
            }
            let isSameAsPrevious = self.matchesLastCompressed(compressed, previousFrame: previousFrame)
            self.rememberCompressed(compressed, frame: frame)
            if isSameAsPrevious {
                rendered = .sameAsPrevious
                return
            }
            let pool = LottieFrameBufferPool.shared
            guard var pixels = pool.take(bufferSize) else {
                self.lastCompressedFrame = nil
                return
            }
            let decoded = LottieFrameCodec.decode(compressed.bytes, count: compressed.count, frameSize: bufferSize, into: &pixels)
            guard decoded else {
                pool.give(pixels, size: bufferSize)
                self.lastCompressedFrame = nil
                self.data.forgetFrame(frame)
                return
            }
            rendered = .decoded(pixels)
        }
        return rendered
    }
}




private final class CacheRemovable {
    init() {
       
    }
    
    fileprivate func start() {
        let signal = Signal<Void, NoError>.single(Void()) |> deliverOn(cacheCleanerQueue) |> then (Signal<Void, NoError>.single(Void()) |> delay(30 * 60, queue: cacheCleanerQueue) |> restart)
        
        
        _ = signal.start(next: {
            self.clean()
        })
    }
    
    private func clean() {
        
        let fileURLs = try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: LottieData.directory), includingPropertiesForKeys: nil, options: .skipsHiddenFiles )
        if let fileURLs = fileURLs {
            for url in fileURLs {
                let path = url.path
                let name = path.nsstring.lastPathComponent
                if !name.contains("-v\(version)-") {
                    try? FileManager.default.removeItem(at: url)
                    continue
                }
                if let index = name.range(of: "-lt", options: .backwards) {
                    let tail = String(name[index.upperBound...])
                    if let until = tail.range(of: "-") {
                        if let liveTime = TimeInterval(tail[..<until.lowerBound]) {
                            if let createdAt = FileManager.default.modificationDateForFileAtPath(path: path), createdAt.timeIntervalSince1970 + liveTime < Date().timeIntervalSince1970 {
                                try? FileManager.default.removeItem(at: url)
                            }
                            continue
                        }
                    }
                }
                try? FileManager.default.removeItem(at: url)
            }
        }
        
        
    }
    
}
private let cleaner = CacheRemovable()

public func startLottieCacheCleaner() {
    cleaner.start()
}

@discardableResult
public func prepareLottieFrameCacheDirectory() -> Bool {
    try? FileManager.default.createDirectory(atPath: LottieData.defaultDirectory, withIntermediateDirectories: true, attributes: nil)
    return LottieData.movedLegacyDirectory
}
