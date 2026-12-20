import Cocoa
import MessageDateFormatting
import TGUIKit
import TelegramCore
import Postbox
import InputView
import ColorPalette
import ChatHistoryModel
import ChatModeTypes
import LocalAnimations
import LoomNative
import MessageUtils
import TelegramContext
import TelegramTheme
import TelegramUtils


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
        NSWorkspace.shared.open(tempURL)
    } catch {
    }
}

public enum ChatMessageEntities {
    public static func applyMessageEntities(with attributes:[MessageAttribute], for sourceText:String, message: Message?, context: any AccountContextProtocol, fontSize: CGFloat, openInfo:@escaping (PeerId, Bool, MessageId?, ChatInitialAction?)->Void, botCommand:@escaping (String)->Void = { _ in }, hashtag:@escaping (String)->Void = { _ in }, applyProxy:@escaping (ProxyServerSettings)->Void = { _ in }, textColor: NSColor = theme.colors.text, linkColor: NSColor = theme.colors.link, monospacedPre:NSColor = theme.colors.monospacedPre, monospacedCode: NSColor = theme.colors.monospacedCode, mediaDuration: Double? = nil, timecode: @escaping(Double?)->Void = { _ in }, openBank: @escaping(String)->Void = { _ in }, underlineLinks: Bool = false, blockColor: PeerNameColors.Colors = .init(main: theme.colors.accent), isDark: Bool, bubbled: Bool, codeSyntaxData: [CodeSyntaxKey : CodeSyntaxResult] = [:], loadCodeSyntax: @escaping(MessageId, NSRange, String, String, ChatInterfaceSyntaxTheme)->Void = { _, _, _, _, _ in }, openPhoneNumber: ((String)->Void)? = nil, openTonAddress: ((String)->Void)? = nil, confirm: Bool = true, ignoreLinks: Bool = false) -> NSAttributedString {
        return makeMessageEntities(with: attributes, for: sourceText, message: message, context: context, fontSize: fontSize, openInfo: openInfo, botCommand: botCommand, hashtag: hashtag, applyProxy: applyProxy, textColor: textColor, linkColor: linkColor, monospacedPre: monospacedPre, monospacedCode: monospacedCode, mediaDuration: mediaDuration, timecode: timecode, openBank: openBank, underlineLinks: underlineLinks, blockColor: blockColor, isDark: isDark, bubbled: bubbled, codeSyntaxData: codeSyntaxData, loadCodeSyntax: loadCodeSyntax, openPhoneNumber: openPhoneNumber, openTonAddress: openTonAddress, confirm: confirm, ignoreLinks: ignoreLinks).copy() as! NSAttributedString
    }

    static func makeMessageEntities(with attributes:[MessageAttribute], for sourceText:String, message: Message?, context: any AccountContextProtocol, fontSize: CGFloat, openInfo:@escaping (PeerId, Bool, MessageId?, ChatInitialAction?)->Void, botCommand:@escaping (String)->Void = { _ in }, hashtag:@escaping (String)->Void = { _ in }, applyProxy:@escaping (ProxyServerSettings)->Void = { _ in }, textColor: NSColor = theme.colors.text, linkColor: NSColor = theme.colors.link, monospacedPre:NSColor = theme.colors.monospacedPre, monospacedCode: NSColor = theme.colors.monospacedCode, mediaDuration: Double? = nil, timecode: @escaping(Double?)->Void = { _ in }, openBank: @escaping(String)->Void = { _ in }, underlineLinks: Bool = false, blockColor: PeerNameColors.Colors = .init(main: theme.colors.accent), isDark: Bool, bubbled: Bool, codeSyntaxData: [CodeSyntaxKey : CodeSyntaxResult] = [:], loadCodeSyntax: @escaping(MessageId, NSRange, String, String, ChatInterfaceSyntaxTheme)->Void = { _, _, _, _, _ in }, openPhoneNumber: ((String)->Void)? = nil, openTonAddress: ((String)->Void)? = nil, confirm: Bool = true, ignoreLinks: Bool = false) -> NSMutableAttributedString {
        var sourceEntities: [MessageTextEntity] = []
        for attribute in attributes {
            if let attribute = attribute as? TextEntitiesMessageAttribute {
                sourceEntities = attribute.entities
                break
            }
        }
        lazy var hashtagTargets = ChatTranslatedHashtags.targets(message: message, text: sourceText, entities: sourceEntities)
        let (text, resolvedEntities) = resolveFormattedDateEntities(sourceText.normalizedMarkOrder, entities: sourceEntities)
        var entities = resolvedEntities

        var fontAttributes: [(NSRange, ChatTextFontAttributes)] = []


        
        let string = NSMutableAttributedString(string: text, attributes: [NSAttributedString.Key.font: NSFont.normal(fontSize), NSAttributedString.Key.foregroundColor: textColor])
        
        let new = mediaDuration == nil ? nil : addLocallyGeneratedEntities(text, enabledTypes: [.timecode], entities: entities, mediaDuration: mediaDuration)
        var nsString: NSString?
        entities = entities + (new ?? [])
        
        let isMonoForum = message.flatMap { $0.peers[$0.id.peerId]?.isMonoForum } == true
        entities = concatMessageAttributes(entities).filter({ entity in
            if ignoreLinks {
                switch entity.type {
                case .Url, .TextUrl, .TextMention, .Email, .PhoneNumber, .BankCard, .TonAddress, .BotCommand, .Mention:
                    return false
                default:
                    return true
                }
            } else {
                if isMonoForum {
                    switch entity.type {
                    case .BotCommand:
                        return false
                    default:
                        return true
                    }
                }
                return true
            }
        })
        
        
    
        
        for entity in resolvedEntities {
            guard case .Spoiler = entity.type else {
                continue
            }
            let range = NSMakeRange(entity.range.lowerBound, entity.range.upperBound - entity.range.lowerBound)
            if let range = string.range.intersection(range) {
                string.addAttribute(TextInputAttributes.spoiler, value: true as NSNumber, range: range)
            }
        }
        
        entities = entities.sorted(by: { lhs, rhs in
            return lhs.range.lowerBound > rhs.range.lowerBound
        })
        
        for entity in entities {
            let r = string.trimRange(NSRange(location: entity.range.lowerBound, length: entity.range.upperBound - entity.range.lowerBound))
            
            guard let range = string.range.intersection(r) else {
                continue
            }
            
            switch entity.type {
            case .Url:
                string.addAttribute(NSAttributedString.Key.foregroundColor, value: linkColor, range: range)
                if nsString == nil {
                    nsString = text as NSString
                }
                let link = ChatHistoryLink.inApp(for:nsString!.substring(with: range) as NSString, context:context, messageId: message?.id, openInfo:openInfo, applyProxy: applyProxy)
                string.addAttribute(NSAttributedString.Key.link, value: link, range: range)
                if underlineLinks {
                    string.addAttribute(NSAttributedString.Key.underlineStyle, value: true, range: range)
                }
            case .Email:
                string.addAttribute(NSAttributedString.Key.foregroundColor, value: linkColor, range: range)
                if nsString == nil {
                    nsString = text as NSString
                }
                string.addAttribute(NSAttributedString.Key.link, value: LinkHooks.shared.externalLink("mailto:\(nsString!.substring(with: range))", false), range: range)
                if underlineLinks {
                    string.addAttribute(NSAttributedString.Key.underlineStyle, value: true, range: range)
                }
            case let .TextUrl(url):
                string.addAttribute(NSAttributedString.Key.foregroundColor, value: linkColor, range: range)
                if nsString == nil {
                    nsString = text as NSString
                }
                string.addAttribute(NSAttributedString.Key.link, value: ChatHistoryLink.inApp(for: url as NSString, context: context, messageId: message?.id, openInfo: openInfo, hashtag: hashtag, command: botCommand,  applyProxy: applyProxy, confirm: confirm ? nsString?.substring(with: range).trimmed != url : false), range: range)
                if underlineLinks {
                    string.addAttribute(NSAttributedString.Key.underlineStyle, value: true, range: range)
                }
                string.addAttribute(TextInputAttributes.textUrl, value: TextInputTextUrlAttribute(url: url), range: range)
            case .Bold:
                fontAttributes.append((range, .bold))
                string.addAttribute(TextInputAttributes.bold, value: true as NSNumber, range: range)
            case .Italic:
                fontAttributes.append((range, .italic))
                string.addAttribute(TextInputAttributes.italic, value: true as NSNumber, range: range)
            case .Mention:
                string.addAttribute(NSAttributedString.Key.foregroundColor, value: linkColor, range: range)
                if nsString == nil {
                    nsString = text as NSString
                }
                string.addAttribute(NSAttributedString.Key.link, value: ChatHistoryLink.followResolvedName(link: nsString!.substring(with: range), username: nsString!.substring(with: range), postId:nil, forceProfile: false, context:context, action:nil, callback: openInfo), range: range)
                if underlineLinks {
                    string.addAttribute(NSAttributedString.Key.underlineStyle, value: true, range: range)
                }
            case let .TextMention(peerId):
                string.addAttribute(NSAttributedString.Key.foregroundColor, value: linkColor, range: range)
                string.addAttribute(NSAttributedString.Key.link, value: ChatHistoryLink.peerInfo(link: "", peerId: peerId, action:nil, openChat: false, postId: nil, callback: openInfo), range: range)
                if underlineLinks {
                    string.addAttribute(NSAttributedString.Key.underlineStyle, value: true, range: range)
                }
                string.addAttribute(TextInputAttributes.textMention, value: ChatTextInputTextMentionAttribute(peerId: peerId), range: range)

            case .BotCommand:
                if nsString == nil {
                    nsString = text as NSString
                }
                string.addAttribute(NSAttributedString.Key.foregroundColor, value: linkColor, range: range)
                string.addAttribute(NSAttributedString.Key.link, value: ChatHistoryLink.botCommand(nsString!.substring(with: range), botCommand), range: range)
            case .Code:
                fontAttributes.append((range, .monospace))

                string.addAttribute(NSAttributedString.Key.foregroundColor, value: monospacedCode, range: range)
                if nsString == nil {
                    nsString = text as NSString
                }
                string.addAttribute(NSAttributedString.Key.link, value: ChatHistoryLink.code(nsString!.substring(with: range), {  link in
                    copyToClipboard(link.trimmed)
                    showModalText(for: context.window, text: L.share.linkCopied)
                }), range: range)
                string.addAttribute(TextInputAttributes.monospace, value: true as NSNumber, range: range)
            case let .Pre(language: language):
                
                var lg: String = language ?? ""
                
                if lg.isEmpty {
                    lg = L.context.copy.lowercased()
                }
                let isIncoming = message?.isIncoming(context.account, bubbled) ?? false
                let color = theme.chat.activityColor(isIncoming, bubbled)

                
                let header: (TextNodeLayout, TextNode)?
                header = TextNode.layoutText(.initialize(string: lg.prefixWithDots(15), color: color, font: .medium(.text)), nil, 1, .end, NSMakeSize(.greatestFiniteMagnitude, .greatestFiniteMagnitude), nil, false, .left)
                
                string.addAttribute(TextInputAttributes.quote, value: TextViewBlockQuoteData(id: Int(arc4random64()), colors: .init(main: color, secondary: nil, tertiary: theme.colors.isDark ? .black : color), isCode: true, space: 4, header: header), range: range)
                string.addAttribute(TextInputAttributes.code, value: language ?? "", range: range)
                fontAttributes.append((range, .monospace))
                string.addAttribute(NSAttributedString.Key.foregroundColor, value: monospacedPre, range: range)
                string.addAttribute(TextInputAttributes.monospace, value: true as NSNumber, range: range)
                
                
                ChatHistoryUIHooks.shared.applyCodeSyntax(string, range, language, message, isIncoming, bubbled, isDark, textColor, fontSize, codeSyntaxData, loadCodeSyntax)

            case .Hashtag:
                string.addAttribute(NSAttributedString.Key.foregroundColor, value: linkColor, range: range)
                if nsString == nil {
                    nsString = text as NSString
                }
                let label = nsString!.substring(with: range)
                string.addAttribute(.link, value: ChatTranslatedHashtags.link(label, targets: hashtagTargets[label], action: hashtag), range: range)
                if underlineLinks {
                    string.addAttribute(NSAttributedString.Key.underlineStyle, value: true, range: range)
                }
            case .Strikethrough:
                string.addAttribute(NSAttributedString.Key.strikethroughStyle, value: true, range: range)
                string.addAttribute(TextInputAttributes.strikethrough, value: true as NSNumber, range: range)
            case .Underline:
                string.addAttribute(NSAttributedString.Key.underlineStyle, value: true, range: range)
                string.addAttribute(TextInputAttributes.underline, value: true as NSNumber, range: range)
            case .BankCard:
                if nsString == nil {
                    nsString = text as NSString
                }
                 string.addAttribute(NSAttributedString.Key.foregroundColor, value: linkColor, range: range)
                string.addAttribute(NSAttributedString.Key.link, value: LinkHooks.shared.callbackLink(nsString!.substring(with: range), { bankCard in
                    openBank(bankCard)
                }), range: range)
            case .PhoneNumber:
                if nsString == nil {
                    nsString = text as NSString
                }
                 string.addAttribute(NSAttributedString.Key.foregroundColor, value: linkColor, range: range)
                string.addAttribute(NSAttributedString.Key.link, value: LinkHooks.shared.callbackLink(nsString!.substring(with: range), { phoneNumber in
                    openPhoneNumber?(phoneNumber)
                }), range: range)
            case .TonAddress:
                if nsString == nil {
                    nsString = text as NSString
                }
                string.addAttribute(NSAttributedString.Key.foregroundColor, value: linkColor, range: range)
                if range.length == 48, let openTonAddress {
                    string.addAttribute(NSAttributedString.Key.link, value: LinkHooks.shared.callbackLink(nsString!.substring(with: range), openTonAddress), range: range)
                }
            case let .BlockQuote(collapsable):
                string.addAttribute(TextInputAttributes.quote, value: TextViewBlockQuoteData(id: Int(arc4random64()), colors: blockColor, space: 4, collapsable: collapsable), range: range)
            case let .CustomEmoji(_, fileId: fileId):
                if nsString == nil {
                    nsString = text as NSString
                }
                string.addAttribute(TextInputAttributes.customEmoji, value: TextInputTextCustomEmojiAttribute(fileId: fileId, file: nil, emoji: nsString!.substring(with: range)), range: range)
            case let .FormattedDate(format, date):

                let effectiveFormat = format ?? .full(timeFormat: .long, dateFormat: .long, dayOfWeek: false)
                let formattedDate = formatDateTimeEntity(format: effectiveFormat, date: date)
                let isRelative: Bool
                if case .relative = format {
                    isRelative = true
                } else {
                    isRelative = false
                }
                string.addAttribute(NSAttributedString.Key.foregroundColor, value: linkColor, range: range)
                string.addAttribute(TextInputAttributes.formattedDate, value: TextViewFormattedDateData(text: formattedDate, date: date, isRelative: isRelative, contextMenuItems: {
                    
                    let formattedDate = formatDateTimeEntity(format: format ?? .full(timeFormat: .long, dateFormat: .long, dayOfWeek: false), date: date)

                    var items: [ContextMenuItem] = []
                    items.append(ContextMenuItem(stringForFullDate(timestamp: date), handler: {
                        copyToClipboard(stringForFullDate(timestamp: date))
                        showModalText(for: context.window, text: L.share.linkCopied)
                    }, removeTail: false))
                    items.append(ContextSeparatorItem())
                    items.append(ContextMenuItem(L.chat.sendSetReminder, handler: {
                        showDateSelector(chatDateSelector(context: context, defaultDate: Date(timeIntervalSince1970: TimeInterval(date)), mode: .schedule(context.peerId), selectedAt: { date, repeatPeriod in
                            
                            
                            if let message {
                                _ = Sender.forwardMessages(messageIds: [message.id], context: context, peerId: context.peerId, replyId: nil, threadId: nil, atDate: date, repeatPeriod: repeatPeriod).start()
                            }
                                                            
                            ChatHistoryUIHooks.shared.navigateToScheduledChat(context.bindings.rootNavigation(), context, .peer(context.peerId))
                            
                            
                        }), for: context.window)
                    }, itemImage: MenuAnimation.menu_schedule_message.value))
                    
                    items.append(ContextMenuItem(L.chat.sendAddToCalendar, handler: {
                        let eventDate = Date(timeIntervalSince1970: TimeInterval(date))
                        openCalendarWithEvent(date: eventDate, title: formattedDate)
                    }, itemImage: MenuAnimation.menu_calendar.value))
                    return items
                }), range: range)
            case let .Custom(type):
                if type == ApplicationSpecificEntityType.Timecode {
                    string.addAttribute(NSAttributedString.Key.foregroundColor, value: linkColor, range: range)
                    if nsString == nil {
                        nsString = text as NSString
                    }
                    let code = parseTimecodeString(nsString!.substring(with: range))
                    
                    var link = ""
                    if let message = message {
                        var peer: Peer?
                        var messageId: MessageId?
                        if let info = message.forwardInfo {
                            peer = info.author
                            messageId = info.sourceMessageId
                        } else {
                            peer = message.effectiveAuthor
                            messageId = message.id
                        }
                        if let peer = peer, let messageId = messageId {
                            if let code = code, peer.isChannel || peer.isSupergroup {
                                let code = Int(round(code))
                                let address = peer.addressName ?? "\(messageId.peerId.id)"
                                link = context.meUrlDisplayPrefix + "\(address)/\(messageId.id)?t=\(code)"
                            }
                        }
                    }
                    
                    string.addAttribute(NSAttributedString.Key.link, value: LinkHooks.shared.callbackLink(link, { _ in
                        timecode(code)
                    }), range: range)

                }
            default:
                break
            }
        }
        for (range, attr) in fontAttributes {
            var font: NSFont?

            switch attr {
            case .monospace, .blockQuote:
                font = .code(fontSize)
            case .italic:
                font = .italic(fontSize)
            case .bold:
                font = .bold(fontSize)
            default:
                break
            }
            if let font = font {
                string.addAttribute(.font, value: font, range: range)
            }
        }

        let boldRanges = fontAttributes.compactMap { range, attr -> NSRange? in
            return attr == .bold ? range : nil
        }
        let italicRanges = fontAttributes.compactMap { range, attr -> NSRange? in
            return attr == .italic ? range : nil
        }
        chatForEachBoldItalicRange(bold: boldRanges, italic: italicRanges) { intersection in
            string.addAttribute(.font, value: NSFont.boldItalic(fontSize), range: intersection)
        }

        return string
    }
}
