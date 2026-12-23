public typealias PlatformVideoTransfer = (_ source: AnyObject, _ destination: AnyObject) -> Bool

public enum PlatformVideoFilter {
    case copyBGRA, convertToBGRA, chroma8, chroma10

    public enum Format { case bgra, biplanar8, biplanar10, other }

    public init?(format: Format, tinted: Bool, hdr: @autoclosure () -> Bool) {
        switch format {
        case .biplanar8 where !tinted: self = .chroma8
        case .biplanar10 where !tinted: self = .chroma10
        case .biplanar10: return nil
        default:
            guard !hdr() else { return nil }
            self = format == .bgra ? .copyBGRA : .convertToBGRA
        }
    }
}

public protocol PlatformVideoFramePool: AnyObject {
    func filtered(_ source: AnyObject, tinted: Bool, neutral: Bool, process: (PlatformVideoFilter, AnyObject) -> Bool) -> AnyObject?
    func mapChroma16(from source: AnyObject, to target: AnyObject, table: [UInt16]) -> Bool
}
