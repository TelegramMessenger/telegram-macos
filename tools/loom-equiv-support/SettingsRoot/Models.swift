import AppKit
import LoomCore
import SwiftSignalKit

extension Int64 {
    var int64: Int64 { self }
    func toInt64() -> Int64 { self }
}

struct Peer {
    var id: Int64
    var displayTitle: String
    var compactDisplayTitle: String { displayTitle }
    var username: String?
    var phone: String?
    var isPremium = false
    var isVerified = false
    var isScam = false
    var isFake = false
    var verificationIconFileId: Int64?
    var emojiStatus: Int64?
    var markWidth = 0
}

typealias TelegramUser = Peer
typealias TwoStepVeriticationAccessConfiguration = Bool
typealias AccountPrivacySettings = Bool

struct Account {
    var id: Int64
    var testingEnvironment = false
}

struct AccountWithInfo {
    var account: Account
    var peer: Peer
}

struct EngineStorySubscriptions {
    struct Item {
        var storyCount: Int
        var unseenCount: Int
        var hasUnseen: Bool
        var hasUnseenCloseFriends: Bool
        var hasLiveItems: Bool
    }
}

struct MediaFile {
    struct Resource {
        struct ID { var stringRepresentation: String }
        var id: ID
    }
    var resource: Resource
    init(_ name: String) { resource = Resource(id: .init(stringRepresentation: name)) }
}

struct AccountAttachBot {
    struct Bot {
        enum Icon { case macOSSettingsStatic }
        enum Flag { case notActivated, showInSettingsDisclaimer }
        var shortName: String
        var peer: Peer
        var icons: [Icon: MediaFile]
        var flags: Set<Flag>
    }
    var bot: Bot
    var icon: CGImage?
}

struct ProxySettings {
    var servers: [Int]
    var enabled: Bool
}

enum ConnectionStatus { case online, connecting, waitingForNetwork }

enum CurrencyAmount { enum Currency { case ton, stars } }

struct StarsAmount {
    var value: Int64
    var totalValue: Double
    var stringValue: String {
        String(format: totalValue.truncatingRemainder(dividingBy: 1) == 0 ? "%.0f" : "%.02f", totalValue)
    }
}

struct FixtureContext {
    var account = Account(id: 1)
    var peerId: Int64 = 42
    var isSupport = false
}

class ViewController {}
final class LoomScreenController: ViewController {
    var screenId = ""
    var state: [String: Value] = [:]
    func set(_ name: String, _ value: Value) { state[name] = value }
}
final class SettingsPeerInfoController: ViewController { var peerId: Int64 = 42 }
final class SettingsChatController: ViewController {
    enum Mode { case customChatContents, customLink, other }
    var mode = Mode.other
}

enum AppActions {
    enum Action { case settingsAccountUnreadCount, settingsFormatPhoneNumber }
    static func perform(_ action: Action, _ context: FixtureContext, _ account: Account) -> Signal<Int32, NoError>? { nil }
    static func perform(_ action: Action, _ context: FixtureContext, _ phone: String) -> String? { phone }
}

struct SettingsRootImages {
    struct Avatars { func update(_ peers: [Peer]) {} }
    func avatars(for account: Account) -> Avatars { Avatars() }
    func setBotIcons(_ icons: [String: CGImage]) {}
    static func avatarName(account: Int64, peerId: Int64) -> String { "settingsRoot:avatar:\(account):peer:\(peerId)" }
}

enum PremiumStatusControl {
    static func controlSize(_ peer: Peer, _ big: Bool, left: Bool) -> CGSize? {
        CGSize(width: peer.markWidth, height: big ? 20 : 16)
    }
}

struct SettingsHooks {
    static let shared = SettingsHooks()
    var premiumStatusControlSize: (Peer, Bool, Bool) -> CGSize? = { peer, big, left in
        PremiumStatusControl.controlSize(peer, big, left: left)
    }
}

struct FixtureTheme {
    struct Colors {
        struct Parent { var isMonochrome = false }
        var listBackground = "card"
        var background = "background"
        var parent = Parent()
        var darkGrayText = "#808080"
    }
    var colors = Colors()
}
enum LoomContextMenuRecords { static func hex(_ color: String) -> String { color } }
let APP_VERSION_STRING = "Telegram 12.0"

final class FixturePresenter {
    var context = FixtureContext()
    var theme = FixtureTheme()
    let images = SettingsRootImages()
    var headerPeer: Peer?
    var headerStory: EngineStorySubscriptions.Item?
    var headerVideo: MediaFile?
    var unreadCounts: [Int64: Int32] = [:]
    var unreadDisposables: [Int64: Disposable] = [:]
    var building = false
    var generation = 2
    var shield: Bool?
    var selectedId = ""
    let destination = ValuePromise<Value>(.null, ignoreRepeated: true)
    var screen: LoomScreenController? = LoomScreenController()

    func lockdownShieldImage() -> Bool? { shield }
    func setUnreadCount(_ count: Int32, account: Int64) {}
}

public enum SettingsRootSample: String, CaseIterable {
    case loading, empty, one, mixed, threshold, fractional, limits, support, unknown

    private var presenter: FixturePresenter {
        let presenter = FixturePresenter()
        presenter.context.isSupport = self == .support
        presenter.theme.colors.parent.isMonochrome = self == .mixed
        if self == .support { presenter.theme.colors.listBackground = presenter.theme.colors.background }
        presenter.shield = self == .threshold ? true : nil
        return presenter
    }

    public func selection() -> (state: [String: Value], destination: Value) {
        let presenter = presenter
        let controller = LoomScreenController()
        switch self {
        case .mixed: controller.screenId = "settings.editAccountInfo"
        case .one: controller.screenId = "settings.sessions"
        case .fractional: controller.screenId = "business.unknown"
        default: controller.screenId = "unknown.screen"
        }
        presenter.select(openedController: controller)
        if self == .threshold { presenter.select(openedController: SettingsPeerInfoController()) }
        if self == .support {
            let chat = SettingsChatController()
            chat.mode = .customLink
            presenter.select(openedController: chat)
            chat.mode = .other
            presenter.select(openedController: chat)
        }
        var destination = Value.null
        _ = (presenter.destination.get() |> take(1)).start(next: { destination = $0 })
        return (presenter.screen?.state ?? [:], destination)
    }

    public func record(long: String, rtl: String) -> Value? {
        guard self != .loading else { return nil }
        let presenter = presenter
        let full = self == .mixed
        let populated = self != .empty && self != .unknown
        var owner = Peer(id: 42, displayTitle: full ? rtl : (self == .one ? long : "Ada"))
        owner.isPremium = full || self == .fractional
        owner.emojiStatus = full ? 19 : nil
        owner.markWidth = owner.isPremium ? 20 : 0
        owner.phone = full || self == .one ? "+44 1234" : ""
        owner.username = full || self == .fractional ? rtl : ""
        presenter.headerPeer = populated ? owner : nil
        if full || self == .fractional || self == .threshold {
            presenter.headerStory = .init(storyCount: self == .threshold ? 0 : 3, unseenCount: full ? 0 : 2,
                                          hasUnseen: !full, hasUnseenCloseFriends: full, hasLiveItems: full)
        }
        presenter.headerVideo = full ? MediaFile("fixture:video") : nil
        let counts: [Int32] = full ? [0, 1, 999, 1_000, 1_599, 999_999, .max] : (populated ? [-1] : [])
        let accounts = counts.enumerated().map { index, count in
            let id = Int64(index + 1)
            presenter.unreadCounts[id] = count
            var peer = Peer(id: id + 100, displayTitle: [long, rtl, "", "Other"][index % 4])
            peer.isScam = index == 0
            peer.isFake = index < 2
            peer.isVerified = index < 3
            peer.verificationIconFileId = index == 3 ? 94 : nil
            peer.markWidth = index < 4 ? 16 : 0
            return AccountWithInfo(account: Account(id: id, testingEnvironment: index.isMultiple(of: 2)), peer: peer)
        }
        let flags: [Set<AccountAttachBot.Bot.Flag>] = full ? [[], [.notActivated], [.showInSettingsDisclaimer], [.notActivated, .showInSettingsDisclaimer]] : (populated ? [[]] : [])
        let bots = flags.enumerated().map { index, flags in
            AccountAttachBot(bot: .init(shortName: index == 0 ? rtl : long, peer: Peer(id: Int64(90 - index), displayTitle: ""),
                                        icons: index == 0 ? [.macOSSettingsStatic: MediaFile("resource:id")] : [:], flags: flags))
        }
        let amount: StarsAmount?
        let walletBalance: Int64?
        let ton: StarsAmount?
        switch self {
        case .mixed:
            amount = .init(value: 17, totalValue: 17.125)
            ton = .init(value: 1_234_129_999_999, totalValue: 0)
            walletBalance = 2_100_000_000
        case .limits:
            amount = .init(value: .max, totalValue: Double(Int64.max))
            ton = .init(value: .min, totalValue: 0)
            walletBalance = 1_234_000_000_000
        case .one:
            amount = .init(value: 1, totalValue: 1)
            ton = amount
            walletBalance = 10_000_001
        case .threshold, .fractional:
            amount = .init(value: 0, totalValue: 0.5)
            ton = amount
            walletBalance = self == .threshold ? 10_000_000 : 10_000_001
        default:
            amount = nil
            ton = nil
            walletBalance = nil
        }
        let source = SettingsRootSource(
            user: presenter.headerPeer, story: presenter.headerStory, peer: presenter.headerPeer, isPremium: owner.isPremium,
            twoStep: nil, protectsAccount: full, accounts: accounts, addAccountTargets: populated ? [] : nil,
            showsWallet: populated, walletBalance: walletBalance,
            bots: bots, proxyStatus: fixtureProxyStatus((ProxySettings(servers: populated ? [1] : [], enabled: full || self == .fractional),
                                                          full ? .online : (self == .one ? .waitingForNetwork : .connecting))),
            notificationsDenied: full, privacy: nil,
            lockdown: full || self == .threshold, sessions: full ? 3 : 0, language: populated ? rtl : "",
            updateText: full ? long : (self == .threshold ? "" : nil), passport: full ? owner : nil, showsPremium: self != .support,
            stars: amount, ton: ton, dictatorStatus: full ? long : (self == .threshold ? "" : nil))
        return presenter.makeRecord(source)
    }
}
