import Cocoa
import FoundationUtils
import Strings
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import LoomAppKit; import Colors
import PlatformServices

public let clown: String = "🤡"
public let itunesAppLink = "https://apps.apple.com/us/app/telegram/id747648890"
public var GOLD: NSColor { theme.contentFilter.apply(theme.colors.isDark ? NSColor(0xF5C555) : NSColor(0xD2720B)) }
public let clown_space: String = "\(clown)\(TINY_SPACE)"

public func restartApp() {
    do {
        try appRelaunchProcess().run()
        Platform.current.application.terminate()
    } catch {
        NSLog("Failed to restart: \(error)")
    }
}

public func bestWindow(_ accountContext: any AccountContextProtocol, _ controller: LoomScreenHost?) -> Window {
    controller?.window ?? accountContext.window
}

public func keyWindow(or fallback: Window) -> Window {
    (Platform.current.application.keyWindow as? Window) ?? fallback
}

extension ResolvePeerResult: @retroactive ValueEquatable {
    public var result: EnginePeer? {
        if case let .result(peer) = self { return peer }
        return nil
    }

    public func isValueEqual(to rhs: ResolvePeerResult) -> Bool {
        switch (self, rhs) {
        case (.progress, .progress): return true
        case let (.result(lhsPeer), .result(rhsPeer)): return PeerEquatable(lhsPeer?._asPeer()) == PeerEquatable(rhsPeer?._asPeer())
        default: return false
        }
    }
}

public struct CreateChannelRequires: OptionSet {
    public var rawValue: Int32
    public init(rawValue: Int32) { self.rawValue = rawValue }
    public static let username = CreateChannelRequires(rawValue: 1 << 1)
}

public struct CreateGroupRequires: OptionSet {
    public var rawValue: Int32
    public init(rawValue: Int32) { self.rawValue = rawValue }
    public static let username = CreateGroupRequires(rawValue: 1 << 1)
    public static let forum = CreateGroupRequires(rawValue: 1 << 2)
}

public enum ListViewScrollToItemDirectionHint {
    case Up
    case Down
}

public protocol LoomPeerLookup: AnyObject { func peer(_ peerId: PeerId) -> Peer? }

public enum ChatActivityAnimation: Int { case none, text, uploading, recording, choosingSticker }

public struct ChatActivityPresentation {
    public let animation: ChatActivityAnimation, text: String, compactTitle: String?, fallbackText: String
    public init(animation: ChatActivityAnimation, text: String, compactTitle: String?, fallbackText: String) { self.animation = animation; self.text = text; self.compactTitle = compactTitle; self.fallbackText = fallbackText }
    public static var resolver: (((PeerId, [(Peer, PeerInputActivity)]), Bool) -> Self?)?
    public static func resolve(_ activities: (PeerId, [(Peer, PeerInputActivity)]), includesCompactTitle: Bool = false) -> Self? { resolver?(activities, includesCompactTitle) }
}

public struct ReportReasonValue: Equatable {
    public let reason: ReportReason, comment: String
    public init(reason: ReportReason, comment: String) { self.reason = reason; self.comment = comment }
}

public struct UIChatListBirthday: Equatable {
    public let birthday: TelegramBirthday, peer: EnginePeer
    public init(birthday: TelegramBirthday, peer: EnginePeer) { self.birthday = birthday; self.peer = peer }
}

public struct ChatFocusTarget {
    public var messageId: MessageId, string: String?, range: NSRange?, pollOptionId: Data?, cachedAnchor: Bool = false
    public var searchMessage: Message? = nil
    public init?(messageId: MessageId?) { guard let messageId else { return nil }; self.messageId = messageId }
    public init(messageId: MessageId, string: String?, range: NSRange? = nil, pollOptionId: Data? = nil) { self.messageId = messageId; self.string = string; self.range = range; self.pollOptionId = pollOptionId }
    public init(searchMessage: Message) { self.messageId = searchMessage.id; self.string = nil; self.searchMessage = searchMessage }
    public init(messageId: MessageId, quote: EngineMessageReplyQuote?) {
        self.messageId = messageId; self.string = quote?.text
        if let quote, let offset = quote.offset, offset >= 0, !quote.text.isEmpty { self.range = NSRange(location: offset, length: (quote.text as NSString).length) }
    }
}

public struct VideoCallsConfiguration: Equatable {
    public enum VideoCallsSupport: String {
        case disabled
        case full
        case onlyVideo = "only_video"
    }

    public var videoCallsSupport: VideoCallsSupport

    public init(appConfiguration: AppConfiguration) {
        let raw = appConfiguration.data?["video_calls_support"] as? String
        self.videoCallsSupport = raw.flatMap(VideoCallsSupport.init(rawValue:)) ?? .full
    }
}

public protocol PeerMediaSearchable: AnyObject {
    func toggleSearch()
    func setSearchValue(_ value: Signal<SearchState, NoError>)
    var mediaSearchValue: Signal<MediaSearchState, NoError> { get }
}

public struct MediaSearchState: Equatable {
    public let state: SearchState
    public let animated: Bool
    public let isLoading: Bool
    public init(state: SearchState, animated: Bool, isLoading: Bool) {
        self.state = state
        self.animated = animated
        self.isLoading = isLoading
    }
}

public extension String {
    var isSavedMessagesText: Bool {
        let query = lowercased()
        return L.peer.savedMessages.lowercased().hasPrefix(query) || NSLocalizedString("Peer.SavedMessages", comment: "nil").hasPrefix(query)
    }

    static func stringForShortCallDurationSeconds(for seconds: Int32) -> String {
        seconds < 60 ? L.call.shortSeconds(Int(seconds)) : L.call.shortMinutes(Int(seconds) / 60)
    }
}

public func smartTimeleftText(_ left: Int) -> String {
    guard left > 0 else { return "00:00:00" }
    return left > Int(Int32.secondsInDay) ? autoremoveLocalized(left, roundToCeil: true) : timerClock(left, alwaysShowHours: true)
}
