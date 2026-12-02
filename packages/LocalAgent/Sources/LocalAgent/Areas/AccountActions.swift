import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext

public protocol LocalAgentAccountEnvironment: AnyObject {
    func myProfile() -> [String: Any]?
    func updateProfile(firstName: String?, lastName: String?, bio: String?) -> String?
    func setBirthday(day: Int, month: Int, year: Int?) -> String?
    func removeBirthday() -> String?
    func sessions() -> [[String: Any]]?
    func privacySettings() -> [String: String]?
    func setPrivacy(_ key: String, audience: String) -> String?
    func starsBalance() -> Int64?
    func notificationSettings() -> [String: Any]?
    func setNotifications(scope: String?, enabled: Bool?, previews: Bool?, contactsJoined: Bool?) -> String?
    func setPhoto(_ file: LocalAgentFile, for chat: LocalAgentChat?) -> String?
}

public extension LocalAgentAccountEnvironment {
    func myProfile() -> [String: Any]? {
        return nil
    }

    func updateProfile(firstName: String?, lastName: String?, bio: String?) -> String? {
        return "editing the profile is not supported here"
    }

    func setBirthday(day: Int, month: Int, year: Int?) -> String? {
        return "birthdays are not supported here"
    }

    func removeBirthday() -> String? {
        return "birthdays are not supported here"
    }

    func sessions() -> [[String: Any]]? {
        return nil
    }

    func privacySettings() -> [String: String]? {
        return nil
    }

    func setPrivacy(_ key: String, audience: String) -> String? {
        return "changing privacy is not supported here"
    }

    func starsBalance() -> Int64? {
        return nil
    }

    func notificationSettings() -> [String: Any]? {
        return nil
    }

    func setNotifications(scope: String?, enabled: Bool?, previews: Bool?, contactsJoined: Bool?) -> String? {
        return "notification settings are not supported here"
    }

    func setPhoto(_ file: LocalAgentFile, for chat: LocalAgentChat?) -> String? {
        return "changing photos is not supported here"
    }
}

extension LocalAgentActionDispatcher {
    func performAccount(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "my_profile":
            return confirmIfNeeded(rule, request(L.account.actionsSeeProfile)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let profile = self.environment.myProfile() else {
                    return .failure(.failed(L.account.actionsProfileLoadFailed))
                }
                return .success(profile)
            }
        case "update_profile":
            let first = LocalAgentActionDispatcher.string(params["first_name"])
            let last = params["last_name"] as? String
            let bio = params["bio"] as? String
            let birthdayText = (params["birthday"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let birthday = birthdayText.flatMap { $0.isEmpty ? nil : LocalAgentActionDispatcher.birthday($0) }
            guard first != nil || last != nil || bio != nil || birthdayText != nil else {
                return .failure(.invalid("pass first_name, last_name, bio or birthday"))
            }
            if let bio, bio.count > 140 {
                return .failure(.invalid("bio is at most 140 characters"))
            }
            if let birthdayText, !birthdayText.isEmpty, birthday == nil {
                return .failure(.invalid("birthday is MM-DD or YYYY-MM-DD, e.g. 1990-04-23"))
            }
            let changes = [first.map { L.account.actionsFirstName($0) }, last.map { L.account.actionsLastName($0) }, bio.map { L.account.actionsBio($0) }, birthdayText.map { L.account.actionsBirthday($0.isEmpty ? L.account.actionsBirthdayRemoved : $0) }].compactMap { $0 }.joined(separator: "\n")
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: L.account.actionsEditProfile, text: L.account.actionsChangeProfile(changes), actionTitle: L.account.actionsSave)).flatMap { () -> Result<Any, LocalAgentActionError> in
                if first != nil || last != nil || bio != nil, let problem = self.environment.updateProfile(firstName: first, lastName: last, bio: bio) {
                    return .failure(.failed(problem))
                }
                if let birthdayText {
                    let problem = birthday.map { self.environment.setBirthday(day: $0.day, month: $0.month, year: $0.year) } ?? self.environment.removeBirthday()
                    if let problem {
                        return .failure(.failed(problem))
                    }
                }
                return .success(["updated": true])
            }
        case "active_sessions":
            return confirmIfNeeded(rule, request(L.account.actionsSeeDevices)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let sessions = self.environment.sessions() else {
                    return .failure(.failed(L.account.actionsSessionsLoadFailed))
                }
                return .success(["sessions": sessions, "note": "To log out a device, the user does it in Settings → Devices."])
            }
        case "privacy_settings":
            return confirmIfNeeded(rule, request(L.account.actionsSeePrivacy)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let settings = self.environment.privacySettings() else {
                    return .failure(.failed(L.account.actionsPrivacySettingsLoadRetry))
                }
                return .success(settings)
            }
        case "set_privacy":
            if let key = LocalAgentActionDispatcher.string(params["setting"]), LocalAgentActionDispatcher.globalPrivacyKeys.contains(key) {
                return performGlobalPrivacy(key: key, params: params, rule: rule)
            }
            guard let key = LocalAgentActionDispatcher.string(params["setting"]), LocalAgentActionDispatcher.privacyKeys[key] != nil else {
                return .failure(.invalid("setting is one of \((LocalAgentActionDispatcher.privacyKeys.keys.sorted() + LocalAgentActionDispatcher.globalPrivacyKeys).joined(separator: ", "))"))
            }
            guard let audience = LocalAgentActionDispatcher.string(params["audience"]), ["everybody", "contacts", "nobody"].contains(audience) else {
                return .failure(.invalid("audience is everybody, contacts or nobody"))
            }
            let label = LocalAgentActionDispatcher.privacyKeys[key] ?? key
            let text = L.account.actionsChangePrivacyAudience(label, audience == "contacts" ? L.account.actionsYourContacts : audience)
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: L.account.actionsChangePrivacy, text: text, actionTitle: L.account.actionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
                if let error = self.environment.setPrivacy(key, audience: audience) {
                    return .failure(.failed(error))
                }
                return .success(["setting": key, "audience": audience])
            }
        case "stars_balance":
            return confirmIfNeeded(rule, request(L.account.actionsSeeStarsBalance)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let balance = self.environment.starsBalance() else {
                    return .failure(.failed(L.account.actionsStarsBalanceLoadFailed))
                }
                return .success(["stars": Int(balance)])
            }
        case "notification_settings":
            return confirmIfNeeded(rule, request(L.account.actionsSeeNotifications)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let settings = self.environment.notificationSettings() else {
                    return .failure(.failed(L.account.actionsNotificationsLoadFailed))
                }
                return .success(settings)
            }
        case "set_notifications":
            if params["chat"] != nil {
                return .failure(.invalid("set_notifications changes every chat of a kind; for one chat use chat_settings (notify_previews, notify_sound, story_alerts) or mute_chat"))
            }
            let scope = LocalAgentActionDispatcher.string(params["scope"])
            if let scope, !["private", "groups", "channels"].contains(scope) {
                return .failure(.invalid("scope is private, groups or channels"))
            }
            let enabled = params["enabled"] as? Bool
            let previews = params["previews"] as? Bool
            let contactsJoined = params["contacts_joined"] as? Bool
            guard (scope != nil && (enabled != nil || previews != nil)) || contactsJoined != nil else {
                return .failure(.invalid("pass scope with enabled and/or previews, or contacts_joined"))
            }
            let parts = [enabled.map { L.account.actionsNotifications($0 ? L.account.actionsTurnOn : L.account.actionsTurnOff, scope ?? "") }, previews.map { L.account.actionsPreviews($0 ? L.account.actionsShow : L.account.actionsHide, scope ?? "") }, contactsJoined.map { L.account.actionsContactAlerts($0 ? L.account.actionsTurnOn : L.account.actionsTurnOff) }].compactMap { $0 }
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: L.account.actionsChangeNotifications, text: L.account.actionsNotificationChanges(parts.joined(separator: L.account.actionsAnd)), actionTitle: L.account.actionsChange)).flatMap {
                self.environment.setNotifications(scope: scope, enabled: enabled, previews: previews, contactsJoined: contactsJoined).map { .failure(.failed($0)) } ?? .success(["changed": parts])
            }
        case "set_photo":
            guard let data = LocalAgentFileTransfer.bytes(params["data"]), !data.isEmpty else {
                return .failure(.invalid("the image is missing or empty; pass path to a JPEG or PNG in your VM"))
            }
            guard data.count <= 10 * 1024 * 1024 else {
                return .failure(.invalid("the image is at most 10 MB"))
            }
            let name = LocalAgentActionDispatcher.fileName(params["name"] ?? params["path"])
            guard LocalAgentFile.kind(for: name) == .photo else {
                return .failure(.invalid("set_photo takes a JPEG or PNG image"))
            }
            let target: Result<LocalAgentChat?, LocalAgentActionError> = params["chat"] == nil ? .success(nil) : administeredChat(params, permissions: permissions).map { Optional($0) }
            return target.flatMap { chat in
                let whose = chat.map { "“\($0.title)”" } ?? "your profile"
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L.account.actionsChangePhoto, text: L.account.actionsSetPhoto(name, whose), actionTitle: L.account.actionsChange)).flatMap {
                    self.environment.setPhoto(LocalAgentFile(name: name, data: data, kind: .photo), for: chat).map { .failure(.failed($0)) } ?? .success(["photo": name, "chat": chat?.json ?? "me"])
                }
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    func myProfile() -> [String: Any]? {
        guard let user = wait(context.account.postbox.transaction { $0.getPeer(self.context.peerId) as? TelegramUser }).flatMap({ $0 }) else {
            return nil
        }
        var object: [String: Any] = ["id": String(user.id.toInt64()), "first_name": user.firstName ?? "", "last_name": user.lastName ?? "", "premium": user.isPremium]
        if let username = user.addressName {
            object["username"] = "@" + username
        }
        if let phone = user.phone {
            object["phone"] = "+" + phone
        }
        if let about = wait(context.engine.data.get(TelegramEngine.EngineData.Item.Peer.AboutText(id: user.id)))?.knownValue.flatMap({ $0 }), !about.isEmpty {
            object["bio"] = about
        }
        if let birthday = wait(context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Birthday(id: user.id))).flatMap({ $0 }) {
            object["birthday"] = (birthday.year.map { String(format: "%04d-", $0) } ?? "") + String(format: "%02d-%02d", birthday.month, birthday.day)
        }
        if let status = user.emojiStatus {
            var emojiStatus: [String: Any] = ["id": String(status.fileId)]
            if case let .starGift(_, _, title, slug, _, _, _, _, _) = status.content {
                emojiStatus["gift"] = title
                emojiStatus["slug"] = slug
            }
            if let until = status.expirationDate {
                emojiStatus["until"] = Int(until)
            }
            object["emoji_status"] = emojiStatus
        }
        return object
    }

    func updateProfile(firstName: String?, lastName: String?, bio: String?) -> String? {
        if firstName != nil || lastName != nil {
            guard let user = wait(context.account.postbox.transaction { $0.getPeer(self.context.peerId) as? TelegramUser }).flatMap({ $0 }) else {
                return "the profile didn't load"
            }
            if wait(context.engine.accountData.updateAccountPeerName(firstName: firstName ?? user.firstName ?? "", lastName: lastName ?? user.lastName ?? ""), timeout: 20) == nil {
                return "changing the name timed out"
            }
        }
        if let bio, case .some(.some) = finish(context.engine.accountData.updateAbout(about: bio.isEmpty ? nil : bio), timeout: 20) {
            return L.account.actionsBioRejected
        }
        return nil
    }

    func setBirthday(day: Int, month: Int, year: Int?) -> String? {
        if case .some(.some) = finish(context.engine.accountData.updateBirthday(birthday: TelegramBirthday(day: Int32(day), month: Int32(month), year: year.map(Int32.init))), timeout: 20) {
            return L.account.actionsBirthdayRejected
        }
        return nil
    }

    func removeBirthday() -> String? {
        if case .some(.some) = finish(context.engine.accountData.updateBirthday(birthday: nil), timeout: 20) {
            return L.account.actionsBirthdayRemovalRejected
        }
        return nil
    }

    func sessions() -> [[String: Any]]? {
        let engine = context.engine
        guard let sessions = makeOnMain({ engine.privacy.activeSessions() }) else {
            return nil
        }
        guard let state = wait(sessions.state |> filter { !$0.isLoadingMore && !$0.sessions.isEmpty }, timeout: 20) else {
            return nil
        }
        let formatter = ISO8601DateFormatter()
        return state.sessions.map { session in
            ["app": "\(session.appName) \(session.appVersion)", "device": session.deviceModel, "platform": "\(session.platform) \(session.systemVersion)".trimmingCharacters(in: .whitespaces), "location": [session.region, session.country].filter { !$0.isEmpty }.joined(separator: ", "), "ip": session.ip, "last_active": formatter.string(from: Date(timeIntervalSince1970: TimeInterval(session.activityDate))), "created": formatter.string(from: Date(timeIntervalSince1970: TimeInterval(session.creationDate))), "current": session.isCurrent]
        }
    }

    func setPrivacy(_ key: String, audience: String) -> String? {
        guard let settings = wait(context.engine.privacy.requestAccountPrivacySettings(), timeout: 20) else {
            return L.account.actionsPrivacySettingsLoadFailed
        }
        guard let (current, type) = TelegramAgentEnvironment.privacyRule(key, in: settings) else {
            return L.account.actionsUnknownPrivacySetting
        }
        var enableFor: [PeerId: SelectivePrivacyPeer] = [:]
        var disableFor: [PeerId: SelectivePrivacyPeer] = [:]
        var premium = false
        var bots = false
        var closeFriends = false
        switch current {
        case let .enableEveryone(disabled):
            disableFor = disabled
        case let .enableContacts(enabled, disabled, enableForPremium, enableForBots):
            (enableFor, disableFor, premium, bots) = (enabled, disabled, enableForPremium, enableForBots)
        case let .disableEveryone(enabled, enableForCloseFriends, enableForPremium, enableForBots):
            (enableFor, closeFriends, premium, bots) = (enabled, enableForCloseFriends, enableForPremium, enableForBots)
        }
        let next: SelectivePrivacySettings
        switch audience {
        case "everybody": next = .enableEveryone(disableFor: disableFor)
        case "contacts": next = .enableContacts(enableFor: enableFor, disableFor: disableFor, enableForPremium: premium, enableForBots: bots)
        default: next = .disableEveryone(enableFor: enableFor, enableForCloseFriends: closeFriends, enableForPremium: premium, enableForBots: bots)
        }
        let done = context.engine.privacy.updateSelectiveAccountPrivacySettings(type: type, settings: next) |> map { true }
        return wait(done, timeout: 20) == nil ? L.account.actionsPrivacySaveFailed : nil
    }

    func privacySettings() -> [String: String]? {
        guard let settings = wait(context.engine.privacy.requestAccountPrivacySettings(), timeout: 20) else {
            return nil
        }
        let describe: (SelectivePrivacySettings) -> String = TelegramAgentEnvironment.privacy
        return [
            "phone_number": describe(settings.phoneNumber),
            "last_seen": describe(settings.presence),
            "profile_photo": describe(settings.profilePhoto),
            "bio": describe(settings.bio),
            "birthday": describe(settings.birthday),
            "forwards": describe(settings.forwards),
            "calls": describe(settings.voiceCalls),
            "voice_messages": describe(settings.voiceMessages),
            "group_invites": describe(settings.groupInvitations),
            "account_self_destructs_after_days": String(settings.accountRemovalTimeout / (24 * 3600)),
            "messages": describeGlobalPrivacy(settings.globalSettings).messagesText,
            "gifts": describeGlobalPrivacy(settings.globalSettings).giftsText
        ]
    }

    func starsBalance() -> Int64? {
        let engine = context.engine
        guard let stars = makeOnMain({ engine.payments.peerStarsContext() }) else {
            return nil
        }
        let balance = wait(stars.state |> filter { $0 != nil }, timeout: 20).flatMap { $0 }?.balance.value
        withExtendedLifetime(stars) {}
        return balance
    }

    func notificationSettings() -> [String: Any]? {
        return wait(context.account.postbox.transaction { transaction -> [String: Any] in
            let settings = transaction.getPreferencesEntry(key: PreferencesKeys.globalNotifications)?.get(GlobalNotificationSettings.self)?.effective ?? GlobalNotificationSettingsSet.defaultSettings
            let describe: (MessageNotificationSettings) -> [String: Any] = { ["enabled": $0.enabled, "previews": $0.displayPreviews] }
            let source: (PeerReactionNotificationSettings.Sources) -> String = { value in
                switch value {
                case .nobody:
                    return "nobody"
                case .contacts:
                    return "contacts"
                case .everyone:
                    return "everyone"
                }
            }
            let reactions: [String: Any] = ["messages": source(settings.reactionSettings.messages), "stories": source(settings.reactionSettings.stories), "show_sender": settings.reactionSettings.hideSender != .hide]
            return ["private": describe(settings.privateChats), "groups": describe(settings.groupChats), "channels": describe(settings.channels), "contacts_joined": settings.contactsJoined, "reactions": reactions, "note": "Per-chat exceptions are changed with mute_chat; set_reaction_notifications changes who notifies you with reactions."]
        })
    }

    func setNotifications(scope: String?, enabled: Bool?, previews: Bool?, contactsJoined: Bool?) -> String? {
        let update = updateGlobalNotificationSettingsInteractively(postbox: context.account.postbox) { current in
            var settings = current
            let apply: (inout MessageNotificationSettings) -> Void = { value in
                if let enabled {
                    value.enabled = enabled
                }
                if let previews {
                    value.displayPreviews = previews
                }
            }
            switch scope {
            case "private":
                apply(&settings.privateChats)
            case "groups":
                apply(&settings.groupChats)
            case "channels":
                apply(&settings.channels)
            default:
                break
            }
            if let contactsJoined {
                settings.contactsJoined = contactsJoined
            }
            return settings
        }
        return wait(update) == nil ? "changing notifications timed out" : nil
    }

    func setPhoto(_ file: LocalAgentFile, for chat: LocalAgentChat?) -> String? {
        guard AppActions.isRegistered(.localAgentSetPhoto) else {
            return "changing photos isn't available"
        }
        var peerId: PeerId?
        if let chat {
            guard let id = self.peerId(chat) else {
                return "unknown chat"
            }
            peerId = id
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("agent-files/\(UUID().uuidString)", isDirectory: true)
        let url = folder.appendingPathComponent(file.name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try file.data.write(to: url)
        } catch {
            return "could not stage the image"
        }
        defer {
            DispatchQueue.global().asyncAfter(deadline: .now() + 600) {
                try? FileManager.default.removeItem(at: folder)
            }
        }
        guard let signal = AppActions.perform(.localAgentSetPhoto, context, (peerId, url.path)) else {
            return "changing photos isn't available"
        }
        switch wait(signal, timeout: 90) {
        case .some(true):
            return nil
        case .some(false):
            return L.account.actionsPhotoRejected
        case .none:
            return "uploading the photo timed out"
        }
    }
}

extension LocalAgentActionDispatcher {
    static func birthday(_ text: String) -> (day: Int, month: Int, year: Int?)? {
        let parts = text.split(separator: "-").map { Int($0) }
        guard parts.allSatisfy({ $0 != nil }), parts.count == 2 || parts.count == 3 else {
            return nil
        }
        let numbers = parts.compactMap { $0 }
        let year = numbers.count == 3 ? numbers[0] : nil
        let month = numbers[numbers.count - 2]
        let day = numbers[numbers.count - 1]
        let days = [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard (1 ... 12).contains(month), (1 ... days[month - 1]).contains(day) else {
            return nil
        }
        if let year, !(1900 ... Calendar.current.component(.year, from: Date())).contains(year) {
            return nil
        }
        return (day, month, year)
    }
}
