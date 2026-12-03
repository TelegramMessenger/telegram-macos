import Cocoa
import Postbox
import TGUIKit
import SwiftSignalKit
import TelegramCore
import InAppSettings
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils
import TelegramMediaUtils
import AlertsUI
import WallpaperUI
import InputDataUI
import LoomCore

enum SettingsSearchableItemIcon {
    case profile
    case proxy
    case savedMessages
    case calls
    case stickers
    case notifications
    case privacy
    case data
    case appearance
    case language
    case watch
    case wallet
    case passport
    case support
    case faq
}






enum SettingsSearchableItemPresentation {
    case push
    case modal
    case immediate
    case dismiss
}



struct SettingsSearchableItem<Context: AccountContextProtocol> {
    let id: SettingsSearchableItemId
    let title: String
    let alternate: [String]
    let icon: SettingsSearchableItemIcon
    let breadcrumbs: [String]
    let present: (Context, NavigationViewController?, @escaping (SettingsSearchableItemPresentation, ViewController?) -> Void) -> Void
}



func searchSettingsItems<Context: AccountContextProtocol>(items: [SettingsSearchableItem<Context>], query: String) -> [SettingsSearchableItem<Context>] {
    let queryTokens = stringTokens(query.lowercased())
    
    var result: [SettingsSearchableItem<Context>] = []
    for item in items {
        var string = item.title
        if !item.alternate.isEmpty {
            for alternate in item.alternate {
                let trimmed = alternate.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    string += " \(trimmed)"
                }
            }
        }
        if item.breadcrumbs.count > 1 {
            string += " \(item.breadcrumbs.suffix(from: 1).joined(separator: " "))"
        }
        
        let tokens = stringTokens(string)
        if matchStringTokens(tokens, with: queryTokens) {
            result.append(item)
        }
    }
    
    return result
}


private func synonyms(_ string: String?) -> [String] {
    if let string = string, !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return string.components(separatedBy: "\n")
    } else {
        return []
    }
}



private func stringTokens(_ string: String) -> [ValueBoxKey] {
    let nsString = string.folding(options: .diacriticInsensitive, locale: .current).lowercased() as NSString
    
    let flag = UInt(kCFStringTokenizerUnitWord)
    let tokenizer = CFStringTokenizerCreate(kCFAllocatorDefault, nsString, CFRangeMake(0, nsString.length), flag, CFLocaleCopyCurrent())
    var tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)
    var tokens: [ValueBoxKey] = []
    
    var addedTokens = Set<ValueBoxKey>()
    while tokenType != [] {
        let currentTokenRange = CFStringTokenizerGetCurrentTokenRange(tokenizer)
        
        if currentTokenRange.location >= 0 && currentTokenRange.length != 0 {
            let token = ValueBoxKey(length: currentTokenRange.length * 2)
            nsString.getCharacters(token.memory.assumingMemoryBound(to: unichar.self), range: NSMakeRange(currentTokenRange.location, currentTokenRange.length))
            if !addedTokens.contains(token) {
                tokens.append(token)
                addedTokens.insert(token)
            }
        }
        tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)
    }
    
    return tokens
}

private func matchStringTokens(_ tokens: [ValueBoxKey], with other: [ValueBoxKey]) -> Bool {
    if other.isEmpty {
        return false
    } else if other.count == 1 {
        let otherToken = other[0]
        for token in tokens {
            if otherToken.isPrefix(to: token) {
                return true
            }
        }
    } else {
        for otherToken in other {
            var found = false
            for token in tokens {
                if otherToken.isPrefix(to: token) {
                    found = true
                    break
                }
            }
            if !found {
                return false
            }
        }
        return true
    }
    return false
}


private func profileSearchableItems<Context: AccountContextProtocol>(context: Context, canAddAccount: Bool) -> [SettingsSearchableItem<Context>] {
    let icon: SettingsSearchableItemIcon = .profile
    
    let presentProfileSettings: (Context, @escaping (SettingsSearchableItemPresentation, ViewController?) -> Void, String) -> Void = { context, present, focus in
        let push: (ViewController) -> Void = { present(.push, $0) }
        if let controller = LoomScreens.controller("settings.editAccountInfo", context: context, state: ["focus": .string(focus)], native: ["push": push]) {
            push(controller)
        }
    }
    
    var items: [SettingsSearchableItem<Context>] = []
    items.append(SettingsSearchableItem(id: .profile(0), title: L.editAccount.title, alternate: synonyms(L.settingsSearch.synonymsEditProfileTitle), icon: icon, breadcrumbs: [], present: { context, _, present in
        presentProfileSettings(context, present, "")
    }))
    
    items.append(SettingsSearchableItem(id: .profile(1), title: L.accountSettings.bio, alternate: synonyms(L.settingsSearch.synonymsEditProfileTitle), icon: icon, breadcrumbs: [L.editAccount.title], present: { context, _, present in
        presentProfileSettings(context, present, "about")
    }))
    items.append(SettingsSearchableItem(id: .profile(2), title: L.editAccount.changeNumber, alternate: synonyms(L.settingsSearch.synonymsEditProfilePhoneNumber), icon: icon, breadcrumbs: [L.editAccount.title], present: { context, _, present in
        present(.push, LoomScreens.controller("settings.phone.intro", context: context))
    }))
    items.append(SettingsSearchableItem(id: .profile(3), title: L.editAccount.username, alternate: synonyms(L.settingsSearch.synonymsEditProfileUsername), icon: icon, breadcrumbs: [L.editAccount.title], present: { context, _, present in
        present(.push, LoomScreens.controller("settings.username", context: context))
    }))
    if canAddAccount {
        items.append(SettingsSearchableItem(id: .profile(4), title: L.editAccount.addAccount, alternate: synonyms(L.settingsSearch.synonymsEditProfileAddAccount), icon: icon, breadcrumbs: [L.editAccount.title], present: { context, _, present in
            let isTestingEnvironment = NSApp.currentEvent?.modifierFlags.contains(.command) == true
            context.sharedContext.beginNewAuth(testingEnvironment: isTestingEnvironment)
        }))
    }
    items.append(SettingsSearchableItem(id: .profile(5), title: L.editAccount.logout, alternate: synonyms(L.settingsSearch.synonymsEditProfileLogout), icon: icon, breadcrumbs: [L.editAccount.title], present: { context, _, _ in
        LoomScreens.open("settings.logout", context: context, presentation: .modal)
    }))
    return items
}



private func stickerSearchableItems<Context: AccountContextProtocol>(context: Context, archivedStickerPacks: [ArchivedStickerPackItem]?) -> [SettingsSearchableItem<Context>] {
    let icon: SettingsSearchableItemIcon = .stickers
    
    let presentStickerSettings: (Context, (SettingsSearchableItemPresentation, ViewController?) -> Void, String) -> Void = { context, present, focus in
        present(.push, LoomScreens.controller("stickers.installed", context: context, state: ["focus": .string(focus)]))
    }
    
    var items: [SettingsSearchableItem<Context>] = []
    
    items.append(SettingsSearchableItem(id: .stickers(0), title: L.accountSettings.stickers, alternate: synonyms(L.settingsSearch.synonymsStickersTitle), icon: icon, breadcrumbs: [], present: { context, _, present in
        presentStickerSettings(context, present, "")
    }))
    items.append(SettingsSearchableItem(id: .stickers(1), title: L.stickers.suggestStickers, alternate: synonyms(L.settingsSearch.synonymsStickersSuggestStickers), icon: icon, breadcrumbs: [L.accountSettings.stickers], present: { context, _, present in
        presentStickerSettings(context, present, "suggest")
    }))
    items.append(SettingsSearchableItem(id: .stickers(3), title: L.installedStickers.tranding, alternate: synonyms(L.settingsSearch.synonymsStickersFeaturedPacks), icon: icon, breadcrumbs: [L.accountSettings.stickers], present: { context, _, present in
        present(.push, LoomScreens.controller("stickers.featured", context: context))
    }))
    items.append(SettingsSearchableItem(id: .stickers(4), title: L.installedStickers.archived, alternate: synonyms(L.settingsSearch.synonymsStickersArchivedPacks), icon: icon, breadcrumbs: [L.accountSettings.stickers], present: { context, _, present in
        present(.push, LoomScreens.controller("stickers.archived", context: context))
    }))
    return items
}

private func notificationSearchableItems<Context: AccountContextProtocol>(context: Context, settings: GlobalNotificationSettingsSet) -> [SettingsSearchableItem<Context>] {
    let icon: SettingsSearchableItemIcon = .notifications
    
    let presentNotificationSettings: (Context, (SettingsSearchableItemPresentation, ViewController?) -> Void, String) -> Void = { context, present, focus in
        present(.push, LoomScreens.controller("settings.notifications", context: context, state: ["focus": .string(focus)]))
    }
    
    let presentCategory: (NotificationSettingsCategory, String, (SettingsSearchableItemPresentation, ViewController?) -> Void, Context) -> Void = { category, focus, present, context in
        let controller = LoomScreens.controller(
            "settings.notificationcategory",
            context: context,
            state: ["stories": .bool(category == .stories), "focus": .string(focus)],
            native: ["category": category]
        )
        (controller as? LoomScreenController)?.titleText = category.title
        present(.push, controller)
    }
    
    let presentReactions: (String, (SettingsSearchableItemPresentation, ViewController?) -> Void, Context) -> Void = { focus, present, context in
        present(.push, LoomScreens.controller("settings.reactionnotifications", context: context, state: ["focus": .string(focus)]))
    }
    
    let categoryItems: (NotificationSettingsCategory, Int32) -> [SettingsSearchableItem<Context>] = { category, base in
        let breadcrumbs = [L.accountSettings.notifications, category.title]
        var rows: [(String, String)]
        if case .stories = category {
            rows = [(L.notificationSettings.storiesNew, "enabled"), (L.notificationSettings.storiesImportant, "important"), (L.notificationSettings.categoryShowSender, "previews")]
        } else {
            rows = [(L.notificationSettings.categoryShowNotifications, "enabled"), (L.notificationSettings.messagesPreview, "previews")]
        }
        rows += [(L.notificationSettings.categorySound, "sound"), (L.notificationSettings.exceptionsAdd, "addException"), (L.notificationSettings.exceptionsDeleteAll, "deleteAll")]
        var items: [SettingsSearchableItem<Context>] = [SettingsSearchableItem(id: .notifications(base), title: category.title, alternate: [], icon: icon, breadcrumbs: [L.accountSettings.notifications, L.notificationSettings.messageNotifications], present: { context, _, present in
            presentCategory(category, "", present, context)
        })]
        for (i, row) in rows.enumerated() {
            items.append(SettingsSearchableItem(id: .notifications(base + 1 + Int32(i)), title: row.0, alternate: [], icon: icon, breadcrumbs: breadcrumbs, present: { context, _, present in
                presentCategory(category, row.1, present, context)
            }))
        }
        return items
    }
    
    let reactionRows: [(String, String)] = [(L.notificationSettings.reactionsMessages, "messages"), (L.notificationSettings.categoryShowSender, "showSender"), (L.notificationSettings.categorySound, "sound")]
    var reactionItems: [SettingsSearchableItem<Context>] = [SettingsSearchableItem(id: .notifications(70), title: L.notificationSettings.reactions, alternate: [], icon: icon, breadcrumbs: [L.accountSettings.notifications, L.notificationSettings.messageNotifications], present: { context, _, present in
        presentReactions("", present, context)
    })]
    for (i, row) in reactionRows.enumerated() {
        reactionItems.append(SettingsSearchableItem(id: .notifications(71 + Int32(i)), title: row.0, alternate: [], icon: icon, breadcrumbs: [L.accountSettings.notifications, L.notificationSettings.reactions], present: { context, _, present in
            presentReactions(row.1, present, context)
        }))
    }
    
    let categorySearchItems = categoryItems(.privateChats, 30) + categoryItems(.groupChats, 40) + categoryItems(.channels, 50) + categoryItems(.stories, 60) + reactionItems
    
    return categorySearchItems + [
        SettingsSearchableItem(id: .notifications(0), title: L.accountSettings.notifications, alternate: synonyms(L.settingsSearch.synonymsNotificationsTitle), icon: icon, breadcrumbs: [], present: { context, _, present in
            presentNotificationSettings(context, present, "")
        }),
        SettingsSearchableItem(id: .notifications(2), title: L.notificationSettings.thisDeviceShowMessageText, alternate: synonyms(L.settingsSearch.synonymsNotificationsMessageNotificationsPreview), icon: icon, breadcrumbs: [L.accountSettings.notifications, L.notificationSettings.thisDeviceHeader], present: { context, _, present in
            presentNotificationSettings(context, present, "messagePreviews")
        }),
        SettingsSearchableItem(id: .notifications(19), title: L.notificationSettings.includeChannels, alternate: synonyms(L.settingsSearch.synonymsNotificationsBadgeIncludeMutedChannels), icon: icon, breadcrumbs: [L.accountSettings.notifications, L.notificationSettings.badgeHeader], present: { context, _, present in
            presentNotificationSettings(context, present, "includeChannels")
        }),
        SettingsSearchableItem(id: .notifications(20), title: L.notificationSettings.countUnreadMessages, alternate: synonyms(L.settingsSearch.synonymsNotificationsBadgeCountUnreadMessages), icon: icon, breadcrumbs: [L.accountSettings.notifications, L.notificationSettings.badgeHeader], present: { context, _, present in
            presentNotificationSettings(context, present, "unreadCountCategory")
        }),
        SettingsSearchableItem(id: .notifications(21), title: L.notificationSettings.contactJoined, alternate: synonyms(L.settingsSearch.synonymsNotificationsContactJoined), icon: icon, breadcrumbs: [L.accountSettings.notifications], present: { context, _, present in
            presentNotificationSettings(context, present, "joinedNotifications")
        }),
        SettingsSearchableItem(id: .notifications(23), title: L.notificationSettings.allAccounts, alternate: [], icon: icon, breadcrumbs: [L.accountSettings.notifications], present: { context, _, present in
            presentNotificationSettings(context, present, "allAccounts")
        }),
        SettingsSearchableItem(id: .notifications(24), title: L.notificationSettings.thisDeviceDefaultSound, alternate: [], icon: icon, breadcrumbs: [L.accountSettings.notifications, L.notificationSettings.thisDeviceHeader], present: { context, _, present in
            presentNotificationSettings(context, present, "tone")
        }),
        SettingsSearchableItem(id: .notifications(22), title: L.notificationSettings.resetAll, alternate: synonyms(L.settingsSearch.synonymsNotificationsResetAllNotifications), icon: icon, breadcrumbs: [L.accountSettings.notifications], present: { context, _, present in
            presentNotificationSettings(context, present, "reset")
        })
    ]
}

private func privacySearchableItems<Context: AccountContextProtocol>(context: Context, privacySettings: AccountPrivacySettings?) -> [SettingsSearchableItem<Context>] {
    let icon: SettingsSearchableItemIcon = .privacy
    
    let presentPrivacySettings: (Context, (SettingsSearchableItemPresentation, ViewController?) -> Void, String) -> Void = { context, present, focus in
        present(.push, LoomScreens.controller("settings.privacy", context: context, state: ["focus": .string(focus)]))
    }
    
    let presentSelectivePrivacySettings: (Context, SelectivePrivacySettingsKind, @escaping (SettingsSearchableItemPresentation, ViewController?) -> Void) -> Void = { context, kind, present in
        let privacySignal: Signal<AccountPrivacySettings, NoError>
        if let privacySettings = privacySettings {
            privacySignal = .single(privacySettings)
        } else {
            privacySignal = context.engine.privacy.requestAccountPrivacySettings()
        }
        let callsSignal: Signal<(VoiceCallSettings, VoipConfiguration)?, NoError>
        if case .voiceCalls = kind {
            callsSignal = combineLatest(context.sharedContext.accountManager.sharedData(keys: [ApplicationSharedPreferencesKeys.voiceCallSettings]), context.account.postbox.preferencesView(keys: [PreferencesKeys.voipConfiguration]))
                |> take(1)
                |> map { sharedData, view -> (VoiceCallSettings, VoipConfiguration)? in
                    let voiceCallSettings: VoiceCallSettings = sharedData.entries[ApplicationSharedPreferencesKeys.voiceCallSettings]?.get(VoiceCallSettings.self) ?? .defaultSettings
                    let voipConfiguration = view.values[PreferencesKeys.voipConfiguration]?.get(VoipConfiguration.self) ?? .defaultValue
                    return (voiceCallSettings, voipConfiguration)
            }
        } else {
            callsSignal = .single(nil)
        }
        
        let _ = (combineLatest(privacySignal, callsSignal)
            |> deliverOnMainQueue).start(next: { info, callSettings in
                let current: SelectivePrivacySettings
                switch kind {
                case .presence:
                    current = info.presence
                case .groupInvitations:
                    current = info.groupInvitations
                case .voiceCalls:
                    current = info.voiceCalls
                case .profilePhoto:
                    current = info.profilePhoto
                case .forwards:
                    current = info.forwards
                case .phoneNumber:
                    current = info.phoneNumber
                case .voiceMessages:
                    current = info.voiceMessages
                case .bio:
                    current = info.bio
                case .birthday:
                    current = info.birthday
                case .gifts:
                    current = info.giftsAutoSave
                case .savedMusic:
                    current = info.savedMusic
                }
                
                if let controller = selectivePrivacySettingsController(context, kind: kind, current: current, callSettings: kind == .voiceCalls ? info.voiceCallsP2P : nil, phoneDiscoveryEnabled: nil, updated: { updated, updatedCallSettings, _, _ in }) {
                    present(.push, controller)
                }
            })
    }
    

    
    let passcodeTitle: String = L.privacySettings.passcode

    
    return [
        SettingsSearchableItem(id: .privacy(0), title: L.accountSettings.privacyAndSecurity, alternate: synonyms(L.settingsSearch.synonymsPrivacyTitle), icon: icon, breadcrumbs: [], present: { context, _, present in
            presentPrivacySettings(context, present, "")
        }),
        SettingsSearchableItem(id: .privacy(1), title: L.privacySettings.blockedUsers, alternate: synonyms(L.settingsSearch.synonymsPrivacyBlockedUsers), icon: icon, breadcrumbs: [L.accountSettings.privacyAndSecurity], present: { context, _, present in
            present(.push, LoomScreens.controller("settings.blocked", context: context))
        }),
        SettingsSearchableItem(id: .privacy(2), title: L.privacySettings.lastSeen, alternate: synonyms(L.settingsSearch.synonymsPrivacyLastSeen), icon: icon, breadcrumbs: [L.accountSettings.privacyAndSecurity], present: { context, _, present in
            presentSelectivePrivacySettings(context, .presence, present)
        }),
        SettingsSearchableItem(id: .privacy(3), title: L.privacySettings.profilePhoto, alternate: synonyms(L.settingsSearch.synonymsPrivacyProfilePhoto), icon: icon, breadcrumbs: [L.accountSettings.privacyAndSecurity], present: { context, _, present in
            presentSelectivePrivacySettings(context, .profilePhoto, present)
        }),
        SettingsSearchableItem(id: .privacy(4), title: L.privacySettings.forwards, alternate: synonyms(L.settingsSearch.synonymsPrivacyForwards), icon: icon, breadcrumbs: [L.accountSettings.privacyAndSecurity], present: { context, _, present in
            presentSelectivePrivacySettings(context, .forwards, present)
        }),
        SettingsSearchableItem(id: .privacy(5), title: L.privacySettings.voiceCalls, alternate: synonyms(L.settingsSearch.synonymsPrivacyCalls), icon: icon, breadcrumbs: [L.accountSettings.privacyAndSecurity], present: { context, _, present in
            presentSelectivePrivacySettings(context, .voiceCalls, present)
        }),
        SettingsSearchableItem(id: .privacy(6), title: L.privacySettings.groups, alternate: synonyms(L.settingsSearch.synonymsPrivacyGroupsAndChannels), icon: icon, breadcrumbs: [L.accountSettings.privacyAndSecurity], present: { context, _, present in
            presentSelectivePrivacySettings(context, .groupInvitations, present)
        }),
        SettingsSearchableItem(id: .privacy(7), title: passcodeTitle, alternate: [], icon: icon, breadcrumbs: [L.accountSettings.privacyAndSecurity], present: { context, _, present in
            present(.push, LoomScreens.controller("settings.passcode_settings", context: context))
        }),
        SettingsSearchableItem(id: .privacy(8), title: L.privacySettings.twoStepVerification, alternate: synonyms(L.settingsSearch.synonymsPrivacyTwoStepAuth), icon: icon, breadcrumbs: [L.accountSettings.privacyAndSecurity], present: { context, navigation, present in
            let presentController: (ViewController, Bool, Bool) -> Void = { controller, root, animated in
                guard let navigation = navigation else { return }
                if root {
                    removeUntilPrivacyAndSecurity(navigation)
                }
                if !animated {
                    navigation.stackInsert(controller, at: navigation.stackCount)
                } else {
                    navigation.push(controller)
                }
            }
            present(.push, LoomScreens.controller("settings.twostep", context: context, native: ["presentController": presentController]))
        }),
        SettingsSearchableItem(id: .privacy(9), title: L.privacySettings.activeSessions, alternate: synonyms(L.settingsSearch.synonymsPrivacyAuthSessions), icon: icon, breadcrumbs: [L.accountSettings.privacyAndSecurity], present: { context, _, present in
            present(.push, LoomScreens.controller("settings.sessions", context: context))
        }),
        SettingsSearchableItem(id: .privacy(10), title: L.privacySettings.deleteAccountHeader, alternate: synonyms(L.settingsSearch.synonymsPrivacyDeleteAccountIfAwayFor), icon: icon, breadcrumbs: [L.accountSettings.privacyAndSecurity], present: { context, _, present in
            presentPrivacySettings(context, present, "accountTimeout")
        }),
        SettingsSearchableItem(id: .privacy(14), title: L.suggest.frequentContacts, alternate: synonyms(L.settingsSearch.synonymsPrivacyDataTopPeers), icon: icon, breadcrumbs: [L.accountSettings.privacyAndSecurity], present: { context, _, present in
            presentPrivacySettings(context, present, "topPeers")
        }),
        SettingsSearchableItem(id: .privacy(15), title: L.privacyAndSecurity.clearCloudDrafts, alternate: synonyms(L.settingsSearch.synonymsPrivacyDataDeleteDrafts), icon: icon, breadcrumbs: [L.accountSettings.privacyAndSecurity], present: { context, _, present in
            presentPrivacySettings(context, present, "cloudDraft")
        })
    ]
}

private func dataSearchableItems<Context: AccountContextProtocol>(context: Context) -> [SettingsSearchableItem<Context>] {
    let icon: SettingsSearchableItemIcon = .data
    
    let presentDataSettings: (Context, (SettingsSearchableItemPresentation, ViewController?) -> Void, String) -> Void = { context, present, focus in
        present(.push, LoomScreens.controller("settings.data_storage", context: context, state: ["focus": .string(focus)]))
    }
    
    return [
        SettingsSearchableItem(id: .data(0), title: L.accountSettings.dataAndStorage, alternate: synonyms(L.settingsSearch.synonymsDataTitle), icon: icon, breadcrumbs: [], present: { context, _, present in
           presentDataSettings(context, present, "")
        }),
        SettingsSearchableItem(id: .data(1), title: L.dataAndStorage.storageUsage, alternate: synonyms(L.settingsSearch.synonymsDataStorageTitle), icon: icon, breadcrumbs: [L.accountSettings.dataAndStorage], present: { context, _, present in
            present(.push, LoomScreens.controller("storage.usage", context: context))
        }),
        SettingsSearchableItem(id: .data(2), title: L.storageUsage.keepMedia, alternate: synonyms(L.settingsSearch.synonymsDataStorageKeepMedia), icon: icon, breadcrumbs: [L.accountSettings.dataAndStorage, L.dataAndStorage.storageUsage], present: { context, _, present in
            present(.push, LoomScreens.controller("storage.usage", context: context))
        }),
        SettingsSearchableItem(id: .data(3), title: L.logoutOptions.clearCacheTitle, alternate: synonyms(L.settingsSearch.synonymsDataStorageClearCache), icon: icon, breadcrumbs: [L.accountSettings.dataAndStorage, L.dataAndStorage.storageUsage], present: { context, _, present in
            present(.push, LoomScreens.controller("storage.usage", context: context))
        }),
        SettingsSearchableItem(id: .data(4), title: L.dataAndStorage.networkUsage, alternate: synonyms(L.settingsSearch.synonymsDataNetworkUsage), icon: icon, breadcrumbs: [L.accountSettings.dataAndStorage], present: { context, _, present in
            if let controller = LoomScreens.controller("settings.network_usage", context: context) {
                present(.push, controller)
            }
        }),
        SettingsSearchableItem(id: .data(7), title: L.dataAndStorage.automaticDownloadReset, alternate: synonyms(L.settingsSearch.synonymsDataAutoDownloadReset), icon: icon, breadcrumbs: [L.accountSettings.dataAndStorage], present: { context, _, present in
            presentDataSettings(context, present, "reset")
        }),
        SettingsSearchableItem(id: .data(8), title: L.dataAndStorage.autoplayGIFs, alternate: synonyms(L.settingsSearch.synonymsDataAutoplayGifs), icon: icon, breadcrumbs: [L.accountSettings.dataAndStorage, L.dataAndStorage.autoplayHeader], present: { context, _, present in
            presentDataSettings(context, present, "autoplayGifs")
        }),
        SettingsSearchableItem(id: .data(9), title: L.dataAndStorage.autoplayVideos, alternate: synonyms(L.settingsSearch.synonymsDataAutoplayVideos), icon: icon, breadcrumbs: [L.accountSettings.dataAndStorage, L.dataAndStorage.autoplayHeader], present: { context, _, present in
            presentDataSettings(context, present, "autoplayVideos")
        })
    ]
}

private func proxySearchableItems<Context: AccountContextProtocol>(context: Context, servers: [ProxyServerSettings]) -> [SettingsSearchableItem<Context>] {
    let icon: SettingsSearchableItemIcon = .proxy
    
    let presentProxySettings: (Context, @escaping(SettingsSearchableItemPresentation, ViewController?) -> Void) -> Void = { context, present in
        let push: (ViewController) -> Void = { controller in
            present(.push, controller)
        }
        present(.push, LoomScreens.controller("proxy.list", context: context, native: ["pushController": push]))
    }
    
    var items: [SettingsSearchableItem<Context>] = []
    items.append(SettingsSearchableItem(id: .proxy(0), title: L.accountSettings.proxy, alternate: synonyms(L.settingsSearch.synonymsProxyTitle), icon: icon, breadcrumbs: [], present: { context, _, present in
        presentProxySettings(context, present)
    }))
    items.append(SettingsSearchableItem(id: .proxy(1), title: L.proxySettings.addProxy, alternate: synonyms(L.settingsSearch.synonymsProxyAddProxy), icon: icon, breadcrumbs: [L.accountSettings.proxy], present: { context, _, present in
        presentProxySettings(context, present)
    }))
    
    var hasSocksServers = false
    for server in servers {
        if case .socks5 = server.connection {
            hasSocksServers = true
            break
        }
    }
    if hasSocksServers {
        items.append(SettingsSearchableItem(id: .proxy(2), title: L.proxySettings.useForCalls, alternate: synonyms(L.settingsSearch.synonymsProxyUseForCalls), icon: icon, breadcrumbs: [L.accountSettings.proxy], present: { context, _, present in
            presentProxySettings(context, present)
        }))
    }
    return items
}

private func appearanceSearchableItems<Context: AccountContextProtocol>(context: Context) -> [SettingsSearchableItem<Context>] {
    let icon: SettingsSearchableItemIcon = .appearance
    
    let presentAppearanceSettings: (Context, (SettingsSearchableItemPresentation, ViewController?) -> Void, ThemeSettingsEntryTag?) -> Void = { context, present, itemTag in
        present(.push, AppAppearanceViewController(context: context, focusOnItemTag: itemTag))
    }
    
    return [
        SettingsSearchableItem(id: .appearance(0), title: L.accountSettings.theme, alternate: synonyms(L.settingsSearch.synonymsAppearanceTitle), icon: icon, breadcrumbs: [], present: { context, _, present in
            presentAppearanceSettings(context, present, nil)
        }),
        SettingsSearchableItem(id: .appearance(1), title: L.appearanceSettings.textSizeHeader, alternate: synonyms(L.settingsSearch.synonymsAppearanceTextSize), icon: icon, breadcrumbs: [L.accountSettings.theme], present: { context, _, present in
            presentAppearanceSettings(context, present, .fontSize)
        }),
        SettingsSearchableItem(id: .appearance(2), title: L.generalSettings.chatBackground, alternate: synonyms(L.settingsSearch.synonymsAppearanceChatBackground), icon: icon, breadcrumbs: [L.accountSettings.theme], present: { context, _, present in
            if let modal = ChatWallpaperModalController(context) {
                showModal(with: modal, for: context.window)
            }
        }),
        SettingsSearchableItem(id: .appearance(5), title: L.appearance.settingsAutoNight, alternate: synonyms(L.settingsSearch.synonymsAppearanceAutoNightTheme), icon: icon, breadcrumbs: [L.accountSettings.theme], present: { context, _, present in
            if let controller = LoomScreens.controller("settings.autonight", context: context) {
                present(.push, controller)
            }
        }),
        SettingsSearchableItem(id: .appearance(8), title: L.appearanceSettings.colorThemeHeader, alternate: synonyms(L.settingsSearch.synonymsAppearanceColorTheme), icon: icon, breadcrumbs: [L.accountSettings.theme], present: { context, _, present in
            presentAppearanceSettings(context, present, .accentColor)
        }),
        SettingsSearchableItem(id: .appearance(7), title: L.appearanceSettings.chatViewHeader, alternate: synonyms(L.settingsSearch.synonymsAppearanceChatMode), icon: icon, breadcrumbs: [L.accountSettings.theme], present: { context, _, present in
            presentAppearanceSettings(context, present, .chatMode)
        }),
    ]
}

private func languageSearchableItems<Context: AccountContextProtocol>(context: Context, localizations: [LocalizationInfo]) -> [SettingsSearchableItem<Context>] {
    let icon: SettingsSearchableItemIcon = .language
    
    let applyLocalization: (Context, @escaping (SettingsSearchableItemPresentation, ViewController?) -> Void, String) -> Void = { context, present, languageCode in
        _ = showModalProgress(signal: context.engine.localization.downloadAndApplyLocalization(accountManager: context.sharedContext.accountManager, languageCode: languageCode), for: context.window).start()
    }
    
    var items: [SettingsSearchableItem<Context>] = []
    items.append(SettingsSearchableItem(id: .language(0), title: L.accountSettings.language, alternate: synonyms(L.settingsSearch.synonymsAppLanguage), icon: icon, breadcrumbs: [], present: { context, _, present in
        if let controller = LoomScreens.controller("settings.language", context: context) {
            present(.push, controller)
        }
    }))
    var index: Int32 = 1
    for localization in localizations {
        items.append(SettingsSearchableItem(id: .language(index), title: localization.localizedTitle, alternate: [localization.title], icon: icon, breadcrumbs: [L.accountSettings.language], present: { context, _, present in
            applyLocalization(context, present, localization.languageCode)
        }))
        index += 1
    }
    return items
}

func settingsSearchableItems<Context: AccountContextProtocol>(context: Context, archivedStickerPacks: Signal<[ArchivedStickerPackItem]?, NoError>, privacySettings: Signal<AccountPrivacySettings?, NoError>) -> Signal<[SettingsSearchableItem<Context>], NoError> {
    
    let canAddAccount = activeAccountsAndPeers(context: context)
        |> take(1)
        |> map { accountsAndPeers -> Bool in
            return accountsAndPeers.1.count + 1 < maximumNumberOfAccounts
    }
    
    let notificationSettings = context.account.postbox.preferencesView(keys: [PreferencesKeys.globalNotifications])
        |> take(1)
        |> map { view -> GlobalNotificationSettingsSet in
            let viewSettings: GlobalNotificationSettingsSet
            if let settings = view.values[PreferencesKeys.globalNotifications]?.get(GlobalNotificationSettings.self) {
                viewSettings = settings.effective
            } else {
                viewSettings = GlobalNotificationSettingsSet.defaultSettings
            }
            return viewSettings
    }
    
    let archivedStickerPacks = archivedStickerPacks
        |> take(1)
    
    let privacySettings = privacySettings
        |> take(1)
    
    let proxyServers = context.sharedContext.accountManager.sharedData(keys: [SharedDataKeys.proxySettings])
        |> map { sharedData -> ProxySettings in
            if let value = sharedData.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) {
                return value
            } else {
                return ProxySettings.defaultSettings
            }
        }
        |> map { settings -> [ProxyServerSettings] in
            return settings.servers
    }
    
    let localizationPreferencesKey: PostboxViewKey = .preferences(keys: Set([PreferencesKeys.localizationListState]))
    let localizations = combineLatest(context.account.postbox.combinedView(keys: [localizationPreferencesKey]), context.sharedContext.accountManager.sharedData(keys: [SharedDataKeys.localizationSettings]))
        |> map { view, sharedData -> [LocalizationInfo] in
            if let localizationListState = (view.views[localizationPreferencesKey] as? PreferencesView)?.values[PreferencesKeys.localizationListState]?.get(LocalizationListState.self), !localizationListState.availableOfficialLocalizations.isEmpty {
                
                var existingIds = Set<String>()
                let availableSavedLocalizations = localizationListState.availableSavedLocalizations.filter({ info in !localizationListState.availableOfficialLocalizations.contains(where: { $0.languageCode == info.languageCode }) })
                
                var activeLanguageCode: String?
                if let localizationSettings = sharedData.entries[SharedDataKeys.localizationSettings]?.get(LocalizationSettings.self) {
                    activeLanguageCode = localizationSettings.primaryComponent.languageCode
                }
                
                var localizationItems: [LocalizationInfo] = []
                if !availableSavedLocalizations.isEmpty {
                    for info in availableSavedLocalizations {
                        if existingIds.contains(info.languageCode) || info.languageCode == activeLanguageCode {
                            continue
                        }
                        existingIds.insert(info.languageCode)
                        localizationItems.append(info)
                    }
                }
                for info in localizationListState.availableOfficialLocalizations {
                    if existingIds.contains(info.languageCode) || info.languageCode == activeLanguageCode {
                        continue
                    }
                    existingIds.insert(info.languageCode)
                    localizationItems.append(info)
                }
                
                return localizationItems
            } else {
                return []
            }
    }
    
    return combineLatest(canAddAccount, localizations, notificationSettings, archivedStickerPacks, proxyServers, privacySettings)
        |> map { canAddAccount, localizations, notificationSettings, archivedStickerPacks, proxyServers, privacySettings in
            
            var allItems: [SettingsSearchableItem<Context>] = []
            
            let profileItems = profileSearchableItems(context: context, canAddAccount: canAddAccount)
            allItems.append(contentsOf: profileItems)
            
            
            let stickerItems = stickerSearchableItems(context: context, archivedStickerPacks: archivedStickerPacks)
            allItems.append(contentsOf: stickerItems)
            
            let notificationItems = notificationSearchableItems(context: context, settings: notificationSettings)
            allItems.append(contentsOf: notificationItems)
            
            let privacyItems = privacySearchableItems(context: context, privacySettings: privacySettings)
            allItems.append(contentsOf: privacyItems)
            
            let dataItems = dataSearchableItems(context: context)
            allItems.append(contentsOf: dataItems)
            
            let proxyItems = proxySearchableItems(context: context, servers: proxyServers)
            allItems.append(contentsOf: proxyItems)
            
            let appearanceItems = appearanceSearchableItems(context: context)
            allItems.append(contentsOf: appearanceItems)
            
            let languageItems = languageSearchableItems(context: context, localizations: localizations)
            allItems.append(contentsOf: languageItems)
            

            let support = SettingsSearchableItem<Context>(id: .support(0), title: L.accountSettings.askQuestion, alternate: synonyms(L.settingsSearch.synonymsSupport), icon: .support, breadcrumbs: [], present: { context, _, present in
                showSettingsAskQuestion(for: context.window, completion: {  result in
                    switch result {
                    case .basic:
                        _ = showModalProgress(signal: context.engine.peers.supportPeerId(), for: context.window).start(next: {  peerId in
                            if let peerId = peerId {
                                confirmLockdownChatNavigation(context: context, peerId: peerId) {
                                    present(.push, AppActions.perform(.settingsMakeChatController, context, .peer(peerId)))
                                }
                            }
                        })
                    case .thrid:
                        let _ = (cachedFaqInstantPage(context: context) |> deliverOnMainQueue).start(next: { resolvedUrl in
                            SettingsHooks.shared.executeInAppLink(resolvedUrl)
                        })
                    }
                })
            })
            allItems.append(support)
            
            let faq = SettingsSearchableItem<Context>(id: .faq(0), title: L.accountSettings.faq, alternate: synonyms(L.settingsSearch.synonymsFAQ), icon: .faq, breadcrumbs: [], present: { context, navigationController, present in
                let _ = (cachedFaqInstantPage(context: context) |> deliverOnMainQueue).start(next: { resolvedUrl in
                    SettingsHooks.shared.executeInAppLink(resolvedUrl)
                })
            })
            allItems.append(faq)
            
            return allItems
    }
}




