import argparse
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent.parent
sys.path.insert(0, str(REPO / "tools/engine"))
import files
from files import read, write

SPECIFICATION = importlib.util.spec_from_file_location("engine_stage", REPO / "tools/engine/stage.py")
engine = importlib.util.module_from_spec(SPECIFICATION)
SPECIFICATION.loader.exec_module(engine)

IOS = engine.IOS
PATCH = HERE / "Patches/client.patch"

CLIENT_SHIMS = {"CCallEngine", "CCallParts", "ClientPlatform"}
CLIENT = {
    **{f"Sources/{name}": HERE / "Shims" / name for name in sorted(CLIENT_SHIMS)},
    **{name: HERE / name for name in ("package.json", "run_tests.py")},
    "package.py": REPO / "tools/package-app/package.py",
    "playback": REPO / "packages/MediaDecodeXPC/Playback",
    "Sources/CCallEngine/include/call_engine.h": REPO / "packages/TelegramCallsCore/Sources/CCallEngine/include/call_engine.h",
    "Sources/CCallParts/include/call_parts.h": REPO / "packages/CallsMediaIsolation/Sources/CCallParts/include/call_parts.h",
    "Sources/CallEngineTests/CallLoopbackTests.swift": REPO / "packages/TelegramCallsCore/Tests/TelegramCallsCoreTests/CallLoopbackTests.swift",
    **{f"libvpx/{name}": IOS / "third-party/libvpx/libvpx" / name for name in "LICENSE vp9 vpx vpx_dsp vpx_mem vpx_ports vpx_scale vpx_util".split()},
    **{f"openh264/{name}": REPO / "core-xprojects/OpenH264/source" / name for name in "LICENSE codec/api codec/common codec/decoder".split()},
}

PACKAGES = REPO / "packages"
PORTABLE = {
    "AlbumGeometry": PACKAGES / "ChatCore/Sources/AlbumGeometry",
    "ClientSession/AccountEntries.swift": PACKAGES / "TelegramContext/Sources/TelegramContext/AccountEntries.swift",
    "ClientDownloads/ChatPhotoBatchWriter.swift": PACKAGES / "ChatUI/Sources/ChatUI/ChatPhotoBatchWriter.swift",
    "ChatPollRules": PACKAGES / "ChatUI/Sources/ChatPollRules",
    "PollDraftRules": PACKAGES / "PollResultsUI/Sources/PollDraftRules",
    "ClientAppTests/ChatPollRulesTests.swift": PACKAGES / "ChatUI/Tests/ChatPollRulesTests/ChatPollRulesTests.swift",
    "EmojiCatalog": PACKAGES / "EntertainmentUI/Sources/EmojiCatalog",
    "ClientAppTests/EmojiesFrameTests.swift": PACKAGES / "EntertainmentUI/Tests/EmojiCatalogTests/EmojiesFrameTests.swift",
    "ClientAppTests/SimulatedSecurityKey.swift": PACKAGES / "PlatformServices/Tests/PlatformLinuxTests/SimulatedSecurityKey.swift",
    "SharedMediaRows": PACKAGES / "PeerMediaUI/Sources/SharedMediaRows",
    "ClientAppTests/SharedMediaRowTests.swift": PACKAGES / "PeerMediaUI/Tests/SharedMediaRowsTests/SharedMediaRowTests.swift",
    **{name: PACKAGES / "PlatformServices/Sources" / name for name in ("CWinHTTP", "PlatformServices", "PlatformLinux", "PlatformWindows", "PlatformWindowsAudioNative")},
    "IsolatedProcessNative": PACKAGES / "PlatformIsolation/Sources/IsolatedProcessNative",
    "IsolatedProcess": PACKAGES / "PlatformIsolation/Sources/IsolatedProcess",
    "ImageDecodeIsolated": PACKAGES / "ImageDecodePortable/Sources/ImageDecodeIsolated",
    "ImageDecodeHelperCore": PACKAGES / "ImageDecodePortable/Sources/ImageDecodeHelperCore",
    **{name: PACKAGES / "MediaDecodeXPC/Sources" / name for name in ("MediaPlayback", "MediaPlaybackHelper", "MediaPlaybackNative")},
    **{name: PACKAGES / "Strings/Sources" / name for name in ("ColorLiterals", "Colors", "IdentifiedEquatable", "Strings")},
    **{name: PACKAGES / name / "Sources" / name for name in ("ColorPalette", "FoundationUtils", "InAppSettings", "TelegramLinks", "TelegramMediaResources", "ThemeSettings")},
    "PlatformColorMac": PACKAGES / "PlatformMac/Sources/PlatformColorMac",
    "CurrencyFormat": PACKAGES / "CurrencyFormat/Sources/CurrencyFormat",
    "TextDetection": PACKAGES / "LoomTelegramAPI/Sources/TextDetection",
    "TelegramEngineBackend": PACKAGES / "TelegramCoreBackend/Sources/TelegramEngineBackend",
    **{name: PACKAGES / "TelegramCallsCore/Sources" / name for name in ("CallDeviceRouting", "CallEngine")},
    **{name: PACKAGES / "CallsMediaIsolation/Sources" / name for name in ("CallParts", "CallPartsServer")},
    "CallPartsService/main.swift": REPO / "Telegram-Mac/CallPartsService/main.swift",
    "BroadcastPlayback": PACKAGES / "BroadcastPlayback/Sources",
    "HLSPlayback": PACKAGES / "HLSPlayback/Sources/HLSPlayback",
    "ContentDigest": PACKAGES / "BoundedInflate/Sources/ContentDigest",
    "BuildConfig": REPO / "submodules/BuildConfig/Sources",
    **{name: PACKAGES / "SettingsUI/Sources" / name for name in ("SettingsRules", "SettingsState")},
    **{name: PACKAGES / name / "Sources" / name for name in ("ApiCredentials", "AppAnalytics", "InputDataUI", "Localization", "LoomTelegram", "NumberPluralization", "Svg", "TelegramContext", "TelegramTheme", "TelegramUtils")},
    **{name: PACKAGES / package / "Sources" / name for package, name in (("BoundedInflate", "BoundedMemory"), ("FoundationUtils", "FastBlur"), ("ImageDecodeXPC", "ImageDecodeTransport"), ("ImageDecodeXPC", "ImageDecodeValidation"), ("ImageDecodeXPC", "ImageDecodeXPC"),
                                                                      ("LoomTelegram", "loom-screens"), ("SharedCore", "LoomSignalBridge"), ("SharedCore", "SharedCore"),
                                                                      ("Svg", "SvgPlayback"), ("TelegramTheme", "ThemeInk"), ("TelegramUtils", "LocalizedDateFormatting"), ("TelegramUtils", "RepliesPeerIds"))},
    "TelegramIconsTheme": PACKAGES / "TelegramIconsTheme/Sources",
}
LOOM_COMMIT = "d054edd5fbec1a9888edb14cc0a4bdab2ca5e7ae"
RESOURCES = PACKAGES / "LoomTelegram/Sources/LoomTelegram/Resources"
LOOM_PARTS = ("Package.swift", "Sources", "Plugins", "Benchmarks/LoomLayoutBench/Scenes")
DESKTOP_TARGETS = ("CLoomHost", "HostInput", "LinuxPortal")
DESKTOP_ONLY = {"HostPlatform.swift", "HostProgram.swift", "Bench.swift", "BenchPictures.swift", "Android.swift", "DemoScreens.swift", "DocumentTests.swift"}
WINDOWS_CLIPBOARD = {"Clipboard.swift", "Drop.swift", "Formats.swift", "HostFileDialogs.swift", "Images.swift", "NativeOwner.swift", "WindowsPasteboard.swift"}

APP = {
    "Account/TextLanguageDetector.swift": PACKAGES / "OnDeviceSpeech/Sources/TranslationLanguages/TextLanguageDetector.swift",
    "Account/Translate.swift": PACKAGES / "OnDeviceSpeech/Sources/TranslationLanguages/Translate.swift",
    "Account/LoomPeerRecord.swift": PACKAGES / "InputDataUI/Sources/InputDataUI/LoomPeerRecord.swift",
    "Account/InviteJoinScreens.swift": PACKAGES / "InviteLinksUI/Sources/InviteLinksUI/InviteJoinScreens.swift",
    **{f"Members/{name}.swift": PACKAGES / f"TelegramContext/Sources/TelegramContext/{name}.swift" for name in ("CachedChannelAdmins", "ChannelMemberCategoryListContext", "PeerChannelMemberCategoriesContextsManager",
                                                                                                              "PeerChannelMembersOnlineContexts", "RelativeUserPresence", "TelegramContextHooks")},
    "Account/HiddenChatsSettings.swift": PACKAGES / "HiddenChats/Sources/HiddenChats/HiddenChatsSettings.swift",
    **{f"Composer/{name}.swift": PACKAGES / f"InputView/Sources/ChatInputText/{name}.swift" for name in "ChatTextInputFormat ChatTextInputState ChatTextInputValues ComposerMarkdownScanner UpdatedChatTextInputState Portable/DateExtraction Portable/DateWithTime Portable/TextInputAttributes".split()},
    **{f"Composer/{name}.swift": PACKAGES / f"Strings/Sources/IdentifiedEquatable/{name}.swift" for name in ("ValueComparable", "ValueEquatable")},
    **{f"Polls/{name}.swift": PACKAGES / f"PollResultsUI/Sources/PollResultsUI/{name}.swift" for name in ("NewPollDraft", "NewPollModel", "PollAgentPayload")},
    "Polls/ChatTextRecords.swift": PACKAGES / "InputView/Sources/ChatInputText/ChatTextRecords.swift",
    "Folders/FolderIcons.swift": PACKAGES / "LocalAnimations/Sources/LocalAnimations/FolderIcons.swift",
    "Account/TelegramBirthday.swift": PACKAGES / "TelegramUtils/Sources/TelegramUtils/TelegramBirthday.swift",
    "Folders/ChatListFilterMatching.swift": PACKAGES / "TelegramUtils/Sources/TelegramUtils/ChatListFilterMatching.swift",
    **{f"History/{name}.swift": PACKAGES / f"ChatHistoryModel/Sources/ChatHistoryRules/{name}.swift" for name in ("BubbleMerge", "ChatDateId", "ChatEntryTypes")},
    "History/RepliesPeerIds.swift": PACKAGES / "TelegramUtils/Sources/RepliesPeerIds/RepliesPeerIds.swift",
    "Calls/OngoingCallContext.swift": PACKAGES / "TelegramCallsCore/Sources/CallSessions/OngoingCallContext.swift",
    **{f"Calls/{name}.swift": PACKAGES / f"TelegramCallsCore/Sources/CallRules/{name}.swift" for name in "CallKeyEmoji CallLogs CallRemoval CallSessionTerminationReason CallState CallTermination IncomingRinging".split()},
    **{f"Calls/Group/{name}.swift": PACKAGES / f"TelegramCallsCore/Sources/CallSessions/{name}.swift" for name in "ConferenceKeys GroupCallMedia GroupCallRequestedVideo PresentationGroupCall".split()},
    **{f"Calls/Group/{name}.swift": PACKAGES / f"TelegramCallsCore/Sources/CallRules/{name}.swift" for name in "ConferenceInvitationFailureBatch GroupCallConnection GroupCallDredJoinGate GroupCallDredSettings GroupCallDredWeightsSettling GroupCallEngineSelection GroupCallSessionTransition GroupCallSpeakers "
        "GroupCallStateUpdates GroupCallTypes OpusDredWeightsLoader PushToTalkTransition ScheduledCallUpdate".split()},
    **{f"Calls/Group/{name}.swift": PACKAGES / f"GroupCallScreenUI/Sources/GroupCallScreenUI/{name}.swift" for name in ("GroupCallFacts", "GroupCallRoom")},
    **{f"Calls/Group/{name}.swift": PACKAGES / f"TelegramContext/Sources/TelegramContext/{name}.swift" for name in ("AppConfigurationValues", "GroupCallPanelData")},
    **{f"Calls/{name}.swift": PACKAGES / f"PrivateCallScreen/Sources/{name}.swift" for name in ("PeerCallFacts", "PeerCallLogic", "State")},
    "Calls/CallStateMapping.swift": PACKAGES / "CallsUI/Sources/CallsUI/CallStateMapping.swift",
    "Calls/LoomValueEncoder.swift": PACKAGES / "LoomTelegram/Sources/LoomTelegram/LoomValueEncoder.swift",
    "Appearance/LoomChatPreviewMessages.swift": PACKAGES / "InputDataUI/Sources/InputDataUI/LoomChatPreviewMessages.swift",
    "Storage/StorageUsageHostPolicy.swift": PACKAGES / "DataUsageUI/Sources/DataUsageRules/StorageUsageHostPolicy.swift",
    **{f"Composer/{name}.swift": PACKAGES / f"ChatCore/Sources/ChatMessageRules/{name}.swift" for name in ("ChatInterfaceInputContext", "TelegramCommandAutocomplete")},
    "Composer/ChatInterfaceInputQuery.swift": PACKAGES / "ChatCore/Sources/ChatCore/ChatInterfaceInputQuery.swift",
    **{f"Account/{name}.swift": PACKAGES / f"SettingsUI/Sources/SettingsUI/{name}.swift" for name in ("SettingsSearchRecentQueries",)},
    "Account/SettingsSearchableItemId.swift": PACKAGES / "SettingsUI/Sources/SettingsState/SettingsSearchableItemId.swift",
}
SHARED = {"Calls/LoomValueEncoder.swift"}
APP_IMPORTS = re.compile(r"^import (?:CallRules|ChatInputText|ChatMessageRules|InputDataUI|InputView|Localization|LoomTelegram|LoomUI|PrivateCallScreen|RepliesPeerIds|Strings|TelegramCallsCore|TelegramContext|TelegramHelpers|TelegramTheme|TelegramUtils)\n", re.M)

AUTH = "packages/AuthUI/Sources/AuthUI/Loom"
WINDOWS = ("client.attach", "client.profile", "client.seek", "client.window")
DOCUMENTS = {
    **{f"client.{name}": "tools/portable-client/Loom" for name in ("general", "seek.field", "service")},
    **{f"theme.{name}": "packages/TelegramTheme/Sources/ThemeInk/Loom" for name in ("topic-icon", "text-badge")},
    **{f"chatlist.{name}": "packages/ChatListUI/Sources/ChatListUI/Loom" for name in ("list", "search", "search-tabs", "folders", "header-control")},
    **{f"folder.{name}": "packages/ChatListUI/Sources/ChatListUI/Loom" for name in ("sharelink", "sharing")},
    **{name: "packages/InputDataUI/Sources/InputDataUI/Loom" for name in ("input.text", "alerts.modal")},
    **{f"contacts.{name}": "packages/ChatListUI/Sources/ChatListUI/Loom" for name in ("list", "add")},
    "group.create": "packages/ChatListUI/Sources/ChatListUI/Loom",
    "chat.service.presentation": "packages/ChatMessageContent/Sources/ChatMessageContent/Loom",
    "call.peer": "packages/PrivateCallScreen/Sources/Loom",
    **{f"calls.{name}": "packages/CallsUI/Sources/CallsUI/Loom" for name in ("navigationbar", "clock", "notices", "settings", "groupinvitelink", "joinconference")},
    **{name: "packages/GroupCallScreenUI/Sources/GroupCallScreenUI/Loom" for name in ("calls.groupcall", "calls.groupcall.notices", "calls.groupcall.roster", "calls.groupcall.speak", "calls.groupcall.spotlight", "calls.groupcall.tiles")},
    "chat.call.presentation": "packages/ChatCompactRows/Sources/ChatCompactRows/Loom",
    **{name: "packages/SettingsUI/Sources/SettingsUI/Loom" for name in "settings.root settings.search.match settings.privacy settings.privacy.selective settings.privacy.exceptions settings.privacy.messages settings.privacy.messages.price settings.privacy.payment settings.autoremove settings.archive settings.twostep settings.twostep.entry settings.twostep.reset settings.sessions sessions.websites settings.blocked settings.notifications settings.reactionnotifications settings.notificationcategory settings.notificationexception settings.notificationsound settings.litemode settings.appearance settings.autonight settings.language stickers.installed stickers.archived stickers.featured stickers.customEmoji sessions.session proxy.list proxy.edit proxy.alert settings.logout settings.about".split()},
    **{name: "packages/DataUsageUI/Sources/DataUsageUI/Loom" for name in ("settings.data_storage", "storage.usage", "storage.chats", "storage.medialist", "storage.exceptions")},
    **{name: "packages/FeatureScreensUI/Sources/FeatureScreensUI/Loom" for name in "calendar.modal calendar.picker app.date_picker wallpaper.picker settings.folders settings.folders.folder settings.folders.icon sidebar.folder.actions sidebar.folders".split()},
    **{f"chat.{name}": "packages/ChatUI/Sources/ChatUI/Loom" for name in "header.cluster header.part.layout header.search header.search-policy history.list.drawn history.separator.layout history.metrics header.monoforum inputcontext message.menu actions.menu input.attach.menu.logic input.send.menu input.dictation.items input.keyboard input.keyboard.view".split()},
    "input.editable.menu": "packages/InputView/Sources/InputView/Loom",
    "peer.info.rows": "packages/PeerInfoUI/Sources/PeerInfoUI/Loom",
    **{name: "packages/FeatureScreensUI/Sources/FeatureScreensUI/Loom" for name in ("app.peer_picker", "app.date_picker", "calendar.picker")},
    "app.country_picker": AUTH,
    **{f"poll.{name}": "packages/PollResultsUI/Sources/PollResultsUI/Loom" for name in ("new", "results")},
    **{f"auth.{step}": AUTH for step in "root loading qr phone code password email emailsetup word awaitingreset signup".split()},
    "peer.info.member-rows": "packages/PeerInfoUI/Sources/PeerInfoUI/Loom",
    "channel.admin.labels": "packages/FeatureScreensUI/Sources/FeatureScreensUI/Loom",
    **{f"invite.{name}": "packages/InviteLinksUI/Sources/InviteLinksUI/Loom" for name in ("links", "edit", "details", "joinPreview", "requestJoin")},
    **{name: "packages/ChannelSettingsUI/Sources/ChannelSettingsUI/Loom" for name in ("channel.visibility", "forum.topic")},
    "entertainment.emojies": "packages/EntertainmentUI/Sources/EntertainmentUI/Loom",
    "create.group.members": "packages/FeatureScreensUI/Sources/FeatureScreensUI/Loom",
    "client.peer.edit": "tools/portable-client/Loom",
    **{f"peermedia.{name}": "packages/PeerMediaUI/Sources/PeerMediaUI/Loom" for name in ("window", "track")},
    "chat.reactions.bar": "packages/ChatCompactRows/Sources/ChatCompactRows/Loom",
    **{f"settings.{name}": "packages/SettingsUI/Sources/SettingsUI/Loom" for name in ("editAccountInfo", "username", "phone.intro")},
    **{f"chat.{name}": "packages/ChatUI/Sources/ChatUI/Loom" for name in ("screen", "input.selection", "delete.confirm", "history.text-selection")},
}
STORAGE_COLORS = {"photos": "#5ac8fa", "videos": "#3478f6", "files": "#34c759", "music": "#ff2d55", "other": "#c4c4c6", "stickers": "#5856d6", "avatars": "#af52de", "misc": "#ff9500", "stories": "#3478f6"}
STORAGE_PARTICLES = {**{name: "Icon_Svg_Particle_Other" for name in ("other", "misc", "stories")}, **{name: f"Icon_Svg_Particle_{name.capitalize()}" for name in ("photos", "videos", "files", "music")},
                     **{name: f"StorageParticle{name.capitalize()}" for name in ("stickers", "avatars")}}
ICONS = {**{f"icon.notify.{name[0].lower()}{name[1:]}": {"file": f"Icon_SettingsNotify{name}.svg"} for name in "PrivateChats GroupChats Channels Stories Reactions".split()},
         **{f"client.{name}": {"file": f"Icon_{file}.svg"} for name, file in {"call": "callNavigationHeader", "videoCall": "VideoCall", "callIn": "MessageCallIncoming", "callOut": "MessageCallOutgoing", "play": "ChatMusicPlay", "pause": "ChatMusicPause", "muted": "VideoMessageMutedIcon", "download": "MediaDownload", "done": "Check", "archive": "ArchiveAvatar", "file": "MessageFile", "remove": "CompactStreamingFetchingCancel"}.items()},
         **{f"client.poll.{name}.{side}": {"file": f"Icon_{file}.svg", "tint": "#ffffff" if side == "incoming" and color != "webPreviewActivityBubble" else f"palette.bubbleBackground_{side}", "plate": f"{shape}:palette.{color}_{side}:0:20"}
            for side in ("incoming", "outgoing")
            for name, file, shape, color in (("chosen", "PollSelected", "circle", "webPreviewActivityBubble"), ("checked", "PollSelected", "round", "webPreviewActivityBubble"), ("correct", "PollSelected", "circle", "greenBubble"), ("incorrect", "PollSelectedIncorrect", "circle", "redBubble"))},
         **{f"client.key.{name}": {"file": f"Icon_InlineBot{file}.svg"} for name, file in {"url": "Url", "share": "Share", "profile": "Profile", "webapp": "Web", "copy": "Copy"}.items()},
         **{f"client.seek.{name}": {"file": f"Icon_{file}.svg", "tint": "palette.text"} for name, file in {"prev": "SearchArrow", "calendar": "Calendar", "cancel": "Pip_Close"}.items()},
         **{f"cluster|{name}": {"file": f"Icon_{file}.svg", "tint": "palette.text"} for name, file in {"call": "callNavigationHeader", "search": "SearchChatMessages", "menu": "ChatActions"}.items()},
         "cluster|done": {"file": "Icon_Chat_Done_Checkbox.svg", "tint": "palette.underSelectedColor"},
         "client.seek.prev.disabled": {"file": "Icon_SearchArrow.svg", "tint": "palette.text@0.3"},
         "client.seek.next": {"file": "Icon_SearchArrow.svg", "flip": True, "tint": "palette.text"},
         "client.seek.next.disabled": {"file": "Icon_SearchArrow.svg", "flip": True, "tint": "palette.text@0.3"},
         "eye.slash.fill": {"file": "Icon_Eye_Off.svg", "tint": "#ffffff"},
         **{f"symbol:{name}:16:gray": {"file": f"Icon_{file}.svg", "tint": "grayIcon"} for name, file in {"eye": "Eye_On", "textformat": "EditImageTextDefault"}.items()},
         **{f"client.{name}": {"file": f"Icon_{file}.svg", "tint": "#ffffff", "plate": "round:#976fff:0:24"} for name, file in {"premiumUsers": "Peer_Premium", "miniApps": "FilterBots"}.items()},
         **{f"icon.monoforum{name}": {"file": f"Icon_{file}.svg"} for name, file in {"Toggle": "MonoforumToggle", "Pin": "Monoforum_Pin", "Lock": "Monoforum_Lock"}.items()},
         "icon.chatNavigation.scroller": {"file": "Icon_ChatNavigationScroller.svg", "tint": "palette.text"},
         **{f"client.folder.{name}": {"file": f"Icon_Filter{name}.svg"} for name in "PrivateChats NonContacts LargeGroups Channels Bots Muted Read Archive".split()},
         **{f"theme:Icon_Sidebar_{name}:grayIcon": {"file": f"Icon_Sidebar_{name}.svg", "tint": "grayIcon"} for name in sorted(file.stem.removeprefix("Icon_Sidebar_") for file in (PACKAGES / "TelegramTheme/Sources/TelegramTheme/Icons").glob("Icon_Sidebar_*.svg"))},
         "icon.folderEdit": {"file": "Icon_LeftSidebarEditFolders.svg", "tint": "palette.text"},
         "theme:Icon_SharedFolder": {"file": "Icon_SharedFolder.svg"},
         "theme:Icon_InviteLink_Subscription": {"file": "Icon_InviteLink_Subscription.svg"},
         **{f"icon.folderShare{name}": {"file": "Icon_InviteViaLink.svg", "plate": f"circle:{color}:0:35", "tint": "accentText"} for name, color in {"Link": "accent", "RevokedLink": "palette.redUI"}.items()},
         "theme:Icon_EmojiTabRecent": {"file": "Icon_EmojiTabRecent.svg"},
         "theme:Icon_EmojiLock:grayIcon": {"file": "Icon_EmojiLock.svg", "tint": "grayIcon"},
         "theme:Icon_Premium_Plus:#ffffff": {"file": "Icon_Premium_Plus.svg", "tint": "#ffffff"},
         "theme:Icon_Pip_Close:white": {"file": "Icon_Pip_Close.svg", "tint": "#ffffff"},
         "theme:Icon_Pip_Close:text": {"file": "Icon_Pip_Close.svg", "tint": "palette.text"},
         "icon.composeNewChat": {"file": "Icon_NewMessage.svg", "tint": "palette.text"},
         "icon.deleteItem": {"file": "Icon_Editor_Delete.svg", "tint": "palette.redUI"},
         "icon.chatToggleUnselected": {"file": "Icon_SelectionUncheck.svg", "tint": "palette.grayIcon@0.6", "plate": "circle:#0000000d:0:18"},
         "icon.privacy.passcode": {"file": "Icon_SettingsSecurity.svg", "plate": "square:#ffffff:3:24", "tint": "palette.greenUI"},
         **{f"icon.liteMode.{name}": {"file": f"Icon_LiteMode_{file}.svg"} for name, file in {"video": "Videos", "gif": "Gifs", "stickers": "Stickers", "emoji": "Emoji", "emoji_effects": "Emoji_Effects", "animations": "Effects", "blur": "Blur", "menu_animations": "Menu"}.items()},
         "icon.chatToggleSelected": {"file": "Icon_Check.svg", "tint": "palette.accentIcon", "plate": "circle:palette.underSelectedColor:0:22"},
         "icon.pollAddOption": {"file": "Icon_PollAddOption.svg", "tint": "palette.accentIcon", "plate": "circle:palette.underSelectedColor:0:20"},
         "icon.dataStorageUsage": {"file": "Icon_StorageUsage.svg"},
         "icon.dataNetworkUsage": {"file": "Icon_NetworkUsage.svg"},
         **{f"icon.storageUsage.{name}": {"file": f"Icon_Colored_{file}.svg", "plate": "square:#ffffff:3:24"} for name, file in {"privateChats": "Private", "groups": "Group", "channels": "Channel"}.items()},
         "icon.storageUsage.stories": {"file": "StorageStories.svg"},
         **{f"icon.storageUsage.particle.{name}": {"file": f"{file}.svg"} for name, file in STORAGE_PARTICLES.items()},
         **{f"icon.storageUsage.check.{name}": {"file": "Icon_Check.svg", "tint": color, "plate": "circle:#ffffff:0:24"} for name, color in STORAGE_COLORS.items()},
         **{f"icon.networkUsage.chevron{name}": {"file": f"Icon_Small_Chevron_{name}.svg", "tint": "palette.grayIcon"} for name in ("Up", "Down")},
         "icon.chatGroupToggleSelected": {"file": "Icon_Check.svg", "tint": "palette.accentIcon", "plate": "circle:palette.underSelectedColor:0:22"},
         "icon.chatGroupToggleUnselected": {"file": "Icon_SelectionUncheck.svg", "tint": "palette.grayIcon"},
         "icon.messagePriceStar": {"file": "Icon_Star_Currency.svg", "zoom": 0.75}}
ANIMATIONS = {"lottie:login_airplane*": "login_airplane", "lottie:code_note*": "code_note", "lottie:pirate_flag*": "pirate_flag", "lottie:duck_empty*": "duck_empty", "lottie:change_sim*": "change_sim",
              **{f"lottie:{name}*": name for name in ("folder", "folder_empty", "new_folder", "share_folder", "chiken_born", "global_autoremove")},
              **{f"lottie:{name}:*": name for name in sorted(file.stem for file in (REPO / "Resources/tgs").glob("device_*.tgs"))},
              **{f"lottie:{name}:*": f"menu/{name}" for name in sorted(file.stem for file in (REPO / "Resources/tgs/menu").glob("menu_*.tgs"))},
              **{f"gcLottie:speak{slot}:{file.stem}:*": file.stem for slot in (0, 1) for file in sorted((REPO / "Resources/tgs").glob("voice_chat_*.tgs"))},
              "lottie:star_currency_new*": "star_currency_new"}

TONES = {**{tone: f"Resources/audio/{tone}" for tone in ("opening.m4a", "voip_busy.caf", "voip_connecting.mp3", "voip_end.caf", "voip_fail.caf", "voip_ringback.caf")},
         **{tone: f"Resources/sounds/{tone}" for tone in ("call up.mp3", "call down.mp3", "reconnecting.mp3", "voip_group_unmuted.mp3", "voip_group_recording_started.mp3")}}


def run_script(script, *arguments):
    engine.run(sys.executable, "-B", script, *arguments, env=os.environ | {"PYTHONUTF8": "1"}, stdout=subprocess.DEVNULL)


def drawing(file):
    own = HERE / "Loom/icons" / file
    return own if own.is_file() else PACKAGES / "TelegramTheme/Sources/TelegramTheme/Icons" / file


def credentials(text, environment):
    values = []
    for literal, name, unset in ((r"apiId:\s*Int32 \{\s*return (\d+)", "TELEGRAM_API_ID", "9"), (r'apiHash:\s*String \{\s*return "(\w+)"', "TELEGRAM_API_HASH", "")):
        found = re.search(literal, text)
        values.append(found.group(1) if found else environment.get(name, unset))
    if not re.fullmatch(r"\d+", values[0]) or not re.fullmatch(r"\w*", values[1]):
        sys.exit("TELEGRAM_API_ID must be a number and TELEGRAM_API_HASH letters and digits")
    if not values[1]:
        print("TELEGRAM_API_ID and TELEGRAM_API_HASH are not set, so this client can show --sample but can't sign in", file=sys.stderr)
    return values


def app_colors(themes):
    source = read(PACKAGES / "ColorPalette/Sources/ColorPalette/DocumentColors.swift")
    gradient = re.search(r"premiumGradient = \[(.*?)\]", source)[1]
    stops = [f"#{value.lower()}ff" for value in re.findall(r"rgb: 0x(\w{6})", gradient)]
    keys = {key: stops[int(index)] for key, index in re.findall(r'"(\w+)": Self\.premiumGradient\[(\d)\]', source)}
    found = json.loads(read(themes))
    for theme in found.values():
        if isinstance(theme, dict):
            colors = theme["colors"]
            modal = {"modalDim": "#00000099", "modalContainer": colors["card"], "modalBorder": colors["grayText"][:7] + "1a"}
            theme["colors"] = {**keys, **modal, **colors}
    write(themes, json.dumps(found, indent=1))


def manifest():
    shared = read(engine.HERE / "Package.swift").replace('.product(name: "PlatformServices", package: "PlatformServices")', '"PlatformServices"')
    return read(HERE / "Package.swift").replace("let callsLibrary", shared[shared.index("let nativeLibrary"):shared.index("let package = ")] + "let callsLibrary", 1)


def build_base(base, cache):
    engine.build_engine(base, cache)
    write(base / "Package.swift", manifest())
    for name, source in CLIENT.items():
        engine.copy(source, base / name)
    for host in sorted((HERE / "Hosts").glob("*")):
        engine.copy(host, base / "Sources" / host.name)
    build_app(base, cache)
    configuration = next(text for text in map(read, (REPO / "packages/ApiCredentials/Sources/ApiCredentials").glob("*.swift")) if "apiHash" in text)
    identifier, secret = credentials(configuration, os.environ)
    write(base / "Sources/ClientSession/ClientCredentials.swift", f'enum ClientCredentials {{\n    static let id: Int32 = {identifier}\n    static let hash = "{secret}"\n}}\n')


def loom_source(cache):
    source = cache / f"loom-{LOOM_COMMIT}"
    if all((source / part).exists() for part in LOOM_PARTS):
        return source
    shutil.rmtree(source, ignore_errors=True)
    repository = PACKAGES / "Loom"
    if subprocess.run(["git", "cat-file", "-e", f"{LOOM_COMMIT}^{{commit}}"], cwd=repository, stderr=subprocess.DEVNULL).returncode:
        engine.run("git", "fetch", "-q", "origin", LOOM_COMMIT, cwd=repository)
    files.unpack(repository, LOOM_COMMIT, source, *LOOM_PARTS, "Devkit")
    return source


def build_app(base, cache):
    loom = loom_source(cache)
    desktop = loom / "Devkit/desktop"
    for name in LOOM_PARTS:
        engine.copy(loom / name, base / "loom" / name)
    engine.copy(PACKAGES / "LoomTelegram/Plugins/LoomScreensPlugin", base / "Plugins/LoomScreensPlugin")
    for name in DESKTOP_TARGETS:
        engine.copy(desktop / "Sources" / name, base / "Sources" / name)
    for name in ("gpui", "media"):
        engine.copy(loom / "Devkit" / name, base / "host" / name)
    app = base / "Sources/ClientApp"
    for source in sorted((desktop / "Sources/LoomDesktop").glob("*.swift")):
        if source.name not in DESKTOP_ONLY:
            engine.copy(source, app / "Desktop" / source.name)
    for name in sorted(WINDOWS_CLIPBOARD):
        write(app / "Desktop" / f"WindowsClipboard+{name}", f"#if os(Windows)\n{read(desktop / 'Sources/WindowsClipboard' / name)}#endif\n")
    for name, source in APP.items():
        (app / name).parent.mkdir(parents=True, exist_ok=True)
        text = APP_IMPORTS.sub("", read(source))
        write(app / name, f"#if os(macOS)\n{text}#endif\n" if name in SHARED else text)
    for name, source in PORTABLE.items():
        engine.copy(source, base / "Sources" / name)
    bundled = base / "Sources/TelegramMediaResources/LocalBundleResources.swift"
    text = read(bundled)
    for pattern, replacement in engine.RENAMES:
        text = pattern.sub(replacement, text)
    write(bundled, text)
    api = base / "Sources/LoomTelegramAPI"
    engine.copy(PACKAGES / "LoomTelegramAPI/Sources/LoomTelegramAPI", api)
    run_script(REPO / "tools/loom-bindings", "--app-data", RESOURCES / "TelegramLibraries.json", api / "AppData.swift")
    output = base / "app"
    run_script(desktop / "sync-fixtures.py", REPO, output, *(f"{name}={folder}" for name, folder in DOCUMENTS.items()))
    for name in WINDOWS:
        engine.copy(HERE / f"Loom/{name}.loom", output / f"fixtures/{name}.loom")
    app_colors(output / "assets/theme/themes.json")
    for mock in (output / "fixtures").glob("*.mock.json"):
        mock.unlink()
    files.use_unix_newlines(output)
    engine.copy(desktop / "windows/LoomDesktop.exe.manifest", output / "ClientApp.exe.manifest")
    engine.copy(REPO / "Telegram-Mac/Assets.xcassets/AppIcon.appiconset/Logo_256.png", output / "icon.png")
    table = read(REPO / "Telegram-Mac/en.lproj/Localizable.strings", "utf-16")
    lines = (re.sub(r'"\s*=\s*"', '" = "', line.strip(), count=1) for line in table.splitlines())
    write(output / "assets/Localizable.strings", "\n".join(line for line in lines if re.fullmatch(r'".+" = ".*";', line)) + "\n")
    icons = output / "assets/icons"
    engine.copy(HERE / "Loom/families", output / "assets/prelude/families")
    named = {f"{name}.svg" for window in WINDOWS for name in re.findall(r"theme:(\w+)", read(HERE / f"Loom/{window}.loom"))}
    for file in sorted(named | {icon["file"] for icon in ICONS.values()}):
        engine.copy(drawing(file), icons / file)
    write(icons / "client.poll.unchecked.svg", '<svg xmlns="http://www.w3.org/2000/svg" width="19" height="19" viewBox="0 0 19 19"><rect x="1" y="1" width="17" height="17" rx="4" fill="none" stroke="black"/></svg>')
    write(icons / "icons.json", json.dumps({**json.loads(read(icons / "icons.json")), **ICONS}, indent=1))
    media = output / "assets/media"
    names = json.loads(read(media / "media.json"))
    names = {name: file for name, file in names.items() if name.startswith("bubble.")}
    for name, file in ANIMATIONS.items():
        source = REPO / f"Resources/tgs/{file}.tgs"
        if source.exists():
            engine.copy(source, media / source.name)
            names[name] = source.name
    for path in media.iterdir():
        if path.name != "media.json" and path.name not in names.values():
            path.unlink()
    write(media / "media.json", json.dumps(names, indent=1))
    for tone, source in TONES.items():
        engine.copy(REPO / source, output / "assets/sounds" / tone)
    sample, clips = output / "assets/sample", CLIENT["playback"] / "tests/media"
    for name, source in {"photo.png": REPO / "images/tg.png", "photo.jpg": REPO / "Resources/premium/flecks.jpg", "sticker.webp": loom / "Devkit/media/fixtures/sample.webp", "sticker.tgs": REPO / "Resources/tgs/duck_empty.tgs",
                         "sticker.webm": clips / "sticker.webm", "emoji.webm": clips / "emoji.webm", "thumbsup.tgs": REPO / "Resources/tgs/thumbsup.tgs", "diamond.tgs": REPO / "Resources/tgs/diamond.tgs", "video.jpg": clips / "tone.jpg", **{f"{name}.mp4": clips / "tone.mp4" for name in ("video", "round", "animation")},
                         "animation.gif": clips / "count.gif", "voice.ogg": clips / "voice.ogg", "notes.txt": REPO / "LICENSE", "music.mp3": clips / "tone.mp3"}.items():
        engine.copy(source, sample / name)


def stage_client(scratch, output, cache):
    build_base(scratch, cache)
    engine.patch(scratch)
    engine.patch(scratch, recorded=PATCH)
    files.mirror(scratch, output / "tree", kept=files.BUILT)
    return output / "tree"


def main():
    parser = argparse.ArgumentParser(description="Stage the portable Telegram client sources")
    parser.add_argument("output", type=Path)
    output = parser.parse_args().output.resolve()
    engine.check_tools()
    engine.check_paths(REPO, output, tempfile.gettempdir())
    cache = output / "cache"
    cache.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=engine.extended(output), ignore_cleanup_errors=True) as scratch:
        base = Path(scratch) / "a"
        base.mkdir()
        print(stage_client(base, output, cache))


if __name__ == "__main__":
    main()
