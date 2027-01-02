import Foundation
import TelegramCore
import TelegramRust

struct LinkFields {
    private var rest: ArraySlice<UInt8>

    init(_ answer: TelegramRustAnswer) {
        rest = (answer.bytes ?? [])[...]
    }

    mutating func data() -> ArraySlice<UInt8>? {
        guard rest.count >= 4 else { return nil }
        let length: UInt32 = Self.word(rest.prefix(4))
        rest = rest.dropFirst(4)
        guard length != .max else { return nil }
        defer { rest = rest.dropFirst(Int(length)) }
        return rest.prefix(Int(length))
    }

    mutating func maybeText() -> String? { data().map { String(decoding: $0, as: UTF8.self) } }

    mutating func text() -> String { maybeText() ?? "" }

    mutating func maybeNumber<Number: FixedWidthInteger>() -> Number? { data().map(Self.word) }

    mutating func number<Number: FixedWidthInteger>() -> Number { maybeNumber() ?? 0 }

    mutating func flag() -> Bool { number() == 1 }

    private static func word<Number: FixedWidthInteger>(_ bytes: ArraySlice<UInt8>) -> Number {
        bytes.reversed().reduce(0) { $0 << 8 | Number($1) }
    }

    mutating func action(messageId: EngineMessage.Id?) -> ParsedChatLinkAction? {
        guard let kind: Int = maybeNumber() else { return nil }
        switch kind {
        case 0: return .start(parameter: text(), behavior: flag() ? .automatic : .none)
        case 1: return .inputText(text: text(), behavior: .automatic)
        case 2: return messageId.map { .source($0, nil) }
        case 3: return .joinVoiceChat(maybeText())
        case 4: return .attachBot(text(), maybeText(), maybeText()?.split(separator: "+").map(String.init))
        case 5: return .makeWebview(appname: text(), command: maybeText())
        case 6: return .album(album: number(), mode: flag() ? .gifts : .stories)
        case 7: return .openMedia(number())
        case 8: return .pollOption(Data(data() ?? []))
        default: return .direct
        }
    }

    mutating func settings() -> InAppSettingsSection {
        switch text() {
        case "page": return .page(text(), focus: maybeText())
        case "category": return .category(text(), focus: text(), stories: flag())
        case "selectivePrivacy": return .selectivePrivacy(text())
        case "business": return .business(focus: text())
        case "editProfile": return .editProfile(focus: text())
        case "wallpapers": return .wallpapers
        case "terminateSessions": return .terminateSessions
        case "folders": return .folders
        case "newFolder": return .newFolder
        case "password": return .password
        case "loginEmail": return .loginEmail
        case "autoDelete": return .autoDelete
        case "enableLog": return .enable_log
        case "sendGift": return .sendGift
        case "giftToSelf": return .giftToSelf
        case "askQuestion": return .askQuestion
        case "faq": return .faq
        case "privacyPolicy": return .privacyPolicy
        case "search": return .search
        case "stars": return .stars
        case "topUp": return .topUp
        case "starStats": return .starStats
        case "giftStars": return .giftStars
        case "earnStars": return .earnStars
        case "premium": return .premium
        case "ton": return .ton
        case "proxy": return .proxy
        case "addProxy": return .addProxy
        case "calls": return .calls
        case "startCall": return .startCall
        case "changeNumber": return .changeNumber
        case "myStories": return .myStories
        case "myProfile": return .myProfile
        case "qrCode": return .qrCode
        case "chat": return .chat
        default: return .general
        }
    }

    mutating func wallpaper() -> ParsedWallpaperLink {
        let slug = maybeText(), hasSettings = flag(), isBlurred = flag(), intensity: Int32? = maybeNumber(), rotation: Int32? = maybeNumber()
        var colors: [UInt32] = []
        while let color: UInt32 = maybeNumber() { colors.append(color) }
        let settings = hasSettings ? WallpaperSettings(blur: isBlurred, motion: false, colors: colors, intensity: intensity, rotation: rotation) : WallpaperSettings(rotation: rotation)
        return slug.map { .slug($0, settings) } ?? .gradient(hasSettings ? nil : 0, colors, settings)
    }

    mutating func sendGrams() -> ParsedSendGramsLink {
        switch number() as Int {
        case 0: return .wallet
        case 1: return .staking
        case 2: return .invalid
        case 3: return .send(recipient: .username(text()), amount: maybeNumber())
        default: return .send(recipient: .address(text()), amount: maybeNumber())
        }
    }

    mutating func passport() -> inAppSecureIdRequest {
        let bot = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(number()))
        let scope = text(), callback = maybeText().map { URLComponents(string: $0)?.scheme != nil ? $0 : escape(with: $0, addPercent: false) }
        return inAppSecureIdRequest(peerId: bot, scope: scope, callback: callback, publicKey: text(), nonce: Data(text().utf8), isModern: flag())
    }
}
