import Cocoa
import LoomCore
import SwiftSignalKit

public enum IntroPeer {
    case loading
    case nonUser
    case user(String?)
}

public func phoneNumberIntroFixture(peer: IntroPeer, showsPhone: Bool, showsSticker: Bool, stickerAvailable: Bool,
                                    observeTitle: @escaping (String?) -> Void) -> LoomLibraries {
    let screen = LoomScreenController()
    LoomScreenController.fixture = screen
    LocalAnimatedSticker.change_sim = LocalAnimatedSticker(data: stickerAvailable ? Data() : nil)
    let account = FixtureAccount(postbox: FixturePostbox(peer: peer))
    let libraries = PhoneNumberIntroLoomLibrary.make(context: FixtureContext(account: account),
                                                     showsPhone: showsPhone, showsSticker: showsSticker)
    libraries.implementAction("ui.info") { _, _ in observeTitle(screen.titleText) }
    return libraries
}

final class LoomScreenController {
    static weak var fixture: LoomScreenController?
    var titleText: String?

    static func owner(of view: NSView) -> LoomScreenController? { fixture }
}

struct LocalAnimatedSticker {
    static var change_sim = LocalAnimatedSticker(data: nil)
    let data: Data?
}

protocol AccountContextProtocol {
    var account: FixtureAccount { get }
    var peerId: Int { get }
}

struct FixtureContext: AccountContextProtocol {
    let account: FixtureAccount
    let peerId = 1
}

struct FixtureAccount {
    let postbox: FixturePostbox
}

struct FixturePostbox {
    let peer: IntroPeer

    func loadedPeerWithId(_ id: Int) -> Signal<Any, NoError> {
        switch peer {
        case .loading: return .never()
        case .nonUser: return .single(id)
        case let .user(phone): return .single(TelegramUser(phone: phone))
        }
    }
}

struct TelegramUser {
    let phone: String?
}

func formatPhoneNumber(_ number: String) -> String {
    switch number {
    case "+14155552671": return "+1 415-555-2671"
    case "+442079460958": return "+44 20 7946 0958"
    case "+8880001234567": return "+888 0001234567"
    default: return number
    }
}
