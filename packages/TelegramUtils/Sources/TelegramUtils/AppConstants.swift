import IdentifiedEquatable
import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import ColorPalette
import TelegramTheme
import FoundationUtils

public let clown: String = "🤡"

public let itunesAppLink = "https://apps.apple.com/us/app/telegram/id747648890"
public let XTRSTAR: String = "⭐️"
public var GOLD: NSColor {
    return theme.contentFilter.apply(theme.colors.isDark ? NSColor(0xF5C555) : NSColor(0xD2720B))
}
public let clown_space: String = "\(clown)\(TINY_SPACE)"

public func restartApp() {
    let task = appRelaunchProcess()
    do {
        try task.run()
        NSApp.terminate(nil)
    } catch {
        NSLog("Failed to restart: \(error)")
    }
}

extension ResolvePeerResult : @retroactive ValueEquatable {

    public var result: EnginePeer? {
        switch self {
        case .progress:
            return nil
        case let .result(peer):
            return peer
        }
    }
    public func isValueEqual(to rhs: ResolvePeerResult) -> Bool {
        let lhs = self
        switch lhs {
        case .progress:
            if case .progress = rhs {
                return true
            } else {
                return false
            }
        case let .result(lhsPeer):
            if case let .result(rhsPeer) = rhs {
                return PeerEquatable(lhsPeer?._asPeer()) == PeerEquatable(rhsPeer?._asPeer())
            } else {
                return false
            }
        }
    }
}
