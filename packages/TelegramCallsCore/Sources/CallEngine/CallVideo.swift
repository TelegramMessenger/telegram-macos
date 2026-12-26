import CallParts
import CCallEngine
import Foundation

public typealias CallPicture = CallParts.CallPicture

public final class CallVideo {
    private let id: CallEngineID

    init?(source: CallEngineID, endpoint: String = "", show: @escaping (CallPicture) -> Void) {
        let wakes = CallWakes.shared
        id = call_engine_video(source, endpoint)
        guard id != 0 else { return nil }
        wakes.start({ [id] in
            while let picture = Self.next(id) { show(picture) }
        }, for: id)
    }

    deinit { close() }

    public func close() {
        CallWakes.shared.set(nil, for: id)
        call_engine_close(id)
    }

    private static func next(_ id: CallEngineID) -> CallPicture? {
        var info = CallEngineFrameInfo()
        while call_engine_next_frame(id, &info) {
            guard let pixels = pixels(id, info) else { continue }
            return CallPicture(pixels: pixels, turns: Int(info.turns), deviceTurns: info.deviceTurns < 0 ? nil : Int(info.deviceTurns),
                               isMirroredHorizontally: info.isMirroredHorizontally, isMirroredVertically: info.isMirroredVertically)
        }
        return nil
    }

    private static func pixels(_ id: CallEngineID, _ info: CallEngineFrameInfo) -> CallPicture.Pixels? {
        #if canImport(Darwin)
        if info.isNative { return call_engine_pixels(id).map { .native($0) } }
        #endif
        let width = Int(info.width), height = Int(info.height)
        let strides = [Int(info.strideY), Int(info.strideU), Int(info.strideV)]
        let planes = strides.indices.compactMap { plane(id, $0, count: strides[$0] * ($0 == 0 ? height : (height + 1) / 2)) }
        guard planes.count == 3 else { return nil }
        return .planes(.init(width: width, height: height, y: planes[0], strideY: strides[0], u: planes[1], strideU: strides[1], v: planes[2], strideV: strides[2]))
    }

    private static func plane(_ id: CallEngineID, _ index: Int, count: Int) -> Data? {
        #if canImport(Darwin)
        return call_engine_plane(id, Int32(index)) as Data?
        #else
        var bytes = [UInt8](repeating: 0, count: count)
        return call_engine_copy_plane(id, Int32(index), &bytes, count) == count ? Data(bytes) : nil
        #endif
    }
}

public final class CallCamera {
    let id: CallEngineID
    private var hasFailed = false
    public var onFailure: (() -> Void)? { didSet { if hasFailed { DispatchQueue.main.async { [weak self] in self?.onFailure?() } } } }
    public var onPause: ((Bool) -> Void)?

    public init(_ device: String = "") {
        let wakes = CallWakes.shared
        id = call_engine_capturer(Self.engineName(device))
        wakes.start({ [weak self] in DispatchQueue.main.async { self?.readEvents() } }, for: id)
    }

    deinit {
        CallWakes.shared.set(nil, for: id)
        call_engine_close(id)
    }

    private func readEvents() {
        var event = CallEngineEvent()
        while call_engine_next_event(id, &event) {
            if event.kind == .captureFailed {
                hasFailed = true
                onFailure?()
            }
            if event.kind == .capturePaused { onPause?(event.flag) }
        }
    }

    public func switchDevice(_ device: String) {
        hasFailed = false
        call_engine_switch_camera(id, Self.engineName(device))
    }
    public func video(_ show: @escaping (CallPicture) -> Void) -> CallVideo? { CallVideo(source: id, show: show) }

    private static func engineName(_ device: String) -> String {
        #if os(macOS)
        return device + ":landscape"
        #else
        return device
        #endif
    }
}
