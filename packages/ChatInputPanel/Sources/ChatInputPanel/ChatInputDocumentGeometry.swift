import LoomUI; import FoundationUtils
import LoomCore

public struct ChatInputDocumentMotion: Equatable {
    public var duration: Double
    public var curve: String

    public var isAnimated: Bool { duration > 0 }

    public static let immediate = ChatInputDocumentMotion(duration: 0, curve: "easeOut")
    static let popup = ChatInputDocumentMotion(duration: 0.4, curve: "spring")
    static let fieldSpring = ChatInputDocumentMotion(duration: 0.5, curve: "cubic-bezier(0.35, 1.35, 0.5, 1)")

    public init(duration: Double, curve: String) {
        self.duration = duration
        self.curve = curve
    }

    public init(_ transition: ContainedViewLayoutTransition) {
        switch transition {
        case .immediate: self = .immediate
        case let .animated(duration, curve):
            self.init(duration: duration, curve: curve == .spring ? "cubic-bezier(0.5, 1.133333, 1, 1)" : curve.loomMotionCurve)
        }
    }

    var record: Value { ["duration": .double(duration), "curve": .string(curve)] }
}
