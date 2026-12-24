import ChatPollRules
import ClientPlatform
import Foundation
import LoomCore
import PlatformServices
import Postbox
import TelegramCore

final class ClientLabels {
    private let strings: Environment
    let account: PeerId
    let events: ClientEvents
    private let time = DateFormatter()
    private let weekday = DateFormatter()
    private let short = DateFormatter()
    private let seen = DateFormatter()
    private let day = DateFormatter()
    private let year = DateFormatter()
    private let grouped = NumberFormatter()
    private let cash = NumberFormatter()

    init(_ strings: Environment, events: ClientEvents, account: PeerId, locale: Locale = SystemLanguage.current.locale) {
        self.strings = strings
        self.events = events
        self.account = account
        let order = DateFormatter.dateFormat(fromTemplate: "MdY", options: 0, locale: locale) ?? "", mark = [".", "/", "-"].first(where: order.contains) ?? "."
        let numeric = order.contains("M\(mark)d") ? "M\(mark)d\(mark)yy" : "d\(mark)MM\(mark)yy"
        for (formatter, format) in [(time, "HH:mm"), (weekday, "EEE"), (short, numeric), (seen, "d.MM.yy")] {
            formatter.locale = locale
            formatter.dateFormat = format
        }
        for (formatter, template) in [(day, "MMMMd"), (year, "yMMMMd")] {
            formatter.locale = locale
            formatter.setLocalizedDateFormatFromTemplate(template)
        }
        grouped.locale = locale
        grouped.numberStyle = .decimal
        cash.locale = grouped.locale
        cash.numberStyle = .currency
    }

    static func useSystemTimeZone() {
        client_time_zone_prepare {
            NSTimeZone.resetSystemTimeZone()
            NSTimeZone.default = .current
            _ = TimeZone.current
        }
    }

    private func date(_ timestamp: Int32) -> Date { Date(timeIntervalSince1970: Double(timestamp)) }

    func text(_ key: String, _ arguments: String...) -> String {
        arguments.isEmpty ? strings.localized(key) : strings.formatted(key, arguments.map { .string($0) }) ?? strings.localized(key)
    }

    func text(_ key: String, _ number: Int) -> String { strings.formatted(key, [.int(number)]) ?? strings.localized(key) }

    func album(photos: Int, videos: Int) -> String {
        var parts: [String] = []
        if photos > 0 { parts.append(strings.formatted("PeerInfo.MediaList.Photos", [.int(photos)]) ?? text("Chat.List.Photo")) }
        if videos > 0 { parts.append(strings.formatted("PeerInfo.MediaList.Videos", [.int(videos)]) ?? text("Chat.List.Video")) }
        return parts.joined(separator: ", ")
    }

    private func counted(_ key: String, _ count: Int) -> String {
        (strings.formatted(key, [.int(count)]) ?? "").replacingOccurrences(of: String(count), with: grouped.string(from: NSNumber(value: count)) ?? String(count))
    }

    func brief(_ count: Int) -> String {
        guard count >= 1000 else { return String(count) }
        let (size, unit): (Int, String) = count >= 1_000_000 ? (1_000_000, "M") : (1000, "K"), tenths = count * 10 / size
        return tenths % 10 == 0 || tenths >= 1000 ? "\(tenths / 10)\(unit)" : "\(tenths / 10).\(tenths % 10)\(unit)"
    }

    func votes(_ poll: ChatPollRules) -> String {
        let key = "Chat.\(poll.isQuiz ? "Quiz" : "Poll").TotalVotes"
        return poll.total > 0 ? counted(poll.isQuiz ? key : key + "1", poll.total) : text(key + (poll.poll.isClosed ? "ResultEmpty" : "Empty"))
    }

    func kind(_ poll: ChatPollRules) -> String {
        text("Chat.Poll.Type." + (poll.poll.isClosed ? "Closed" : (poll.poll.publicity == .public ? "" : "Anonymous") + (poll.isQuiz ? "Quiz" : poll.poll.publicity == .public ? "Public" : "")))
    }

    func clock(_ timestamp: Int32) -> String { time.string(from: date(timestamp)) }

    func brief(_ timestamp: Int32) -> String {
        let at = date(timestamp), calendar = Calendar.current
        if calendar.isDateInToday(at) { return time.string(from: at) }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: at), to: calendar.startOfDay(for: Date())).day ?? 0
        return (days < 7 ? weekday : short).string(from: at)
    }

    func heading(_ timestamp: Int32) -> String {
        let at = date(timestamp)
        if Calendar.current.isDateInToday(at) { return text("Date.Today") }
        return (Calendar.current.isDate(at, equalTo: Date(), toGranularity: .year) ? day : year).string(from: at)
    }

    func planned(_ timestamp: Int32) -> String {
        if timestamp == scheduleWhenOnlineTimestamp { return text("Chat.Date.ScheduledUntilOnline") }
        return Calendar.current.isDateInToday(date(timestamp)) ? text("Chat.Date.ScheduledForToday") : text("Chat.Date.ScheduledFor", heading(timestamp))
    }

    func title(_ peer: Peer?) -> String {
        guard let peer else { return text("Peer.DeletedUser") }
        if peer.id == account { return text("Peer.SavedMessages") }
        let title = EnginePeer(peer).displayTitle(strings: strings)
        return title.isEmpty ? text("Peer.DeletedUser") : title
    }

    func isGroup(_ peer: Peer?) -> Bool {
        if let channel = peer as? TelegramChannel, case .group = channel.info { return true }
        return peer is TelegramGroup
    }

    func person(_ peer: Peer?) -> String { peer.map { EnginePeer($0).displayTitle(strings: strings) }.flatMap { $0.isEmpty ? nil : $0 } ?? text("Peer.DeletedUser") }

    func sender(_ peer: Peer) -> String { peer.id == account ? text("ChatList.You") : person(peer) }

    func actor(_ peer: Peer?) -> String { peer?.id == account ? text("Chat.Service.You") : person(peer) }

    func span(_ seconds: Int32) -> String {
        if let name = [86_400: "Day1", 604_800: "Week1", 2_592_000: "Month1", 2_678_400: "Month1"][seconds] { return text("AutoremoveMessages." + name).lowercased() }
        for (name, size) in [("Years", 31_536_000), ("Months", 2_592_000), ("Weeks", 604_800), ("Days", 86_400), ("Hours", 3600), ("Minutes", 60)] as [(String, Int32)] where seconds >= size {
            return strings.formatted("Timer.\(name)", [.int(Int(seconds / size))]) ?? ""
        }
        return strings.formatted("Timer.Seconds", [.int(Int(seconds))]) ?? ""
    }

    func money(_ amount: Int64, _ currency: String) -> String {
        if currency == "XTR" { return counted("Star.List.Item.Count", Int(amount)) }
        if currency == "TON" { return formatTonAmountText(amount) + " TON" }
        cash.currencyCode = currency
        let digits = events.fractions[currency] ?? 2
        (cash.minimumFractionDigits, cash.maximumFractionDigits) = (digits, digits)
        return cash.string(from: NSDecimalNumber(mantissa: amount.magnitude, exponent: Int16(-digits), isNegative: amount < 0)) ?? "\(amount) \(currency)"
    }

    func price(_ amount: CurrencyAmount) -> String { money(amount.amount.value, amount.currency == .ton ? "TON" : "XTR") }

    func grams(_ amount: Int64) -> String {
        let value = formatTonAmountText(amount, maxDecimalPositions: 3)
        return text(value == "1" ? "TonAmountFormat.Gram" : "TonAmountFormat.Grams", value)
    }

    func bytes(_ size: Int64) -> String {
        var value = Double(max(0, size)), units = ["B", "KB", "MB", "GB", "TB"][...]
        while units.count > 1, value >= 1024 || (Double(String(format: "%.1f", value)) ?? 0) >= 1024 {
            value /= 1024
            units.removeFirst()
        }
        return String(format: value == value.rounded() ? "%.0f " : "%.1f ", value) + (units.first ?? "")
    }

    func length(_ seconds: Int32) -> String {
        let hours = seconds / 3600, minutes = seconds / 60 % 60, remainder = seconds % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, remainder) : "\(minutes):" + (remainder < 10 ? "0" : "") + String(remainder)
    }

    func length(_ seconds: Double) -> String { length(Int32(min(max(0, seconds.rounded()), 359_999))) }

    func service(_ message: Message) -> String? { event(message)?.line }

    func event(_ message: Message) -> ClientEvent? {
        guard let action = message.media.lazy.compactMap({ $0 as? TelegramMediaAction }).first?.action else { return nil }
        return worded(action, message).map { ClientEvent($0) } ?? composed(action, message) ?? ClientEvent(text("ChatList.UnsupportedMessage"))
    }

    private func worded(_ action: TelegramMediaActionType, _ message: Message) -> String? {
        let author = actor(message.author), own = message.author?.id == account
        let group = isGroup(message.peers[message.id.peerId]), channel = !group && message.peers[message.id.peerId] is TelegramChannel
        func names(_ ids: [PeerId]) -> String { ids.map { actor(message.peers[$0]) }.joined(separator: ", ") }
        switch action {
        case let .addedMembers(ids): return ids == [message.author?.id] ? text("Chat.Service.Group.AddedSelf", author) : text("Chat.Service.Group.AddedMembers1", author, names(ids))
        case let .removedMembers(ids): return ids == [message.author?.id] ? text("Chat.Service.Group.RemovedSelf", author) : text("Chat.Service.Group.RemovedMembers1", author, names(ids))
        case .pinnedMessageUpdated:
            let pinned = message.attributes.lazy.compactMap { $0 as? ReplyMessageAttribute }.first.flatMap { message.associatedMessages[$0.messageId] }
            return text("Chat.Service.Group.UpdatedPinnedMessage1", author, pinned.map { brief($0) } ?? text("Messages.DeletedMessage"))
        case let .messageAutoremoveTimeoutUpdated(period, _):
            if group || channel {
                let key = "Chat.Service." + (channel ? "Channel." : "Group.")
                return period > 0 ? text(key + "SetTimer", span(period)) : text(key + "DisabledTimer")
            }
            if own { return period > 0 ? text("Chat.Service.SecretChat.SetTimer.Self1", span(period)) : text("Chat.Service.SecretChat.DisabledTimer.Self1") }
            return period > 0 ? text("Chat.Service.SecretChat.SetTimer1", author, span(period)) : text("Chat.Service.SecretChat.DisabledTimer1", author)
        case let .phoneCall(_, reason, duration, video):
            let key = video ? "ChatList.Service.VideoCall." : "ChatList.Service.Call."
            if let duration, duration > 0 { return text(key + (own ? "outgoing" : "incoming"), length(duration)) }
            return text(key + (own || reason != .missed ? "Cancelled" : "Missed"))
        case let .customText(value, _, _): return value
        case let .groupPhoneCall(_, _, scheduled, duration):
            if let duration {
                if channel { return text("Chat.Service.VoiceChatFinished.Channel1", length(duration)) }
                return own ? text("Chat.Service.VoiceChatFinishedYou", length(duration)) : text("Chat.Service.VoiceChatFinished", author, length(duration))
            }
            if let scheduled {
                let at = heading(scheduled) + ", " + clock(scheduled)
                return channel ? text("ChatList.Service.VoiceChatScheduled.Channel1", at) : own ? text("ChatList.Service.VoiceChatScheduledYou", author, at) : text("ChatList.Service.VoiceChatScheduled", author, at)
            }
            return channel ? text("ChatList.Service.VoiceChatStarted.Channel1") : own ? text("ChatList.Service.VoiceChatStartedYou") : text("ChatList.Service.VoiceChatStarted", author)
        case let .inviteToGroupPhoneCall(_, _, ids):
            if own { return text("ChatList.Service.VoiceChatInvitationByYou", names(ids)) }
            return ids == [account] ? text("ChatList.Service.VoiceChatInvitationForYou", author) : text("ChatList.Service.VoiceChatInvitation", author, names(ids))
        case .historyCleared: return ""
        default: return nil
        }
    }

    private func brief(_ message: Message) -> String {
        let line = preview(message).replacingOccurrences(of: "\n", with: " ")
        return line.count > 40 ? line.prefix(40) + "…" : line
    }

    func kind(_ peer: Peer?) -> String { peer is TelegramGroup ? "group" : isGroup(peer) ? "supergroup" : peer is TelegramChannel ? "channel" : "user" }

    func birthday(_ birthday: TelegramBirthday) -> String {
        let at = Calendar(identifier: .gregorian).date(from: DateComponents(year: Int(birthday.year ?? 2000), month: Int(birthday.month), day: Int(birthday.day))) ?? Date()
        return (birthday.year == nil ? day : year).string(from: at)
    }

    func isOnline(_ view: PeerView) -> Bool {
        guard let peer = peerViewMainPeer(view), peer.id != account, case let .present(until)? = (view.peerPresences[peer.id] as? TelegramUserPresence)?.status else { return false }
        return until > Int32(Date().timeIntervalSince1970)
    }

    func seen(_ view: PeerView) -> String {
        guard let peer = peerViewMainPeer(view), peer.id != account, case .present? = (view.peerPresences[peer.id] as? TelegramUserPresence)?.status else { return "" }
        return isOnline(view) ? "online" : "offline"
    }

    func presence(_ view: PeerView, _ peer: Peer) -> String {
        if (peer as? TelegramUser)?.botInfo != nil { return text("Presence.bot") }
        return peer.id == account ? text("Peer.Status.online") : presence(view.peerPresences[peer.id] as? TelegramUserPresence)
    }

    func status(_ view: PeerView) -> String {
        guard let peer = peerViewMainPeer(view), peer.id != account else { return "" }
        if let group = peer as? TelegramGroup { return counted("Peer.Status.Member", group.participantCount) }
        if let channel = peer as? TelegramChannel {
            guard let count = (view.cachedData as? CachedChannelData)?.participantsSummary.memberCount else { return text(isGroup(channel) ? "Peer.Status.group" : "Peer.Status.channel") }
            return counted(isGroup(channel) ? "Peer.Status.Member" : "Peer.Status.Subscribers", Int(count))
        }
        if (peer as? TelegramUser)?.botInfo != nil { return text("Presence.bot") }
        return presence(view.peerPresences[peer.id] as? TelegramUserPresence)
    }

    func presence(_ presence: TelegramUserPresence?) -> String {
        switch presence?.status {
        case let .present(until):
            let gone = Int(Date().timeIntervalSince1970) - Int(until)
            if gone < 0 { return text("Peer.Status.online") }
            if gone < 60 { return text("Peer.Status.justNow") }
            if gone < 3600 { return strings.formatted("Peer.Status.minAgo", [.int(gone / 60)]) ?? "" }
            let at = date(until), today = Calendar.current.isDateInToday(at)
            guard today || Calendar.current.isDateInYesterday(at) else { return text("Time.last_seen") + " " + seen.string(from: at) }
            return text("Peer.Status.LastSeenAt", text(today ? "Peer.Status.Today" : "Peer.Status.Yesterday"), time.string(from: at))
        case .lastWeek: return text("Peer.Status.lastWeek")
        case .lastMonth: return text("Peer.Status.lastMonth")
        case .recently: return text("Peer.Status.recently")
        default: return text("Peer.Status.longTimeAgo")
        }
    }

    func activity(_ active: [(Peer?, PeerInputActivity)], group: Bool) -> String {
        guard let (peer, first) = active.first(where: { Self.verb($0.1) != nil }), let verb = Self.verb(first) else { return "" }
        guard group else { return text("Peer.Activity.User." + verb) }
        if active.count == 2, let other = Self.verb(active[1].1), other != verb {
            return active.map { peer, _ in
                if let name = (peer as? TelegramUser)?.firstName, !name.isEmpty { return name }
                return person(peer)
            }.joined(separator: ", ")
        }
        let others = active.count - 1
        return others > 0 ? text("Peer.Activity.Chat.Multi.\(verb)1", person(peer), String(others)) : text("Peer.Activity.Chat." + verb, person(peer))
    }

    private static func verb(_ activity: PeerInputActivity) -> String? {
        switch activity {
        case .typingText: return "TypingText"
        case .uploadingFile: return "SendingFile"
        case .recordingVoice: return "RecordingAudio"
        case .uploadingPhoto: return "SendingPhoto"
        case .uploadingVideo, .uploadingInstantVideo: return "SendingVideo"
        case .playingGame: return "PlayingGame"
        case .recordingInstantVideo: return "RecordingVideo"
        case .choosingSticker: return "ChoosingSticker"
        case .speakingInGroupCall, .interactingWithEmoji, .seeingEmojiInteraction: return nil
        }
    }

    func media(_ message: Message) -> String? {
        for media in message.media {
            switch media {
            case is TelegramMediaImage: return text(message.containsSecretMedia ? "ChatList.Service.DestructingPhoto" : "Chat.List.Photo")
            case let file as TelegramMediaFile:
                if file.isSticker || file.isAnimatedSticker || file.isVideoSticker { return text("Chat.List.Sticker", "").trimmingCharacters(in: .whitespaces) }
                if file.isVoice { return text("Chat.List.Voice") }
                if file.isInstantVideo { return text("Chat.List.InstantVideo") }
                if file.isVideo, message.containsSecretMedia { return text("ChatList.Service.DestructingVideo") }
                if file.isAnimated { return text("Chat.List.GIF") }
                if file.isVideo { return text("Chat.List.Video") }
                for case let .Audio(false, _, title, performer, _) in file.attributes {
                    let names = [title, performer].compactMap { $0 }.filter { !$0.allSatisfy(\.isWhitespace) }
                    return "🎵 " + (names.isEmpty ? file.fileName ?? "" : names.joined(separator: " - "))
                }
                return file.fileName ?? text("ChatList.UnsupportedMessage")
            case let expired as TelegramMediaExpiredContent:
                switch expired.data {
                case .image: return text("ServiceMessage.ExpiredPhoto")
                case .file: return text("ServiceMessage.ExpiredVideo")
                case .voiceMessage: return text("ServiceMessage.ExpiredVoiceMessage")
                case .videoMessage: return text("ServiceMessage.ExpiredVideoMessage")
                }
            case is TelegramMediaMap: return text("Chat.List.Map")
            case is TelegramMediaContact: return text("Chat.List.Contact")
            case let poll as TelegramMediaPoll: return "📊 " + poll.text
            case let todo as TelegramMediaTodo: return "☑️ " + todo.text
            case let game as TelegramMediaGame: return "🎮 " + game.title
            case let dice as TelegramMediaDice: return dice.emoji
            case let invoice as TelegramMediaInvoice: return invoice.title
            case is TelegramMediaGiveaway: return message.forwardInfo?.author.map { text("Message.GiveawayStartedOther", person($0)) } ?? text("Message.GiveawayStarted")
            case is TelegramMediaGiveawayResults: return text("Message.GiveawayResult")
            case let story as TelegramMediaStory:
                guard story.isMention else { return text("ChatList.Story") }
                return text("Chat.Service.StoryMentioned" + (message.flags.contains(.Incoming) ? "" : ".You"), person(message.peers[message.id.peerId]))
            case is TelegramMediaWebpage, is TelegramMediaAction: continue
            default: return text("ChatList.UnsupportedMessage")
            }
        }
        return nil
    }

    func preview(_ message: Message) -> String {
        if let service = service(message) { return service }
        let shown = message.containsSecretMedia ? "" : veiled(message)
        guard let media = media(message) else { return shown.isEmpty ? text("ChatList.UnsupportedMessage") : shown }
        return shown.isEmpty ? media : media + ", " + shown
    }

    func veiled(_ text: String, _ entities: [MessageTextEntity]) -> String {
        entities.reduce(text) { $1.type == .Spoiler ? $0.spoiler(NSRange($1.range)) : $0 }
    }

    func veiled(_ message: Message) -> String {
        let shown = veiled(message.text, message.textEntitiesAttribute?.entities ?? []), chat = message.id.peerId
        guard message.id.namespace == Namespaces.Message.Cloud, chat.isTelegramNotifications || chat.isVerificationCodes else { return shown }
        return loginCodeRanges(in: shown).reduce(shown) { $0.spoiler($1) }
    }
}

extension EnginePeer {
    func displayTitle(strings: Environment) -> String {
        switch self {
        case let .user(user): return [user.firstName, user.lastName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        case let .legacyGroup(group): return group.title
        case let .channel(channel): return channel.title
        default: return ""
        }
    }
}

extension TelegramPeerNotificationSettings {
    var isMuted: Bool {
        guard case let .muted(until) = muteState else { return false }
        return until > Int32(Date().timeIntervalSince1970)
    }
}

extension SystemLanguage {
    var documents: Locale { Locale(identifier: formatsIdentifier + "-u-hc-h23") }
}

extension Environment {
    private static let locale = SystemLanguage.current.documents
    var loomLocale: Locale { Self.locale }
}
