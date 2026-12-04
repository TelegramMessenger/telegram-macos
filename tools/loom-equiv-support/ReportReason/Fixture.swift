import Cocoa
import LoomCore
import LoomUI

public enum ReportReason: String {
    case spam, fake, violence, porno, childAbuse, copyright, irrelevantLocation, personalDetails, illegalDrugs, custom
}

final class Window: NSWindow {}

protocol AccountContextProtocol: AnyObject {
    var window: Window? { get }
    func openDetails(_ id: String, _ comment: Value, _ complete: @escaping (Value) -> Void)
}

private final class Account: AccountContextProtocol {
    let window: Window? = nil
    let open: (String, Value, @escaping (Value) -> Void) -> Void

    init(open: @escaping (String, Value, @escaping (Value) -> Void) -> Void) {
        self.open = open
    }

    func openDetails(_ id: String, _ comment: Value, _ complete: @escaping (Value) -> Void) {
        open(id, comment, complete)
    }
}

struct LoomScreenController {
    let loomView: LoomView?

    static func owner(of view: NSView) -> Self? {
        (view as? LoomView).map { Self(loomView: $0) }
    }
}

struct ModalViewController {
    let show: () -> Void
}

enum LoomScreens {
    static func controller(
        _ id: String,
        context: any AccountContextProtocol,
        state: [String: Value] = [:],
        onResult: @escaping (Value) -> Void
    ) -> Any? {
        ModalViewController { context.openDetails(id, state["comment"] ?? .string(""), onResult) }
    }
}

func showModal(with controller: ModalViewController, for window: Window?) {
    controller.show()
}

public func reportReasonFixture(
    open: @escaping (String, Value, @escaping (Value) -> Void) -> Void,
    select: @escaping (String, String) -> Void
) -> LoomLibraries {
    ReportReasonLoomLibrary.make(context: Account(open: open)) { select($0.reason.rawValue, $0.comment) }
}
