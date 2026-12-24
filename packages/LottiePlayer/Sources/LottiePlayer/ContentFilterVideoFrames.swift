import Foundation
import LottieFrameStorage
import MediaDecodeXPC
import PlatformServices
import ColorPalette

public final class ContentFilterVideoFrames {
    private let lock = NSLock()
    private weak var platform: PlatformServicing?
    private var pool: PlatformVideoFramePool?
    private var transfer: PlatformVideoTransfer?
    private var chromaTable: (saturation: Double, table: [UInt8])?
    private var wideChroma: LottieChroma?

    public init() {}

    typealias Plane = MediaPlaneBuffer

    func filtered(_ source: Plane, filter: ContentFilter) -> Plane? {
        guard !filter.isIdentity else { return nil }
        let format: PlatformVideoFilter.Format
        switch source.format {
        case .videoRange, .fullRange: format = .biplanar8
        case .videoRangeAlpha: format = .other
        case .bgra: format = .bgra
        }
        let color = source.color
        guard let operation = PlatformVideoFilter(format: format, tinted: filter.tint != nil, hdr: color.transfer == 3 || color.transfer == 4) else { return nil }
        let width = source.width, height = source.height
        let result: Plane?
        switch operation {
        case .chroma8:
            let table = lock.withLock {
                if chromaTable?.saturation != filter.saturation {
                    chromaTable = (filter.saturation, LottieChroma.byteTable(saturation: filter.saturation))
                }
                return chromaTable?.table
            }
            guard let table else { return nil }
            var bytes = source.bytes
            for index in width * height ..< bytes.count {
                bytes[index] = table[Int(bytes[index])]
            }
            result = Plane(format: source.format, width: width, height: height, bytes: bytes)
        case .copyBGRA, .convertToBGRA:
            var bytes = source.bgra()
            filter.applyBGRA(&bytes, width: width, height: height, bytesPerRow: width * 4)
            result = Plane(format: .bgra, width: width, height: height, bytes: bytes)
        case .chroma10:
            return nil
        }
        result?.color = color
        return result
    }

    public func filtered<Frame: AnyObject>(_ source: Frame, filter: ContentFilter) -> Frame? {
        guard !filter.isIdentity else { return nil }
        lock.lock()
        defer { lock.unlock() }
        let current = Platform.current
        if platform !== current {
            platform = current
            transfer = nil
            pool = current.makeVideoFramePool()
        }
        guard let pool else { return nil }
        return pool.filtered(source, tinted: filter.tint != nil, neutral: filter.saturation == 0) { operation, target in
            switch operation {
            case .chroma8:
                if chromaTable?.saturation != filter.saturation {
                    chromaTable = (filter.saturation, LottieChroma.byteTable(saturation: filter.saturation))
                }
                guard let chromaTable else { return false }
                return current.mapChroma8(from: source, to: target, table: chromaTable.table)
            case .chroma10:
                if wideChroma?.saturation != filter.saturation { wideChroma = LottieChroma(saturation: filter.saturation) }
                guard let wideChroma else { return false }
                return pool.mapChroma16(from: source, to: target, table: wideChroma.samples)
            case .convertToBGRA:
                if transfer == nil { transfer = current.makeVideoTransfer() }
                guard let transfer, transfer(source, target) else { return false }
                return filter.apply(toNative: target)
            case .copyBGRA:
                return filter.apply(toNative: target)
            }
        } as? Frame
    }
}
