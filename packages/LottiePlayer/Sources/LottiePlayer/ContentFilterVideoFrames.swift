import Foundation
import LottieFrameStorage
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
