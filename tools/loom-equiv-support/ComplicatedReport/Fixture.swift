import Cocoa
import LoomCore
import SwiftSignalKit

protocol AccountContextProtocol: AnyObject {
    func screen(for origin: NSView) -> FixtureScreen?
}

private final class Account: AccountContextProtocol {
    private lazy var screen = FixtureScreen(account: self)

    func screen(for origin: NSView) -> FixtureScreen? { screen }
}

final class FixtureModal {}

final class FixtureWindow {
    let modal = FixtureModal()
}

final class FixtureScreen {
    weak var account: (any AccountContextProtocol)?
    let window: FixtureWindow? = FixtureWindow()
    var hostModal: FixtureModal? { window?.modal }

    init(account: any AccountContextProtocol) { self.account = account }
}

func activeModalControllers(for window: FixtureWindow) -> [FixtureModal] { [window.modal] }

public func complicatedReportPage(_ page: ComplicatedReport) -> Value {
    ReportLoomLibrary.encodePage(page)
}

public enum ReportFixtureReply {
    case pending
    case empty
    case result(ComplicatedReport?)
}

public func complicatedReportFixture(_ reply: ReportFixtureReply, request: @escaping (ComplicatedReport.Report) -> Void) -> LoomLibraries {
    let account = Account()
    return ReportLoomLibrary.make(context: account) { option in
        withExtendedLifetime(account) { request(option) }
        switch reply {
        case .pending: return .never()
        case .empty: return .complete()
        case let .result(page): return .single(page)
        }
    }
}
