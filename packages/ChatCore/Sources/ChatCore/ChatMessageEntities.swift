import InputDataUI
import Foundation
import ChatModeTypes
import TelegramCore
import Postbox
import InlineStickerLayer
import InputTextView
import ChatInputText
import ChatHistoryModel
import PlatformServices; import FoundationUtils
import TelegramContext
import TelegramTheme
import TelegramUtils
import LoomUI


private func openCalendarWithEvent(date: Date, title: String) {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withYear, .withMonth, .withDay, .withTime, .withColonSeparatorInTime]
    formatter.timeZone = TimeZone.current

    let startDate = formatter.string(from: date).replacingOccurrences(of: "-", with: "").replacingOccurrences(of: ":", with: "")
    let endDate = formatter.string(from: date.addingTimeInterval(3600)).replacingOccurrences(of: "-", with: "").replacingOccurrences(of: ":", with: "")

    let escapedTitle = title.replacingOccurrences(of: ",", with: "\\,").replacingOccurrences(of: "\n", with: "\\n")

    let icsContent = [
        "BEGIN:VCALENDAR",
        "VERSION:2.0",
        "PRODID:-//Telegram//macOS//EN",
        "BEGIN:VEVENT",
        "DTSTART:\(startDate)",
        "DTEND:\(endDate)",
        "SUMMARY:\(escapedTitle)",
        "END:VEVENT",
        "END:VCALENDAR"
    ].joined(separator: "\r\n")

    let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("telegram_event_\(UUID().uuidString).ics")

    do {
        try icsContent.write(to: tempURL, atomically: true, encoding: .utf8)
        Platform.current.workspace.open(tempURL)
    } catch {
    }
}

public enum ChatMessageEntities {
    public static func caption(_ text: String, entities: [MessageTextEntity], context: any AccountContextProtocol, fontSize: CGFloat,
                               textColor: PlatformColor = theme.colors.text, linkColor: PlatformColor = theme.colors.link,
                               code: PlatformColor = theme.colors.monospacedCode, pre: PlatformColor = theme.colors.monospacedPre,
                               underlineLinks: Bool = false, isDark: Bool = theme.colors.isDark,
                               openInfo: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void = { _, _, _, _ in },
                               hashtag: @escaping (String) -> Void = { _ in }) -> ChatTextSpans {
        let blocks = ChatTextSpans.Blocks(quote: .init(main: theme.colors.accent), code: theme.chat.bubble(false, false).activity,
                                          pre: pre, isDark: theme.colors.isDark, separatesParagraphs: false, syntax: { text, range, language in
            guard ChatHistoryUIHooks.isInstalled else { return [] }
            return ChatHistoryUIHooks.shared.codeSyntax(text, range, language, nil, false, false, isDark, textColor, fontSize, [:], { _, _ in })
        })
        return entitySpans(text, entities: entities, message: nil, context: context, fontSize: fontSize, textColor: textColor,
                           linkColor: linkColor, codeColor: code, emoji: .embedded([:]), blocks: blocks, underlineLinks: underlineLinks) { type, text in
            linkValue(type, text: text, message: nil, context: context, openInfo: openInfo, botCommand: { _ in }, hashtag: hashtag,
                      applyProxy: { _ in }, openBank: { _ in }, openPhoneNumber: nil, openTonAddress: nil, confirm: true)
        }
    }

    public static func originalHashtag(_ shown: String, in message: Message) -> String {
        func hashtags(_ text: String, _ entities: [MessageTextEntity]) -> Set<String> {
            Set(entities.compactMap { entity in
                guard entity.type == .Hashtag, entity.range.lowerBound >= 0, entity.range.upperBound <= text.utf16.count else { return nil }
                return (text as NSString).substring(with: NSRange(location: entity.range.lowerBound, length: entity.range.count))
            })
        }
        let original = hashtags(message.text, message.textEntitiesAttribute?.entities ?? [])
        guard !original.contains(shown) else { return shown }
        for case let translation as TranslationMessageAttribute in message.attributes {
            let translated = hashtags(translation.text, translation.entities)
            let sources = original.subtracting(translated)
            if translated.contains(shown), sources.count == 1, translated.subtracting(original).count == 1 {
                return sources.first ?? shown
            }
        }
        return shown
    }

    public static func linkValue(_ type: MessageTextEntityType, text: String, message: Message?, context: any AccountContextProtocol,
                                 openInfo: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void, botCommand: @escaping (String) -> Void,
                                 hashtag: @escaping (String) -> Void, applyProxy: @escaping (ProxyServerSettings) -> Void, openBank: @escaping (String) -> Void,
                                 openPhoneNumber: ((String) -> Void)?, openTonAddress: ((String) -> Void)?, confirm: Bool,
                                 timecode: @escaping (Double?) -> Void = { _ in }) -> Any? {
        switch type {
        case .Url:
            return ChatHistoryLink.inApp(for: text as NSString, context: context, messageId: message?.id, openInfo: openInfo, applyProxy: applyProxy)
        case .Email:
            return LinkHooks.shared.externalLink("mailto:\(text)", false)
        case let .TextUrl(url):
            return ChatHistoryLink.inApp(for: url as NSString, context: context, messageId: message?.id, openInfo: openInfo, hashtag: hashtag,
                                         command: botCommand, applyProxy: applyProxy, confirm: confirm && text.trimmed != url)
        case .Mention:
            return ChatHistoryLink.followResolvedName(link: text, username: text, postId: nil, forceProfile: false, context: context, action: nil, callback: openInfo)
        case let .TextMention(peerId):
            return ChatHistoryLink.peerInfo(link: "", peerId: peerId, action: nil, openChat: false, postId: nil, callback: openInfo)
        case .BotCommand:
            return ChatHistoryLink.botCommand(text, botCommand)
        case .Code:
            return ChatHistoryLink.code(text, { link in
                Platform.current.pasteboard.copy(link.trimmed)
                LoomAppUI.toast(L.share.linkCopied, for: context.window)
            })
        case .Hashtag:
            return ChatHistoryLink.hashtag(message.map { originalHashtag(text, in: $0) } ?? text, hashtag)
        case .BankCard:
            return LinkHooks.shared.callbackLink(text, openBank)
        case .PhoneNumber:
            return LinkHooks.shared.callbackLink(text) { openPhoneNumber?($0) }
        case .TonAddress:
            guard text.utf16.count == 48, let openTonAddress else { return nil }
            return LinkHooks.shared.callbackLink(text, openTonAddress)
        case let .Custom(custom) where custom == ApplicationSpecificEntityType.Timecode:
            let code = parseTimecodeString(text)
            return LinkHooks.shared.callbackLink(timecodeLink(code, message: message, context: context), { _ in timecode(code) })
        default:
            return nil
        }
    }

    public static func formattedDateData(_ format: MessageTextEntityType.DateTimeFormat?, date: Int32, message: Message?,
                                         context: any AccountContextProtocol) -> TextViewFormattedDateData {
        let effectiveFormat = format ?? .full(timeFormat: .long, dateFormat: .long, dayOfWeek: false)
        let isRelative = if case .relative = format { true } else { false }
        let fullDate = stringForFullDate(timestamp: date)
        return TextViewFormattedDateData(text: formatDateTimeEntity(format: effectiveFormat, date: date), date: date, isRelative: isRelative, fullDate: fullDate, menuPick: { id in
            switch id {
            case "copy":
                Platform.current.pasteboard.copy(fullDate)
                LoomAppUI.toast(L.share.linkCopied, for: context.window)
            case "remind":
                showDateSelector(context: context, defaultDate: Date(timeIntervalSince1970: TimeInterval(date)), mode: .schedule(context.peerId), selectedAt: { date, repeatPeriod in
                    if let message {
                        _ = Sender.forwardMessages(messageIds: [message.id], context: context, peerId: context.peerId, replyId: nil, threadId: nil, atDate: date, repeatPeriod: repeatPeriod).start()
                    }
                    ChatHistoryUIHooks.shared.navigateToScheduledChat(context, .peer(context.peerId))
                })
            case "calendar":
                openCalendarWithEvent(date: Date(timeIntervalSince1970: TimeInterval(date)), title: formatDateTimeEntity(format: effectiveFormat, date: date))
            default:
                break
            }
        })
    }

    public static func entitySpans(_ text: String, entities: [MessageTextEntity], message: Message?, context: any AccountContextProtocol, fontSize: CGFloat,
                                   textColor: PlatformColor, linkColor: PlatformColor, codeColor: PlatformColor, emoji: ChatTextSpans.EmojiSource?, blocks: ChatTextSpans.Blocks?,
                                   underlineLinks: Bool = false, link: @escaping (MessageTextEntityType, String) -> Any?) -> ChatTextSpans {
        let resolved = resolveFormattedDateEntities(text.normalizedMarkOrder, entities: entities)
        let shown = linkedEntities(concatMessageAttributes(resolved.entities), in: resolved.text, link: link)
        return ChatTextSpans(message: resolved.text, entities: shown, fontSize: fontSize, color: textColor, linkColor: linkColor, codeColor: codeColor, spoilers: true,
                             emoji: emoji, blocks: blocks, dates: { formattedDateData($0, date: $1, message: message, context: context) }, underlineLinks: underlineLinks, link: link)
            ?? ChatTextSpans(resolved.text, color: textColor, font: .normal(fontSize))
    }

    public static func linkedEntities(_ entities: [MessageTextEntity], in text: String, link: (MessageTextEntityType, String) -> Any?) -> [MessageTextEntity] {
        let source = text as NSString
        return entities.filter { entity in
            switch entity.type {
            case .Custom:
                let range = NSIntersectionRange(NSRange(location: entity.range.lowerBound, length: entity.range.count), NSRange(location: 0, length: source.length))
                return link(entity.type, source.substring(with: range)) != nil
            default: return true
            }
        }
    }

    static func timecodeLink(_ code: Double?, message: Message?, context: any AccountContextProtocol) -> String {
        guard let message else { return "" }
        let peer = message.forwardInfo.map { $0.author } ?? message.effectiveAuthor
        let messageId = message.forwardInfo.map { $0.sourceMessageId } ?? message.id
        guard let peer, let messageId, let code, peer.isChannel || peer.isSupergroup else { return "" }
        let address = peer.addressName ?? "c/\(messageId.peerId.id._internalGetInt64Value())"
        return context.meUrlDisplayPrefix + "\(address)/\(messageId.id)?t=\(Int(round(code)))"
    }

    public static func bodySpans(_ text: String, entities: [MessageTextEntity], message: Message, context: any AccountContextProtocol, fontSize: CGFloat,
                                 openInfo: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void, botCommand: @escaping (String) -> Void,
                                 hashtag: @escaping (String) -> Void, applyProxy: @escaping (ProxyServerSettings) -> Void, openBank: @escaping (String) -> Void = { _ in },
                                 textColor: PlatformColor, linkColor: PlatformColor,
                                 monospacedCode: PlatformColor, openPhoneNumber: ((String) -> Void)?, openTonAddress: ((String) -> Void)?, ignoreLinks: Bool,
                                 spoilers: Bool = false, emoji: ChatTextSpans.EmojiSource? = nil, blocks: ChatTextSpans.Blocks? = nil,
                                 mediaDuration: Double? = nil, timecode: @escaping (Double?) -> Void = { _ in }) -> ChatTextSpans? {
        let isMonoforum = message.peers[message.id.peerId]?.isMonoForum == true
        let (text, original) = resolveFormattedDateEntities(text.normalizedMarkOrder, entities: entities)
        let entities = addLocallyGeneratedEntities(text, enabledTypes: [.timecode], entities: original, mediaDuration: mediaDuration) ?? original
        let resolve: (MessageTextEntityType, String) -> Any? = { type, text in
            linkValue(type, text: text, message: message, context: context, openInfo: openInfo, botCommand: botCommand, hashtag: hashtag,
                      applyProxy: applyProxy, openBank: openBank, openPhoneNumber: openPhoneNumber, openTonAddress: openTonAddress, confirm: true,
                      timecode: timecode)
        }
        let shown = linkedEntities(entities.filter { entity in
            switch entity.type {
            case .BotCommand:
                return !ignoreLinks && !isMonoforum
            case .Url, .TextUrl, .TextMention, .Email, .PhoneNumber, .BankCard, .TonAddress, .Mention:
                return !ignoreLinks
            default:
                return true
            }
        }, in: text, link: resolve)
        return ChatTextSpans(message: text, entities: shown, fontSize: fontSize, color: textColor, linkColor: linkColor, codeColor: monospacedCode,
                             spoilers: spoilers, emoji: emoji, blocks: blocks, dates: { formattedDateData($0, date: $1, message: message, context: context) }, link: resolve)
    }
}

extension ChatTextSpans {
    public func captionSpans(playOnce: Bool = false) -> LoomCaptionSpans {
        var formats: [(range: NSRange, format: LoomCaptionSpans.Format)] = links.map { ($0.range, .link($0.value)) }
        for run in spans.rich.runs where run.underline { formats.append((run.range, .linkUnderline)) }
        for (range, mark) in marks {
            let format: LoomCaptionSpans.Format
            switch mark {
            case .bold: format = .bold
            case .italic: format = .italic
            case .strikethrough: format = .strikethrough
            case .underline: format = .underline
            case .monospace, .pre: format = .monospace
            case .spoiler: format = .spoiler
            case let .textUrl(url): format = .textUrl(url)
            case let .textMention(peerId): format = .textMention(ChatTextInputTextMentionAttribute(peerId: peerId))
            case let .formattedDate(date): format = .link(date)
            case .quote: continue
            }
            formats.append((range, format))
        }
        if let style = blockStyle {
            for (id, block) in blocks.enumerated() {
                switch block.mark {
                case let .pre(language):
                    formats.append((block.range, .quote(.init(id: id, colors: .init(main: style.codeColors.main.cgColor, secondary: style.codeColors.secondary?.cgColor, tertiary: style.codeColors.tertiary?.cgColor), isCode: true, header: style.codeHeader(language)))))
                    formats.append((block.range, .codeLanguage(language ?? "")))
                case let .quote(collapsible):
                    formats.append((block.range, .quote(.init(id: id, colors: .init(main: style.quote.main.cgColor, secondary: style.quote.secondary?.cgColor, tertiary: style.quote.tertiary?.cgColor), collapsable: collapsible))))
                default: continue
                }
            }
        }
        for emoji in emojis {
            if let attribute = emoji.sticker.customEmojiAttribute { formats.append((emoji.range, .customEmoji(attribute))) }
            let sticker = playOnce ? InlineStickerItem(source: emoji.sticker.source, playPolicy: .onceEnd) : emoji.sticker
            formats.append((emoji.range, .embedded(sticker)))
        }
        return LoomCaptionSpans(spans: labelSpans, formats: formats)
    }
}
