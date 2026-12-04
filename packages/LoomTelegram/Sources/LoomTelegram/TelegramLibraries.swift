import LoomCore

public enum LoomChatHeaderAction: String, CaseIterable {
    case requestChat
    case removeFee
    case dismissPendingRequests
    case openPendingRequests
    case dismissPromo
    case openPromo
    case toggleTranslation
    case translationMenu
    case botManagerAvatar
    case toggleBotPaused
    case botSettingsMenu
    case manageBot
    case botAdMenu
    case dismissBotAd
    case openBotAd
    case openBotAdMedia
    case joinGroupCall
    case dismissPinned
    case activatePinnedButton
    case openPinned
    case pinnedMenu
    case addContact
    case blockContact
    case unarchive
    case shareContact
    case reportSpam
    case setBotPhoto
    case call
    case toggleForum
    case search
    case clusterMenu
    case sidePanel
    case previousSearchResult
    case nextSearchResult
    case searchFrom
    case searchCalendar
    case cancelSearch
    case openAvatar
    case openTitle
    case goBack
    case profilePremium
    case unlockSearchTags
    case searchTagsPremium
    case toggleMonoforum
    case selectMonoforum
    case monoforumMenu
    case moveMonoforum
    case selectSearchTag
    case searchTagMenu

    var parameters: [String] {
        switch self {
        case .selectMonoforum, .monoforumMenu:
            return ["namespace", "index"]
        case .moveMonoforum:
            return ["namespace", "from", "to"]
        case .selectSearchTag, .searchTagMenu:
            return ["namespace", "fileId"]
        default:
            return ["namespace"]
        }
    }
}

public enum LoomTelegramLibraries {}

extension LoomTelegramLibraries {
    public static let mockups = LoomLibrary(name: "mock", summary: "Fake data and harmless actions for Debug mockups. Mockups never reach the account.", functions: [
        LoomFunction("state", ["name"], access: .public, summary: "The value under name in the mockup's <name>.json, or nil."),
        LoomFunction("toast", ["text"], kind: .action, access: .public, summary: "Shows text in a toast."),
        LoomFunction("log", ["text"], kind: .action, access: .public, summary: "Writes text to the app log."),
        LoomFunction("close", kind: .action, access: .public, summary: "Closes the mockup."),
    ])
}

extension LoomTelegramLibraries {
    public static let messageFinder = LoomLibrary(name: "finder", summary: "Message Finder presentation and navigation.", functions: [
        LoomFunction("avatarColor", ["peer"], access: .app, summary: "Placeholder color for a sender."),
        LoomFunction("initials", ["title", "kind"], access: .app, summary: "Initials for a sender."),
        LoomFunction("time", ["timestamp"], access: .app, summary: "Time of day in the current locale."),
        LoomFunction("open", ["messageId", "threadId"], kind: .action, access: .app, summary: "Show the message in its chat.")
    ])
}

extension LoomTelegramLibraries {
    public static let widgetCarousel = LoomLibrary(name: "widgetCarousel", summary: "The carousel of interactive tip cards in the empty chat pane.", functions: [
        LoomFunction("firstReady", ["card"], kind: .source, access: .app, summary: "Reports true when the carousel's starting card, identified by its media name, is ready to display. Paging to a different card does not reset readiness."),
    ])
}

extension LoomTelegramLibraries {
    public static let chatHistoryDrawn = LoomLibrary(name: "chatHistoryDrawn", summary: "The drawn presentation of a realized chat history row.", functions: [
        LoomFunction("presentation", ["key", "revision"], kind: .pure, access: .app, summary: "Returns the prepared presentation for a row key and revision, or null for native hosting."),
    ])
}

extension LoomTelegramLibraries {
    public static let chatKeyboard = LoomLibrary(name: "chatKeyboard", summary: "The bot reply keyboard under a chat's input field.", functions: [
        LoomFunction("press", ["row", "index", "revision"], kind: .action, access: .app, summary: "Runs the button at the zero-based row and index if the revision still matches the current bot reply keyboard."),
    ])
}

extension LoomTelegramLibraries {
    public static let chatAccessory = LoomLibrary(name: "chatAccessory", summary: "The reply, edit, forward, link preview or suggested post panel above a chat's input field.", functions: [
        LoomFunction("tap", kind: .action, access: .app, summary: "Clicks the panel: scrolls to the replied message, or opens the suggested post editor."),
        LoomFunction("dismiss", kind: .action, access: .app, summary: "Closes the panel: drops the reply, forward or suggested post, cancels editing, or hides the link preview."),
        LoomFunction("menu", kind: .pure, access: .app, summary: "The panel's context menu as ui.menu records with lottie icons: link position and size, forward sender and caption options, reply to another chat, edit media options."),
        LoomFunction("pick", ["id"], kind: .action, access: .app, summary: "Runs the context menu item with the id from the latest chatAccessory.menu()."),
    ])
}

extension LoomTelegramLibraries {
    public static let inputContext = LoomLibrary(name: "inputContext", summary: "Text suggestions for the chat input and message search panels.", functions: [
        LoomFunction("inputText", kind: .pure, access: .app, summary: "Returns the effective input text used by the current chat interaction."),
        LoomFunction("escapeMarked", ["text"], kind: .pure, access: .app, summary: "Reports whether Escape dismissed selection for this exact input text."),
        LoomFunction("markEscape", ["text"], kind: .action, access: .app, summary: "Records the input text at which Escape dismissed selection."),
        LoomFunction("clearEscape", kind: .action, access: .app, summary: "Removes the shared Escape mark after the input text changes."),
        LoomFunction("activate", ["id"], kind: .action, access: .app, summary: "Activates this suggestion. A locked bot command shows a timeout tooltip when its row is visible, then sends slowModeTooltipShown."),
        LoomFunction("complete", ["id"], kind: .action, access: .app, summary: "Completes the input from a peer, command or regular hashtag. Other suggestions leave the input alone."),
        LoomFunction("center", ["id"], kind: .action, access: .app, summary: "Centres this suggestion in the resized panel without animation or a selection flash."),
        LoomFunction("scrollTop", kind: .action, access: .app, summary: "Resets the suggestion list to its top without animation."),
        LoomFunction("keyboardReveal", ["id", "edge", "previous"], optional: 1, kind: .action, access: .app, summary: "Reveals the keyboard selection at the requested edge without paginating search results."),
        LoomFunction("clickMedia", ["id"], kind: .action, access: .app, summary: "Sends or opens the sticker, GIF or inline media result with this id, animating from its cell."),
        LoomFunction("mediaMenu", ["id"], kind: .action, access: .app, summary: "Shows the context menu of the media result with this id at the current menu event."),
        LoomFunction("peek", kind: .action, access: .app, summary: "Opens the long-press preview of the media cell under the mouse."),
    ])
}

extension LoomTelegramLibraries {
    public static let chatChips = LoomLibrary(name: "chatChips", summary: "The chip row above a custom chat's input field (agent and AI chats): the attach button and option chips.", functions: [
        LoomFunction("toggle", ["index"], kind: .action, access: .app, summary: "Toggles the on/off chip at the zero-based index."),
        LoomFunction("menu", ["index"], kind: .pure, access: .app, summary: "The menu of the chip at the zero-based index as ui.menu records with lottie icons."),
        LoomFunction("attachMenu", kind: .pure, access: .app, summary: "The attach menu (photos, files, and the chat's other attachments) as ui.menu records."),
        LoomFunction("pick", ["id"], kind: .action, access: .app, summary: "Runs the menu item with the id from the latest chatChips.menu() or chatChips.attachMenu()."),
    ])
}

extension LoomTelegramLibraries {
    public static let chatPaidStars = LoomLibrary(name: "chatPaidStars", summary: "The send button of a chat where messages cost Stars: an accent capsule with the star icon and the price.", functions: [
        LoomFunction("send", kind: .action, access: .app, sensitive: .money, summary: "Sends the message as the send button does, paying the shown price."),
    ])
}

extension LoomTelegramLibraries {
    public static let chatStaged = LoomLibrary(name: "chatStaged", summary: "The staged file tiles above a custom chat's input field (agent and AI chats): photos, files, locations and lists waiting to be sent.", functions: [
        LoomFunction("edit", ["id"], kind: .action, access: .app, summary: "Opens the photo editor for the staged image with the id."),
        LoomFunction("remove", ["id"], kind: .action, access: .app, summary: "Removes the staged file with the id."),
        LoomFunction("menu", ["id"], kind: .pure, access: .app, summary: "The staged file's context menu (edit, show in Finder, remove) as ui.menu records with lottie icons."),
        LoomFunction("pick", ["id"], kind: .action, access: .app, summary: "Runs the menu item with the id from the latest chatStaged.menu()."),
    ])
}

extension LoomTelegramLibraries {
    public static let chatInputMenu = LoomLibrary(name: "chatInputMenu", summary: "The menus of a chat's input panel buttons (send, voice, message effect, attach): the host sends them to the screen's menu(items) handler as ui.menu records.", functions: [
        LoomFunction("pick", ["id"], kind: .action, access: .app, summary: "Runs the menu item with the id from the latest menu the input panel showed."),
        LoomFunction("hover", ["id"], kind: .action, access: .app, summary: "Runs the hover preview of the menu item with the id from the latest menu the input panel showed."),
    ])
}

extension LoomTelegramLibraries {
    public static let mainTabBar = LoomLibrary(name: "mainTabBar", summary: "Selects a page in the current window’s floating main tab bar.", functions: [
        LoomFunction("select", ["index"], kind: .action, access: .app, summary: "Selects the tab at the zero-based index in the current visible tab order and animates the native tab bar and page transition."),
        LoomFunction("menuPick", ["id"], kind: .action, access: .app, summary: "Runs the item with this id from the tab menu the window last showed through `on menu(items)` (Read All on the chats and AI assistant tabs, the fast settings menu of the settings tab)."),
        LoomFunction("menuHover", ["id"], kind: .action, access: .app, summary: "Runs the hover callback of the item with this id from the last tab menu, if it has one."),
    ])
}

extension LoomTelegramLibraries {
    public static let mainShell = LoomLibrary(name: "mainShell", summary: "The main window shell around the chat list: the network connection pill and the app update capsule over the sidebar.", functions: [
        LoomFunction("connecting", kind: .source, access: .app, summary: "Reports the account's network connection state as {visible, text, progress, width}: visible is false while online, text is the localized connecting, waiting for network or updating line, progress whether the spinner shows, width the expanded pill width in points (10 + 20 spinner + 8 + one line of text at 13 medium + 14)."),
        LoomFunction("update", kind: .source, access: .app, summary: "Reports the staged app update as {phase, width, commonForeground, importantForeground, criticalForeground}: phase is unavailable, ready, critical or installing; width is the capsule width with the \"Update Telegram\" title (one line at 14 medium + 40); the foregrounds are #000000 or #ffffff for the accent, green and red tints of the current theme."),
        LoomFunction("install", kind: .action, access: .app, summary: "Invokes the desktop updater to install the staged Telegram update and relaunch the app."),
    ])
}

extension LoomTelegramLibraries {
    public static let chatHeader = LoomLibrary(name: "chatHeader", summary: "Actions of the panels under the chat title bar (the chat header stack).", functions: [
        LoomFunction("restartTopic", kind: .action, access: .app, summary: "Reopens the closed forum topic of the current chat, as the legacy Reopen Topic panel does."),
        LoomFunction("panel", kind: .source, access: .app, summary: "The panel's content from the chat header state, one record per panel document: chat.header.actions {buttons: [{id, title, color, icon}], dismiss, areaInset, height, fit}, chat.header.translate {text, translated, actionsWidth, actionsY}, chat.header.requestchat {spans, text}, chat.header.botmanager {avatar, title, status, stop, showStop}, chat.header.removepaid {spans, text}."),
        LoomFunction("dismiss", kind: .action, access: .app, summary: "Hides the peer status panel (chatInteraction.dismissPeerStatusOptions)."),
    ] + LoomChatHeaderAction.allCases.map {
        LoomFunction($0.rawValue, $0.parameters, kind: .action, access: .app, summary: "Handles the \($0.rawValue) action in the header part identified by namespace.")
    })
}

extension LoomTelegramLibraries {
    public static let chatScreenChrome = LoomLibrary(name: "chatScreenChrome", summary: "The chat screen chrome over the history: the scroll-down, mentions, reactions and poll votes buttons and the toast, star reaction and video processing pills.", functions: [
        LoomFunction("tap", ["id"], kind: .action, access: .app, summary: "Clicks the navigation button with this id (scroller, mentions, reactions, pollVotes) as a click on the legacy button."),
        LoomFunction("longPress", ["id"], kind: .action, access: .app, summary: "Long-presses the navigation button with this id (scroller, mentions, reactions, pollVotes) as a long mouse down on the legacy button."),
        LoomFunction("tapOverlay", ["name"], kind: .action, access: .app, summary: "Clicks an overlay pill: toast, star (the star reaction undo), video (the video processing tooltip) or videoAction (its View button)."),
    ])
}

extension LoomTelegramLibraries {
    public static let chatMonoforum = LoomLibrary(name: "chatMonoforum", summary: "The vertical topics column of a monoforum or bot forum chat.", functions: [
        LoomFunction("toggle", kind: .action, access: .app, summary: "Switches the topics between the side column and the tabs under the chat header."),
        LoomFunction("select", ["index"], kind: .action, access: .app, summary: "Opens the row at the zero-based index: 0 is All chats (New chat for a bot forum managed by the user), the others the topics in column order."),
        LoomFunction("menu", ["index"], kind: .action, access: .app, summary: "Shows the context menu of the row at the zero-based index at the current menu event."),
        LoomFunction("move", ["from", "to"], kind: .action, access: .app, summary: "Moves a pinned topic between the row indexes and saves the new pinned order."),
    ])
}

extension LoomTelegramLibraries {
    public static let chatInputDisallow = LoomLibrary(name: "chatInputDisallow", summary: "The cover over a chat input field where sending text is restricted.", functions: [
        LoomFunction("tap", kind: .action, access: .app, summary: "Shows why sending messages is restricted, as a click on the legacy restricted input does."),
    ])
}

extension LoomTelegramLibraries {
    public static let chatInputAttach = LoomLibrary(name: "chatInputAttach", summary: "The attach button at the leading edge of a chat's input panel.", functions: [
        LoomFunction("tap", kind: .action, access: .app, summary: "Clicks the button as the legacy button does."),
        LoomFunction("long", kind: .action, access: .app, summary: "Long-presses the button: shows its menu when it has one."),
        LoomFunction("menu", kind: .action, access: .app, summary: "Right-clicks the button: shows its menu when it has one."),
        LoomFunction("drag", ["dx", "dy", "ended"], kind: .action, access: .app, summary: "Stretches the button's input glass by the drag offset in points while pressed, and lifts it off when ended is true."),
    ])
}

extension LoomTelegramLibraries {
    public static let chatInputAI = LoomLibrary(name: "chatInputAI", summary: "The AI translate button next to the attach button of a chat's input panel.", functions: [
        LoomFunction("tap", kind: .action, access: .app, summary: "Clicks the button as the legacy button does."),
        LoomFunction("long", kind: .action, access: .app, summary: "Long-presses the button: shows its menu when it has one."),
        LoomFunction("menu", kind: .action, access: .app, summary: "Right-clicks the button: shows its menu when it has one."),
        LoomFunction("drag", ["dx", "dy", "ended"], kind: .action, access: .app, summary: "Stretches the button's input glass by the drag offset in points while pressed, and lifts it off when ended is true."),
    ])
}

extension LoomTelegramLibraries {
    public static let chatInputExpand = LoomLibrary(name: "chatInputExpand", summary: "The expand button over a chat's input field that opens the rich text editor.", functions: [
        LoomFunction("tap", kind: .action, access: .app, summary: "Clicks the button as the legacy button does."),
        LoomFunction("long", kind: .action, access: .app, summary: "Long-presses the button: shows its menu when it has one."),
        LoomFunction("menu", kind: .action, access: .app, summary: "Right-clicks the button: shows its menu when it has one."),
        LoomFunction("drag", ["dx", "dy", "ended"], kind: .action, access: .app, summary: "Stretches the button's input glass by the drag offset in points while pressed, and lifts it off when ended is true."),
    ])
}

extension LoomTelegramLibraries {
    public static let chatInputBotMenu = LoomLibrary(name: "chatInputBotMenu", summary: "The bot menu pill at the leading edge of a bot chat's input panel.", functions: [
        LoomFunction("tap", kind: .action, access: .app, summary: "Opens the bot's command list or menu web app, as the legacy bot menu button does."),
        LoomFunction("drag", ["dx", "dy", "ended"], kind: .action, access: .app, summary: "Stretches the pill's input glass by the drag offset in points while pressed, and lifts it off when ended is true."),
    ])
}

extension LoomTelegramLibraries {
    public static let chatInputActions = LoomLibrary(name: "chatInputActions", summary: "The buttons inside a chat's input field: emoji, shortcuts, bot keyboard, channel mute, gift, suggest post, scheduled messages and the secret chat timer.", functions: [
        LoomFunction("tap", ["id"], kind: .action, access: .app, summary: "Clicks the shown button with the id (entertainments, shortcuts, keyboard, mute, gift, suggestPost, scheduled, secretTimer) as the legacy button does."),
        LoomFunction("long", ["id"], kind: .action, access: .app, summary: "Long-presses the shown button with the id: shows the shortcuts or secret timer menu."),
        LoomFunction("menu", ["id"], kind: .action, access: .app, summary: "Right-clicks the shown button with the id: shows the shortcuts or secret timer menu."),
        LoomFunction("hover", ["id", "hovering"], kind: .action, access: .app, summary: "Reports the mouse entering or leaving the button with the id; hovering the emoji button opens the emoji popover after a delay."),
    ])
}

extension LoomTelegramLibraries {
    public static let chatInputSend = LoomLibrary(name: "chatInputSend", summary: "The send button cluster at the trailing edge of a chat's input panel: send, paid send, voice or video record, stop, cancel, upload progress and slow mode.", functions: [
        LoomFunction("tap", ["part"], kind: .action, access: .app, summary: "Clicks the part (send, paid, voice, stop, cancel, progress, slow) when it is the shown one: sends, toggles voice and video mode with its tooltip, stops generation, cancels the inline upload or shows the slow mode tooltip."),
        LoomFunction("long", ["part"], kind: .action, access: .app, summary: "Long-presses the shown part: the send options menu on send, recording on voice."),
        LoomFunction("menu", ["part"], kind: .action, access: .app, summary: "Right-clicks the shown part: the send options menu on send, the voice language menu on voice."),
        LoomFunction("hover", ["part", "hovering"], kind: .action, access: .app, summary: "Reports the mouse entering or leaving the part."),
        LoomFunction("drag", ["part", "dx", "dy", "ended"], kind: .action, access: .app, summary: "Stretches the part's input glass by the drag offset in points while pressed, and lifts it off when ended is true."),
        LoomFunction("record", kind: .action, access: .app, summary: "Starts recording a voice or video message, as the VoiceOver record action of the voice button."),
    ])
}

extension LoomTelegramLibraries {
    public static let chatInputState = LoomLibrary(name: "chatInputState", summary: "The panel that replaces a chat's input field: join, unblock, start bot, frozen account, setup, restricted and news panels.", functions: [
        LoomFunction("action", kind: .action, access: .app, summary: "Clicks the panel's button: runs its action, or adds the news channel."),
        LoomFunction("menu", kind: .action, access: .app, summary: "Shows the news panel's menu at the current menu event."),
        LoomFunction("link", ["url"], kind: .action, access: .app, summary: "Opens a link in the panel text; premium opens the Premium boarding screen."),
        LoomFunction("addition", ["side"], kind: .action, access: .app, summary: "Clicks the extra button on the left or right side of the panel."),
    ])
}

extension LoomTelegramLibraries {
    public static let chatInputSelection = LoomLibrary(name: "chatInputSelection", summary: "The delete and forward buttons that replace a chat's input field while messages are selected.", functions: [
        LoomFunction("tap", ["id"], kind: .action, access: .app, summary: "Clicks delete or forward for the selected messages; a restricted forward shows a toast."),
    ])
}

extension LoomTelegramLibraries {
    public static let chatInputSendAs = LoomLibrary(name: "chatInputSendAs", summary: "The send-as avatar at the leading edge of a chat's input panel.", functions: [
        LoomFunction("tap", kind: .action, access: .app, summary: "Shows the menu of peers to send as."),
    ])
}

extension LoomTelegramLibraries {
    public static let chatInputRecording = LoomLibrary(name: "chatInputRecording", summary: "The voice and video message recording panel in a chat's input and its floating controls.", functions: [
        LoomFunction("delete", kind: .action, access: .app, summary: "Discards the recording after the legacy confirmation, or cancels the transcription in progress."),
        LoomFunction("play", kind: .action, access: .app, summary: "Plays or pauses the recorded preview."),
        LoomFunction("seek", kind: .action, access: .app, summary: "Seeks the recorded preview to the mouse position on the waveform."),
        LoomFunction("trimCommit", ["end"], kind: .action, access: .app, summary: "Applies the trim range after a click on the start or end handle."),
        LoomFunction("trimDrag", ["end", "dx", "ended"], kind: .action, access: .app, summary: "Moves the start or end trim handle by dx points; ended applies the range."),
        LoomFunction("round", ["id"], kind: .action, access: .app, summary: "Clicks a floating control: pause, once (view once) or transcribe."),
        LoomFunction("menu", ["id"], kind: .action, access: .app, summary: "Shows the transcription language menu from the transcribe control or the recording blob."),
    ])
}

extension LoomTelegramLibraries {
    public static let chatInputActionChips = LoomLibrary(name: "chatInputActionChips", summary: "The action chips above a custom chat's input field.", functions: [
        LoomFunction("tap", ["id"], kind: .action, access: .app, summary: "Runs the chip with the id."),
        LoomFunction("menu", ["id"], kind: .action, access: .app, summary: "Shows the context menu of the chip with the id."),
    ])
}

extension LoomTelegramLibraries {
    public static let chatInputDictation = LoomLibrary(name: "chatInputDictation", summary: "The enhance pill over a chat's input field after dictation.", functions: [
        LoomFunction("enhance", kind: .action, access: .app, summary: "Enhances the dictated text with the current style."),
        LoomFunction("styles", kind: .action, access: .app, summary: "Shows the enhance style menu, or enhances when there is no menu."),
    ])
}

extension LoomTelegramLibraries {
    public static let videoRecorder = LoomLibrary(name: "videoRecorder", summary: "Runs the round video message recorder opened from a chat or story reply. Each recorder owns its own capture session and preview.", functions: [
        LoomFunction("status", kind: .source, access: .app, summary: "Reports capture changes as {kind, revision}. Kind is the capture status case name: idle, startingRecording, recording, paused, madeThumbnail, stoppingRecording, finishRecording, stopped or failed. Revision changes even when two events have the same kind."),
        LoomFunction("duration", ["active"], kind: .source, access: .app, summary: "Watches the total recorded duration in seconds, including earlier segments, while active is true."),
        LoomFunction("previewCommands", kind: .source, access: .app, summary: "Receives preview commands from the reply composer as {trimRange, seekTo, play, revision}. TrimRange is {lowerBound, upperBound} in seconds or nil, seekTo is the requested position in seconds, and play requests playback after seeking."),
        LoomFunction("start", kind: .action, access: .app, summary: "Attaches the camera to the preview and starts recording."),
        LoomFunction("showLive", kind: .action, access: .app, summary: "Shows the mirrored live camera and marks the start or resumption of recording in analytics."),
        LoomFunction("showPaused", kind: .action, access: .app, summary: "Loops the current recorded segment or composition in the preview and marks the pause in analytics."),
        LoomFunction("showFinished", kind: .action, access: .app, summary: "Replaces the camera or paused player with the finished video's looping preview."),
        LoomFunction("seekPreview", ["range", "seek", "play"], kind: .action, access: .app, summary: "Applies the trim bounds, seeks the paused preview to the given time in seconds, and resumes playback when requested."),
        LoomFunction("saveThumbnail", kind: .action, access: .app, summary: "Blurs the thumbnail made by the current recording and saves it as the last video message thumbnail."),
        LoomFunction("stopCapture", kind: .action, access: .app, summary: "Stops the camera and microphone capture session after recording reaches a terminal state."),
        LoomFunction("fail", kind: .action, access: .app, summary: "Records a failure to prepare the video message in analytics."),
        LoomFunction("cancel", kind: .action, access: .app, summary: "Cancels the recording and discards its unsent media."),
        LoomFunction("submitAtLimit", ["event"], kind: .action, access: .app, summary: "Finalizes and sends the recording through its original chat or story reply callback. Replies to on event(accepted) when submission has been accepted or declined. An accepted send continues after dismissal."),
    ])
}

extension LoomTelegramLibraries {
    public static let quickPreview = LoomLibrary(name: "quickPreview", summary: "The sticker, GIF, photo or video preview shown while the mouse button is held over media in Telegram.", functions: [
        LoomFunction("track", ["dragEvent", "releaseEvent"], kind: .action, access: .app, summary: "Tracks the current press until mouse release. Replies to dragEvent with the preview number for media under the pointer, or nil over empty space. Replies to releaseEvent with true when a view under the pointer can receive the closing animation."),
    ])
}

extension LoomTelegramLibraries {
    public static let folders = LoomLibrary(name: "folders", summary: "Chat folders of the current account (Settings > Chat Folders): the folder list with chat counts, recommended folders, the tab bar position and folder tags.", functions: [
        LoomFunction("list", kind: .source, access: .app, summary: "Source: a record ready (false until the first load), premium, limit (how many folders the account may have), maxLimit (the Premium limit), sidebar (tabs on the left), showTags, filters (records id, title (the custom folder name, or nil for All Chats), spans (custom emoji spans for the custom name), all (the All Chats folder, not editable), icon (image name of the folder icon), iconWidth, count (chats in the folder, 0 hides it), tag (image name of the colour tag and/or shared mark, \"\" for none), tagWidth, tagHeight, shared) and suggested (records index, title, text)."),
        LoomFunction("open", ["id"], kind: .action, access: .app, summary: "Opens the folder editor for the folder with this id."),
        LoomFunction("create", kind: .action, access: .app, summary: "Opens the editor for a new folder."),
        LoomFunction("limitReached", kind: .action, access: .app, summary: "Shows the Premium folder limit screen."),
        LoomFunction("addRecommended", ["index"], kind: .action, access: .app, summary: "Adds the recommended folder at this index of list().suggested."),
        LoomFunction("move", ["from", "to"], kind: .action, access: .app, summary: "Moves a folder of list().filters from one index to another and saves the order."),
        LoomFunction("setSidebar", ["on"], kind: .action, access: .app, summary: "Shows the folder tabs on the left (true) or at the top (false)."),
        LoomFunction("setTags", ["on"], kind: .action, access: .app, summary: "Shows or hides folder tags in the chat list (Premium)."),
        LoomFunction("tagsPremium", kind: .action, access: .app, summary: "Shows the notice that folder tags need Premium, with Learn More opening the Premium feature."),
        LoomFunction("addChats", ["id"], kind: .action, access: .app, summary: "Opens the chat picker that adds chats to the folder with this id."),
        LoomFunction("share", ["id"], kind: .action, access: .app, summary: "Opens the sharing of the shared folder with this id."),
        LoomFunction("deleteShared", ["id"], kind: .action, access: .app, summary: "Starts deleting the shared folder with this id (its own confirmation, leaving its chats)."),
        LoomFunction("remove", ["id"], kind: .action, access: .app, summary: "Deletes the folder with this id; ask first with ui.confirm."),
    ])
}

extension LoomTelegramLibraries {
    public static let foldersSidebar = LoomLibrary(name: "foldersSidebar", summary: "The chat folders column on the left of the chat list.", functions: [
        LoomFunction("select", ["id"], kind: .action, access: .app, summary: "Opens the folder with this id in the chat list."),
        LoomFunction("menu", ["id"], kind: .action, access: .app, summary: "Shows the context menu of the folder with this id at the current menu event."),
        LoomFunction("move", ["from", "to"], kind: .action, access: .app, summary: "Moves a folder between the column indexes and saves the new folder order."),
    ])
}

extension LoomTelegramLibraries {
    public static let webTransfer = LoomLibrary(name: "webTransfer", summary: "The account chooser for a mini app's secure storage import.", functions: [
        LoomFunction("model", kind: .source, access: .app, summary: "Source: the requesting bot's name and eligible accounts, with only display names and creation timestamps."),
        LoomFunction("date", ["timestamp"], kind: .pure, access: .app, summary: "Formats a previous account's creation timestamp using the app's full date format."),
        LoomFunction("revealAccount", ["id"], kind: .action, access: .app, summary: "Scrolls the invalid account row to the top if the row is outside the viewport."),
        LoomFunction("select", ["index"], kind: .action, access: .app, summary: "Returns the selected account to the secure storage import caller."),
    ])
}

extension LoomTelegramLibraries {
    public static let account = LoomLibrary(name: "account", summary: "The current Telegram account. Actions here change the account and are reserved for app-shipped screens.", functions: [
        LoomFunction("logout", kind: .action, access: .app, example: "account.logout()", sensitive: .signIn, summary: "Logs out of the current account at once. Ask first with ui.confirm."),
        LoomFunction("add", kind: .action, access: .app, example: "account.add()", sensitive: .signIn, summary: "Starts adding another account (the login flow)."),
        LoomFunction("canAdd", kind: .source, access: .app, returnType: "bool", example: "state canAdd = true from account.canAdd()", summary: "Source: true while another account can be added (fewer than the account limit)."),
        LoomFunction("logoutWarning", kind: .async, access: .app, returnType: "string", example: "let warning = await account.logoutWarning()", summary: "Loads the current logout warning before asking for confirmation."),
        LoomFunction("isPremium", kind: .source, access: .user, returnType: "bool", example: "state premium = false from account.isPremium()", summary: "Source: true while the account has Telegram Premium."),
        LoomFunction("personalChannels", kind: .source, access: .app, returnType: "record", example: "state channels = nil from account.personalChannels()", summary: "Source: the channels the account may show on its profile as its personal channel, as a record: ready (false until the list loads), channels (records id, the channel id as a string, and subscribers, its subscriber count or nil when unknown; public channels the account owns, hidden chats left out, in the server's order) and selected (the id of the current personal channel, \"\" when none)."),
        LoomFunction("setPersonalChannel", ["id"], parameterTypes: ["string"], kind: .action, access: .app, example: "account.setPersonalChannel(channelId)", summary: "Shows the channel with this id on the account's profile as its personal channel; an empty id removes the personal channel."),
    ])
}

extension LoomTelegramLibraries {
    public static let navigate = LoomLibrary(name: "navigate", summary: "Opens other parts of the app.", functions: [
        LoomFunction("passcode", kind: .action, access: .user, example: "navigate.passcode()", summary: "Opens the app's Passcode Lock settings screen."),
        LoomFunction("storage", kind: .action, access: .user, example: "navigate.storage()", summary: "Opens Storage Usage, where the cache can be cleared."),
        LoomFunction("changePhone", kind: .action, access: .app, example: "navigate.changePhone()", summary: "Starts changing the account's phone number."),
        LoomFunction("support", kind: .action, access: .user, example: "navigate.support()", summary: "Opens a chat with Telegram support."),
        LoomFunction("faq", kind: .action, access: .user, example: "navigate.faq()", summary: "Opens the Telegram FAQ article in the app or browser."),
        LoomFunction("premium", ["source", "openFeatures"], parameterTypes: ["string", "bool"], optional: 2, kind: .action, access: .user, example: "navigate.premium(\"settings\", true)", summary: "Shows the Telegram Premium page. Source names the feature that led there and defaults to settings. Pass true for openFeatures to show the feature details immediately."),
        LoomFunction("back", kind: .action, access: .user, example: "navigate.back()", summary: "Closes the current screen or modal. A pushed screen with `on back()` leaves without running it again, so the handler can confirm and then call navigate.back()."),
        LoomFunction("link", ["url"], parameterTypes: ["string"], kind: .action, access: .user, example: "navigate.link(\"https://telegram.org\")", summary: "Opens url in the browser after the Lockdown Mode check for links: asks first when Lockdown Mode wants that, and shows a notice instead when links are blocked."),
        LoomFunction("aiChat", kind: .action, access: .user, example: "navigate.aiChat()", summary: "Opens the chat with the AI assistant."),
        LoomFunction("chat", ["peerId"], parameterTypes: ["string"], kind: .action, access: .app, example: "navigate.chat(peerId)", summary: "Opens the Telegram chat for the packed peer id, supplied as a decimal string. The current screen stays open until it explicitly closes."),
        LoomFunction("createChannel", kind: .action, access: .user, example: "navigate.createChannel()", summary: "Starts creating a new channel (the compose flow)."),
        LoomFunction("aiAgentAccess", kind: .action, access: .user, example: "navigate.aiAgentAccess()", summary: "Pushes Agent Access, the list of what the AI assistant and each custom agent may reach."),
    ])
}

extension LoomTelegramLibraries {
    public static let ui = LoomLibrary(name: "ui", summary: "Dialogs and notices shown by the app on behalf of a screen. Replies come back as `on` handlers.", functions: [
        LoomFunction("confirm", ["event", "title", "text", "button", "destructive", "cancel"], parameterTypes: ["string", "string?", "string", "string", "bool", "string"], optional: 3, kind: .action, access: .user, example: "ui.confirm(\"confirmed\", \"Delete\", \"Remove item?\", \"Delete\", true)", summary: "Shows a confirmation (title, text, an OK button named button); when the user agrees, runs the screen's `on <event>()` handler. destructive makes the button red. A nil title shows the app name, as legacy verifyAlert's default header; cancel names the cancel button (Cancel when omitted or empty)."),
        LoomFunction("confirm", ["title", "text", "button", "destructive", "cancel"], parameterTypes: ["string?", "string", "string", "bool", "string"], optional: 3, kind: .async, access: .user, returnType: "bool", example: "await ui.confirm(\"Delete\", \"Remove item?\")", summary: "Shows a confirmation dialog and resolves to true when the user confirms or false when cancelled or dismissed. destructive makes the button red. A nil title shows the app name; cancel names the cancel button."),
        LoomFunction("choose", ["event", "text", "option", "title"], parameterTypes: ["string", "string", "string", "string?"], optional: 1, kind: .action, access: .user, example: "ui.choose(\"picked\", \"Save changes?\", \"Discard\", \"Unsaved\")", summary: "Shows text with OK, Cancel and a third button named option (none when option is \"\"); runs `on <event>(choice)` with 0 for OK and 1 for the option, nothing on Cancel. title is the alert header (the app name when left out), as legacy verifyAlert_button(header:)."),
        LoomFunction("choose", ["text", "option", "title"], parameterTypes: ["string", "string", "string?"], optional: 1, kind: .async, access: .user, returnType: "int?", example: "await ui.choose(\"Save changes?\", \"Discard\")", summary: "Shows text with OK, Cancel and an optional third button named option; resolves to 0 for OK, 1 for the option, or nil when cancelled or dismissed."),
        LoomFunction("confirmOption", ["event", "text", "button", "option", "title", "checked"], parameterTypes: ["string", "string", "string", "string", "string?", "bool"], optional: 2, kind: .action, access: .user, example: "ui.confirmOption(\"cleared\", \"Clear cache?\", \"Clear\", \"Also delete drafts\")", summary: "Shows a confirmation with text, an OK button named button and an unchecked checkbox titled option, as legacy verifyAlert(option:); when the user agrees, runs `on <event>(checked)` with the checkbox state. Cancelling runs nothing. title, when given, is the alert header; checked: true starts with the checkbox ticked (legacy verifyAlert's default)."),
        LoomFunction("menu", ["event", "items", "hoverEvent"], parameterTypes: ["string", "[any]", "string"], optional: 1, kind: .action, access: .user, example: "ui.menu(\"picked\", [[\"title\": \"Copy\", \"id\": \"copy\"], [\"title\": \"Delete\", \"id\": \"del\", \"destructive\": true]])", summary: "Shows the app's menu at the click that ran the handler: the right click of an onMenu, the mouse down of a tapOnPress row such as SelectorRow, or the focused element for the keyboard. items is a list of titles or records [\"title\": t, \"id\": x, \"destructive\": true, \"icon\": \"menu_delete\", \"separator\": true, \"checked\": true, \"enabled\": false, \"spans\": [rich title spans], \"hover\": true, \"key\": \"⌘R\", \"wrap\": 240, \"items\": [submenu records]] (icon names a menu animation; destructive draws the item red; checked draws the checkmark of the current choice; enabled false greys the item out and makes it unpickable; spans draws a rich title such as custom emoji, legacy attributedTitle, with title as its plain text; key shows a key equivalent (⌘S, ⌘C, ⌘R or ⌘E) that also picks the item while the menu is open; wrap gives a row a fixed width and lets its title wrap over several lines (legacy removeTail: false with overrideWidth, e.g. an info row); items makes the item open a submenu of the same records, whose picks run the same handler). The pick runs `on <event>(value)`: the item's id, or its index in items when it has none. With hoverEvent, an item with hover true runs `on <hoverEvent>(value)` once the pointer has rested on it for 0.5 s (legacy ContextMenuItem.hover, e.g. a sound preview)."),
        LoomFunction("popover", ["anchor", "kind", "event"], parameterTypes: ["string", "string", "string"], kind: .action, access: .user, example: "ui.popover(\"stickerRow\", \"sticker\", \"pickedSticker\")", summary: "Shows the app's popover of this kind under the element with id anchor, placed as legacy showPopover(for:, edge: .maxY, static: true) places it under a row's value. kind \"sticker\" is the sticker picker (the sticker panel in intro mode, nothing is sent): a pick closes it and runs `on <event>(sticker)` with sticker as the Media name \"sticker:<fileId>\", which the screen can show at once (Media(sticker)). Does nothing when no element has that id or a popover is already shown."),
        LoomFunction("pickDate", ["event", "current", "title", "done", "ahead"], parameterTypes: ["string", "number?", "string", "string", "number"], optional: 1, kind: .action, access: .user, example: "ui.pickDate(\"scheduled\", nil, \"Schedule\", \"Send\")", summary: "Shows the app's date and time picker titled title, with a done button named done. It starts at current (a timestamp in seconds; nil or 0 starts an hour from now), moved to at least ahead seconds from now when ahead is given. The pick runs `on <event>(seconds)`."),
        LoomFunction("toast", ["text", "title"], parameterTypes: ["string", "string"], optional: 1, kind: .action, access: .user, example: "ui.toast(\"Copied to clipboard\")", summary: "Shows a short notice over the window; with a title, the title is a bold line above the text (legacy showModalText title)."),
        LoomFunction("done", ["value"], parameterTypes: ["any"], optional: 1, kind: .action, access: .user, example: "ui.done(result)", summary: "Finishes the screen: hands value to whoever presented it (LoomScreens.make onResult) and closes it (its modal, or back in navigation)."),
        LoomFunction("push", ["screen", "state", "event"], parameterTypes: ["string", "record", "string"], optional: 2, kind: .action, access: .app, example: "ui.push(\"settings.archive\", [\"enabled\": true], \"archiveDone\")", summary: "Pushes the bundled Loom screen with id screen as a page over this one, with legacy's push animation. Inside a modal it goes into the same modal with a back arrow and the page's own title (Escape and the arrow pop it); on a pushed screen it goes onto the navigation stack. The page starts with state (a record of initial slot values) and gets this screen's libraries, account, media and images. `ui.done(value)` on the page pops it and then runs `on <event>(value)` here; back and Escape pop it without an event. The modal button stays with the root screen."),
        LoomFunction("open", ["screen", "state", "presentation"], parameterTypes: ["string", "record", "string"], optional: 2, kind: .action, access: .user, example: "ui.open(\"settings.privacy\", [\"focus\": \"lockdown\"])", summary: "Opens the screen registered under id screen (LoomScreenRegistry) with its own libraries, starting with state as its initial slot values. presentation is \"push\", \"modal\" or \"automatic\" (the default: a screen whose meta presentation is modal opens as a modal, any other is pushed onto this screen's navigation). A screen registered as app-only does not open from a screen with lower trust, such as a plugin."),
        LoomFunction("closeModals", ["currentWindowOnly"], parameterTypes: ["bool"], optional: 1, kind: .action, access: .user, example: "ui.closeModals(true)", summary: "Closes open modals, including the one this screen is in. Pass true to close only modals presented in the screen's window."),
        LoomFunction("reveal", ["id", "flash"], parameterTypes: ["string", "bool"], optional: 1, kind: .action, access: .user, example: "ui.reveal(\"row.privacy\")", summary: "Scrolls the element with that id (a row's `.id`) to the centre and flashes it, like settings search does. Waits until the element exists when the screen's data comes later. flash: false only scrolls."),
        LoomFunction("revealMinimal", ["id", "edge", "previous"], parameterTypes: ["string", "string", "string?"], optional: 1, kind: .action, access: .user, example: "ui.revealMinimal(selectedId, \"top\", prevId)", summary: "Scrolls the row with this `.id` like TableView keyboard selection. Pass \"top\" for Down or \"bottom\" for Up, including when selection wraps. A fully visible row stays in place. Otherwise the row aligns to the requested viewport edge within the scroll limits. Pass the previously highlighted row's id as `previous` to leave that row's measured height of space at the requested edge. An unrealised previous row is measured on demand. Selection uses zero extra space when `previous` is omitted or its id is absent. Any other edge value does nothing. A missing target can arrive on the next list data update. The request expires if that update still omits it, the user scrolls, or another reveal is requested. The action leaves keyboard focus in place and adds no flash."),
        LoomFunction("alert", ["text", "button", "event"], parameterTypes: ["string", "string", "string"], optional: 2, kind: .action, access: .user, example: "ui.alert(\"Saved successfully\")", summary: "Shows a notice with one button; when dismissed, runs `on <event>()` if given."),
        LoomFunction("info", ["text"], parameterTypes: ["string"], kind: .action, access: .user, example: "ui.info(\"Please enter a valid username.\")", summary: "Shows an alert with the text and an OK button, as legacy screens report an error (AlertsUI alert(for:info:)). ui.alert is a different, toast-like notice."),
        LoomFunction("shake", ["id", "silent"], parameterTypes: ["string", "bool"], optional: 1, kind: .action, access: .user, example: "ui.shake(\"field.name\")", summary: "Shakes the text field of the InputRow with this id, as a legacy row does when validation fails: it selects all and beeps. ui.shake(id, true) shakes it without selecting and without the beep, as a legacy filter correction (a clamped amount) does. An id without a text field shakes that element and beeps, as a legacy view's shake(beep: true)."),
        LoomFunction("shakeWhole", ["id"], parameterTypes: ["string"], kind: .action, access: .user, example: "ui.shakeWhole(\"card.input\")", summary: "Shakes the element with this id together with every native view inside it (its text fields and Media), then beeps once, as a legacy row that owns a native text view shakes its whole card (View.shake(beep: true)). Nothing is selected and the focus stays where it is. Use ui.shake(id) to shake only a field."),
        LoomFunction("focus", ["id", "selectAll"], parameterTypes: ["string", "bool"], optional: 1, kind: .action, access: .user, example: "ui.focus(\"field.name\", true)", summary: "Puts the keyboard focus in the text field of the InputRow (or the SearchField of the SearchRow) with this id, as a legacy form focuses the first invalid field after a failed validation. selectAll: true then selects the field's whole text, as legacy makeFirstResponder followed by selectAll(_:). Does nothing when there is no such field."),
        LoomFunction("unfocus", kind: .action, access: .user, example: "ui.unfocus()", summary: "Takes the keyboard focus away from the screen's focused text field, so no field is first responder (legacy window.makeFirstResponder(nil) after the last field of a form is filled). Does nothing when no field has focus."),
        LoomFunction("pass", kind: .action, access: .user, example: "ui.pass()", summary: "Inside `on key(name)` or `on fieldKey(name, id, send)`: the screen doesn't take this key press, so it goes on to `on key(name)` (from fieldKey), the focused text field or the next handler (legacy `.default`). Inside `on paste(id, text)`: the field pastes as usual. Without it the screen takes the key or the paste. Call it for every key the handler doesn't act on, so Backspace still edits the search field."),
        LoomFunction("success", ["seconds"], parameterTypes: ["number"], optional: 1, kind: .action, access: .user, example: "ui.success(1.5)", summary: "Shows the success notice over the window (a check that fades after seconds, default 1), as legacy screens confirm a finished change (showModalSuccess(delay:))."),
        LoomFunction("beep", kind: .action, access: .user, example: "ui.beep()", summary: "Plays the system alert sound, as legacy screens do when Done or Return is pressed while a request is still running."),
        LoomFunction("after", ["seconds"], parameterTypes: ["number"], kind: .source, access: .user, returnType: "bool", example: "state ready = false from ui.after(5)", summary: "Source: false, then true once seconds have passed since the screen started it (one-shot; no timer runs afterwards). For gates like 'read this for 10 seconds before continuing'."),
    ])
}

extension LoomTelegramLibraries {
    public static let dictator = LoomLibrary(name: "dictator", summary: "Installer state and controls for the Dictator desktop app on this Mac.", functions: [
        LoomFunction("status", kind: .source, access: .app, summary: "Source: the installed app (nil when absent), installer task and notice, assistant connection, app management availability and data folder display path."),
        LoomFunction("install", ["event"], kind: .action, access: .app, summary: "Installs Dictator or opens its release. Replies to event before opening the release."),
        LoomFunction("open", kind: .action, access: .app, summary: "Opens the installed Dictator app."),
        LoomFunction("check", kind: .action, access: .app, summary: "Checks for a new Dictator release and publishes the result to status."),
        LoomFunction("update", ["event", "build"], kind: .action, access: .app, summary: "Applies the available release if it matches build, or replies to event and opens the release when this app cannot manage installation."),
        LoomFunction("showInFinder", ["showData"], kind: .action, access: .app, summary: "Reveals the app in Finder, or its data folder when showData is true."),
        LoomFunction("uninstall", kind: .action, access: .app, summary: "Moves Dictator to the Trash without removing its data. Confirm before calling."),
    ])
}

extension LoomTelegramLibraries {
    public static let ai = LoomLibrary(name: "ai", summary: "The AI assistant (Dictator) of this Mac: its agents, routines and settings. Calls go to the local assistant service.", functions: [
        LoomFunction("pairingStatus", kind: .source, access: .app, summary: "Source: whether the local Dictator app reports that it has paired with Telegram. Observe this while offering to approve a pending connection. Releasing the source cancels the pending request if it has not been approved."),
        LoomFunction("acceptPairing", ["event"], kind: .action, access: .app, sensitive: .signIn, summary: "Approves the pending connection from Dictator on this Mac. Keeps the existing progress overlay while waiting. Replies with on <event>(outcome, error): outcome is paired, failed, or cancelled, and error is the display message on failure or an empty string otherwise."),
        LoomFunction("declinePairing", kind: .action, access: .app, summary: "Declines the pending connection from Dictator when the pairing prompt is dismissed before approval. Cancels its progress and ignores later replies."),
        LoomFunction("groupAgents", ["revision"], kind: .source, access: .app, summary: "Loads the custom agents available to add to a new assistant group. Returns a record with revision (the argument passed in), items (a list of records with numeric id and name), and error (nil on success, or the text to display when items is nil). Change revision to reload after creating an agent."),
        LoomFunction("openAgentCreator", ["event"], kind: .action, access: .app, summary: "Opens the custom agent template picker and editor. After the agent is saved, runs `on <event>(id)` with its numeric id. Cancelling the editor sends no reply."),
        LoomFunction("createGroup", ["event", "name", "members"], kind: .action, access: .app, summary: "Creates an assistant group with this name and ordered list of numeric agent ids. The first member leads. On success registers and opens the group's chat. Runs `on <event>(error)` with nil on success or the error text to display."),
        LoomFunction("saveAgent", ["event", "id", "name", "instructions", "avatar"], kind: .action, access: .app, summary: "Saves the custom agent with this id (name, instructions, and avatar as [\"emoji\": e, \"palette\": n, \"shape\": n], or nil to keep the current one). Then runs `on <event>(error, agent)`: error is \"\" on success, otherwise the text to show; agent is the saved agent as a record (id, name, instructions, speed, role, routines, avatar)."),
        LoomFunction("settings", kind: .source, access: .app, summary: "Source: the assistant's state as a record: connection (\"notRunning\", \"unreachable\" or \"connected\"), paired, online, detail (what it is doing while it starts), statusText, providerTitle, model, voice (voice messages work), appUpdate (Dictator's version line, \"\" when unknown), hasUpdate, enabled, hasDeepMemory, deepMemory, learnUsage, finishSound, lockWithMac, provider (the provider it runs, \"\" when none), hasKey and providers (a list of records: id, title, keyPage, local, signIn). Changes made with ai.set and ai.saveCredentials show at once."),
        LoomFunction("set", ["key", "on", "event"], optional: 1, kind: .action, access: .app, summary: "Turns one assistant setting on or off: key is \"lockWithMac\", \"finishSound\" (turning it on plays the sound once), \"deepMemory\" or \"learnUsage\". ai.settings shows the new value at once. When the assistant refuses a memory setting, the value goes back and `on <event>(error)` runs with the text to show."),
        LoomFunction("checkKey", ["event"], kind: .action, access: .app, summary: "Runs `on <event>(empty)` with true when the API key typed in the screen's secret field (secretField ai.settings.key) is empty after trimming spaces and new lines."),
        LoomFunction("saveCredentials", ["event", "provider"], kind: .action, access: .app, summary: "Switches the assistant to provider with the API key typed in the secret field ai.settings.key, trimmed (it never passes through the document; empty keeps the saved key, or needs none for local and sign-in providers) and restarts it. Then runs `on <event>(error)`: error is \"\" on success, otherwise the text to show."),
        LoomFunction("openHarness", ["connect"], kind: .action, access: .user, summary: "Opens Dictator, the assistant's Mac app; with connect true, at its screen for connecting to Telegram. Shows a notice when Dictator is not installed."),
        LoomFunction("clearHistory", kind: .action, access: .app, summary: "Deletes the chat history with the assistant at once. Ask first with ui.confirm."),
        LoomFunction("disconnect", kind: .action, access: .app, summary: "Disconnects the assistant from this account at once and turns it off. Ask first with ui.confirm."),
        LoomFunction("saveRoutine", ["event", "routine", "title", "instructions", "everyMinutes", "nextRun", "chats"], kind: .action, access: .app, summary: "Saves a routine edited on screen. routine is the record the screen was opened with (kind \"schedule\", \"watch\" or \"hook\", id and the original fields); only the fields that differ from it are sent. everyMinutes (0 runs once) and nextRun (seconds since 1970, 0 when not set) apply to schedules and watches; chats (a list of records with id, or nil for every chat) to hooks. Then runs `on <event>(error, routine)`: error is \"\" on success, otherwise the text to show; routine is the saved routine as the same kind of record, display being its title as lists show it."),
        LoomFunction("setAutomationPaused", ["event", "id", "paused"], kind: .action, access: .app, summary: "Pauses the assistant automation with this numeric id when paused is true and resumes it otherwise. Replies to the named handler as event(error, paused), where error is empty on success or a message to display on failure."),
        LoomFunction("deleteAutomation", ["event", "id"], kind: .action, access: .app, summary: "Permanently deletes the assistant automation with this numeric id. Confirm first with ui.confirm. Replies to the named handler as event(error), where error is empty on success or a message to display on failure."),
        LoomFunction("automationMarkdown", ["text"], kind: .source, access: .app, summary: "Parses automation instructions or last-run text in the app's document helper. Emits {text, spans}: text is the bounded literal until parsing finishes, then the display text. Spans is a list for Text(spans:) with supported styling and filtered links, or nil for plain text."),
        LoomFunction("taskDetail", ["revision"], kind: .source, access: .app, summary: "Loads the background task that opened this screen. Change revision to request a fresh snapshot. Returns {revision, detail, error}; detail is nil on failure, otherwise {task, prompt, started, ended, now, attempts, steps, transcript}. Task is {id, title, status (running, finished, failed or stopped), seconds, chat, result}. Timestamps are Unix seconds. Transcript entries contain kind (text, tool or status), emoji, title, text, started, ended and elapsed seconds. An unfinished task or entry has a nil ended value. An unfinished entry also has a nil duration."),
        LoomFunction("stopTask", ["event"], kind: .action, access: .app, summary: "Stops the background task that opened this screen. Replies with on <event>(error), where error is nil on success or the error text to display."),
        LoomFunction("taskMarkdown", ["texts"], kind: .source, access: .app, summary: "Parses the task's prompt, transcript messages and result in the app's document helper. Emits a list in the input order; each {text, spans} record starts with bounded literal text and updates to sanitized display text with spans for Text(spans:)."),
        LoomFunction("pickChat", ["event"], kind: .action, access: .app, summary: "Opens the assistant's chat picker. The pick runs `on <event>(chat)` with chat as [\"id\": peer id, \"title\": the chat's name, \"\" when unknown]."),
        LoomFunction("routineEvery", ["minutes"], summary: "A routine interval as text: \"Once\" for 0, \"Every minute\", \"Every 5 minutes\", \"Every hour\", \"Every 2 hours\", \"Every day\", \"Every week\", \"Every 2 weeks\", in the app's language."),
        LoomFunction("routineIntervals", ["kind", "current"], summary: "The intervals a routine's Repeat (kind \"schedule\") or Check (\"watch\") menu offers, as ui.menu items [\"title\": ai.routineEvery(minutes), \"id\": minutes]: schedules Once, 1, 2, 6 and 12 hours, a day and a week; watches 1, 5, 15 and 30 minutes, 1 and 3 hours and a day. current is added in order when it is not one of them."),
        LoomFunction("writeShortcut", ["event", "description", "script"], kind: .action, access: .app, summary: "Asks the assistant to write the steps of a shortcut from description, or to change script (\"\" for a new one) as described, then checks them and asks once more to fix a problem. Runs `on <event>(error, shortcut)`: error is \"\" on success, otherwise the text to show; shortcut is [\"title\", \"icon\", \"script\", \"problem\"], problem being \"\" or what is still wrong with the steps."),
        LoomFunction("appendShortcutStep", ["script", "line"], access: .public, summary: "script with line appended as its last line (trailing newlines of script dropped first; just line when script is empty)."),
        LoomFunction("saveShortcut", ["event", "original", "title", "icon", "iconFileId", "script", "showInChats"], kind: .action, access: .app, summary: "Checks script and saves the shortcut in the assistant's library: original is the JSON of the shortcut being edited (\"\" for a new one), an empty title becomes one made from the steps, iconFileId is the custom emoji id of icon or nil, showInChats pins it to every chat or unpins it. Runs `on <event>(error)`: error is \"\" when saved, otherwise what is wrong with the steps."),
        LoomFunction("deleteShortcut", ["id"], kind: .action, access: .app, summary: "Deletes the shortcut with this id from the assistant's library at once. Ask first with ui.confirm."),
        LoomFunction("pickEmoji", ["event", "id"], kind: .action, access: .app, summary: "Opens the app's emoji picker under the element with this id. A pick runs `on <event>(emoji, fileId)`: the emoji text and, for a custom emoji, its file id (nil otherwise)."),
    ])
}

extension LoomTelegramLibraries {
    public static let shortcutLibrary = LoomLibrary(name: "shortcutLibrary", summary: "The AI assistant shortcut library opened for the current account and, when available, a particular assistant conversation.", functions: [
        LoomFunction("items", kind: .source, access: .app, summary: "Watches the shortcut library. Returns saved and starters lists of records with id, title, icon, summary, pinned (shown in every chat) and needsChat (the script needs a linked Telegram chat), plus hasContents (opened from an assistant conversation) and hasChat (that conversation has a linked Telegram chat)."),
        LoomFunction("edit", ["id", "row"], kind: .action, access: .app, summary: "Opens the shortcut editor for this id, or a new shortcut when id is nil. The row is the Loom element id to animate from."),
        LoomFunction("run", ["id"], kind: .action, access: .app, summary: "Runs the selected shortcut in the assistant conversation that opened this library, if the conversation meets the script's chat requirements. Close the library first with ui.done."),
        LoomFunction("setPinned", ["id", "pinned"], kind: .action, access: .app, summary: "Adds a shortcut to every assistant chat when pinned is true, saving it to the library first if it is a starter. When false, removes it from chats and keeps it in the library."),
        LoomFunction("duplicate", ["id", "title"], kind: .action, access: .app, summary: "Saves an unpinned copy of this shortcut, including its script and icon, with the supplied title."),
        LoomFunction("delete", ["id"], kind: .action, access: .app, summary: "Permanently deletes a saved shortcut and removes its pins from chats. Ask first with ui.confirm."),
        LoomFunction("move", ["id", "to"], kind: .action, access: .app, summary: "Moves a saved shortcut to a zero-based position in the saved list and updates the order of pinned shortcuts to match."),
    ])
}

extension LoomTelegramLibraries {
    public static let walletTonConnect = LoomLibrary(name: "walletTonConnect", summary: "One TON Connect request to the current account's wallet (connect an app, sign data, or confirm an operation), shown as a sheet. Only app-shipped screens may call it.", sensitive: .money, functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "The request kind, input gate, processing status, icon version, bot name and domain. Connections include applicationName and permissions. Operations include signing content, formatted dates and currency amounts, messages and preview items."),
        LoomFunction("approve", kind: .action, access: .app, summary: "Approves the request once the input delay has passed: operations ask for the wallet's authorization first; the sheet shows progress, closes on success (a connection shows Connected) and alerts on failure."),
        LoomFunction("reject", kind: .action, access: .app, summary: "Rejects the request unless it already finished, and closes the sheet; call it from on close()."),
    ])
}

extension LoomTelegramLibraries {
    public static let walletHome = LoomLibrary(name: "walletHome", summary: "The TON wallet home of the current account: balance card, actions, banners, transactions and collectibles. Every function reaches the wallet, so only app-shipped screens may call them.", sensitive: .money, functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Wallet phase, formatted Gram and fiat balances, additional balances (earnings and previousBalance in nanograms), address presence, signing and two-step status, accent lightness, selected tab, collectible addresses and gift status, transaction rows and their animation tables, pagination state, minimum amount and daily free-transfer limit."),
        LoomFunction("shimmer", ["event"], kind: .source, access: .app, summary: "Source: false; runs `on <event>(wait, length)` once the open intro has timed the Add Funds and Send shimmer: wait seconds from now until it starts and length seconds it lasts (0.7 at most). It never runs while Reduce Motion is on or after the intro ended."),
        LoomFunction("receive", kind: .action, access: .app, summary: "Opens Receive (Add Funds), morphing from the Add Funds button of the screen (the view with id actionReceive)."),
        LoomFunction("send", kind: .action, access: .app, summary: "Opens Send, or restores signing access first, morphing from the Send button of the screen (the view with id actionSend); ignored while signing access is being restored."),
        LoomFunction("cardCollapsed", kind: .source, access: .app, summary: "Whether the native balance card has crossed its scroll collapse or expansion threshold."),
        LoomFunction("menu", access: .app, summary: "The current wallet phase, connected-app availability, selected currency code and currencies with their codes and localized names."),
        LoomFunction("openTransaction", ["id", "rowId"], optional: 1, kind: .action, access: .app, summary: "Opens the transaction with this presentation id, morphing from the tapped row."),
        LoomFunction("loadMore", kind: .action, access: .app, summary: "Loads the next page of the selected tab (collectibles, or transactions while none are visible or Show More was pressed)."),
        LoomFunction("loadMoreIfNeeded", kind: .action, access: .app, summary: "loadMore unless the last transactions or collectibles request failed; call it from on loadMore(id)."),
        LoomFunction("showMoreTransactions", kind: .action, access: .app, summary: "Keeps loading transactions as the list reaches its end, and loads the next page."),
        LoomFunction("selectTab", ["tab"], kind: .action, access: .app, summary: "Selects \"transactions\" or \"collectibles\"."),
        LoomFunction("openAccountProtection", kind: .action, access: .app, summary: "Opens Two-Step Verification setup; the home confirms once a password is set."),
        LoomFunction("openBanner", ["id"], kind: .action, access: .app, summary: "Opens a banner: walt (the Wallet bot balance on-ramp), earnings (TON earnings) or previousWallets (keys and backup)."),
        LoomFunction("setCurrency", ["code"], kind: .action, access: .app, summary: "Shows fiat values in the currency with this code."),
        LoomFunction("openPasscode", kind: .action, access: .app, summary: "Opens Passcode & Touch ID settings."),
        LoomFunction("openSettings", kind: .action, access: .app, summary: "Opens the wallet's keys and backup settings."),
        LoomFunction("openConnectedApps", kind: .action, access: .app, summary: "Opens the connected TON Connect apps."),
        LoomFunction("openInfo", kind: .action, access: .app, summary: "Opens How It Works."),
    ])
}

extension LoomTelegramLibraries {
    public static let wallet = LoomLibrary(name: "wallet", summary: "The TON wallet of the current account. Every function reaches its keys or funds, so only app-shipped screens may call them.", sensitive: .secrets, functions: [
        LoomFunction("showPhrase", kind: .action, access: .app, summary: "Shows the wallet's secret phrase after the wallet's own authorization."),
        LoomFunction("enterPhrase", kind: .action, access: .app, summary: "Restores access to the wallet by entering its secret phrase."),
        LoomFunction("enableBackup", kind: .action, access: .app, summary: "Starts enabling the encrypted key backup."),
        LoomFunction("disableBackup", kind: .action, access: .app, summary: "Starts disabling the encrypted key backup; the wallet asks for confirmation."),
        LoomFunction("delete", kind: .action, access: .app, summary: "Drops any wallet flow in progress and opens the wallet replacement (deleting this wallet). Ask first with wallet.confirm."),
        LoomFunction("openPrevious", ["id"], kind: .action, access: .app, summary: "Shows the secret phrase of a previous wallet used on this device."),
        LoomFunction("settings", kind: .source, access: .app, summary: "Source: wallet readiness, phase (wallet, failed, restoring, creating or empty), wallet capabilities (canSign, canExportPhrase, canEnableBackup and backupEnabled) with todayStart in Unix seconds and previous wallets (id, address, four-character address groups, optional formatted numeric amount, lastUsedAt in Unix seconds and a localized date for days other than today and yesterday). Updates when the wallet changes."),
        LoomFunction("alert", ["title", "text", "button"], kind: .action, access: .app, summary: "Shows a wallet-styled alert (wallet accent) with a title, text and one button."),
        LoomFunction("confirm", ["event", "title", "text", "ok", "cancel"], kind: .action, access: .app, summary: "Shows a wallet-styled confirmation with ok and cancel titles; runs `on <event>()` when ok is pressed."),
        LoomFunction("authorize", ["event"], kind: .action, access: .app, summary: "Runs the wallet operation that asked for the account password, with the text of the screen's secret password field (secretField wallet.password; it never passes through the document) and the wallet's progress; replies `on <event>(result)`: \"empty\" when the secret field holds no text (shake the field, keep the prompt open, nothing ran), \"invalid\" for a wrong password (keep the prompt open), \"done\" when it finished, failed or the password was removed (close the prompt with ui.done)."),
        LoomFunction("cancelAuthorization", kind: .action, access: .app, summary: "Reports the waiting wallet operation as cancelled by the user (the password prompt was closed before wallet.authorize finished); does nothing after it finished."),
        LoomFunction("createNew", ["event"], kind: .action, access: .app, summary: "Replaces the current wallet with a newly created one (asks for the account password when the wallet needs it). On success it closes every modal and opens the new wallet with a notice; on failure or cancel it shows the error and runs `on <event>()`."),
        LoomFunction("importExisting", kind: .action, access: .app, summary: "Opens the secret-phrase import that replaces the current wallet; on success it closes every modal and opens the imported wallet with a notice."),
        LoomFunction("verifyPhrase", kind: .action, access: .app, summary: "Pushes the secret phrase check (three words to type) over the phrase screen, in the same modal; the modal's button follows that step until it is popped."),
        LoomFunction("cancelBackup", kind: .action, access: .app, summary: "Asks whether to stop disabling the encrypted key backup (wallet-styled alert); on Cancel Disabling it closes the whole phrase modal, on Continue it stays on the phrase check. Used by the phrase check page pushed by wallet.verifyPhrase."),
        LoomFunction("revealWords", kind: .source, access: .app, summary: "Source: the number of words of the secret phrase this screen shows. The words themselves never enter state: the source sets each one as the secret text of the view, named wallet.word.<index> from 0, for Text(\"\").secretText(name), and removes them when the screen goes away."),
        LoomFunction("keepDisplayAwake", kind: .source, access: .app, summary: "Source: true while the display is kept from sleeping; the assertion lives exactly as long as the screen (a secret phrase being copied by hand)."),
        LoomFunction("lockedOrHidden", ["event"], kind: .source, access: .app, summary: "Source: false, then true when the app is hidden or the passcode locks it; also runs `on <event>()` once at that moment, if event is not empty."),
        LoomFunction("infoFacts", kind: .source, access: .app, summary: "Source: what the wallet's intro and Gram screens quote, as a record: rate (the price of one Gram in the selected fiat currency, formatted with its symbol, or \"\" when no rate is known) and freeTransfers (how many transfers a day are free, from the app configuration)."),
        LoomFunction("connectedApps", kind: .source, access: .app, summary: "Source: the wallet's connected TON Connect apps as a record: ready (false until the first value) and items, one record per connected app with a manifest in connection order: id, name, domain (host, with a non-default port), url (its manifest URL) and icon (an image name: the app's icon, or a letter placeholder until it loads; 30 pt with 9 pt corners in the list, round at 88 pt in wallet.connectedApp). The list closes itself when the last app goes, with the pending disconnect toast."),
        LoomFunction("connectedAppsIdle", kind: .source, access: .app, summary: "Source: false while a disconnect is running (closing, opening an app and Disconnect All are ignored then), true otherwise."),
        LoomFunction("openConnectedApp", ["id"], kind: .action, access: .app, summary: "Opens the info modal (wallet.connectedApp) of the connected app with this id."),
        LoomFunction("disconnectApp", ["id", "event"], kind: .action, access: .app, summary: "Disconnects the app with this id and replies `on <event>(ok)`: true once the wallet no longer lists it (the list then shows \"<name> disconnected.\"), false after an error alert."),
        LoomFunction("disconnectAllApps", kind: .action, access: .app, summary: "Disconnects every connected app (ask first with wallet.confirm); on success the list closes with \"All apps disconnected.\", on failure it shows an alert."),
        LoomFunction("openUrl", ["url"], kind: .action, access: .app, summary: "Opens url the way wallet screens open links (the app's in-app link handling, e.g. the Terms of Service under a wallet button)."),
    ])
}

extension LoomTelegramLibraries {
    public static let liteMode = LoomLibrary(name: "liteMode", summary: "Power Saving: the app's lite mode settings.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record with enabled, lowBattery (the percent that turns Power Saving on), liquidGlass, liquidGlassAvailable and keys, a list of {key, on} in the settings order."),
        LoomFunction("toggle", kind: .action, access: .app, summary: "Turns Power Saving mode on or off."),
        LoomFunction("setLowBattery", ["percent"], kind: .action, access: .app, summary: "Sets the battery percent below which Power Saving turns on (100 means always available)."),
        LoomFunction("toggleKey", ["key"], kind: .action, access: .app, summary: "Turns one lite mode key (video, gif, stickers, emoji, emoji_effects, animations, blur, menu_animations) on or off."),
        LoomFunction("toggleLiquidGlass", kind: .action, access: .app, summary: "Turns the liquid glass effect on or off."),
    ])
}

extension LoomTelegramLibraries {
    public static let wallpaperPicker = LoomLibrary(name: "wallpaperPicker", summary: "Wallpapers available in the chat and appearance wallpaper chooser.", functions: [
        LoomFunction("items", kind: .source, access: .app, summary: "The available wallpaper items in display order, with id, kind (default, builtin, color, gradient, pattern, photo or emoticon), hueKey for colors, emoticon for emoji wallpapers, selected state, cloud backing and whether each can be previewed, plus colors (#rrggbb strings drawn by Wallpaper), rotation and thumb (the name of the thumbnail image, empty when the tile needs none). The record also carries ready and the shared gradient phase."),
        LoomFunction("preview", ["id"], kind: .action, access: .app, summary: "Opens a wallpaper preview with the source and completion supplied by the chooser's caller."),
        LoomFunction("apply", ["id"], kind: .action, access: .app, summary: "Applies a default wallpaper directly for the chat or the app, according to the chooser's source."),
        LoomFunction("delete", ["id"], kind: .action, access: .app, summary: "Deletes a cloud wallpaper when it is neither selected nor a built-in wallpaper."),
        LoomFunction("importFile", ["event"], kind: .action, access: .app, summary: "Selects an image file and opens its wallpaper preview. Replies with invalid if the file cannot be imported."),
        LoomFunction("cancelImport", kind: .action, access: .app, summary: "Cancels work and discards the file panel result when the wallpaper chooser closes."),
    ])
}

extension LoomTelegramLibraries {
    public static let appupdate = LoomLibrary(name: "appupdate", summary: "The app updater behind Settings > Updates and the Check for Updates menu item.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record with status (\"checking\", \"failed\", \"available\", \"downloading\", \"uptodate\", \"unarchiving\", \"ready\", \"installing\"), error (the failure text), progress (\"1.2 MB / 3.4 MB\" while downloading), version (the newest version's title, empty when none) and text (its changelog)."),
        LoomFunction("check", kind: .action, access: .app, summary: "Restarts the update check from the beginning."),
        LoomFunction("download", kind: .action, access: .app, summary: "Downloads the available update."),
        LoomFunction("install", kind: .action, access: .app, summary: "Installs the downloaded update and relaunches the app."),
    ])
}

extension LoomTelegramLibraries {
    public static let archive = LoomLibrary(name: "archive", summary: "Archive settings of the current account.", functions: [
        LoomFunction("settings", kind: .source, access: .app, summary: "Source: a record with unmuted (keep unmuted chats archived), folders (keep chats from folders archived) and newChats (archive new chats from non-contacts)."),
        LoomFunction("set", ["key", "on"], kind: .action, access: .app, summary: "Turns one archive setting on or off: key is \"unmuted\", \"folders\" or \"newChats\". The settings source updates at once."),
        LoomFunction("newChatsAvailable", kind: .source, access: .app, summary: "Source: true when the server offers archiving new chats from non-contacts."),
    ])
}

extension LoomTelegramLibraries {
    public static let calls = LoomLibrary(name: "calls", summary: "Call devices of this Mac, call feedback, and choosing how to appear when joining or starting a group video chat, and joining a conference call from an invitation.", functions: [
        LoomFunction("joinConference", kind: .action, access: .app, summary: "Joins the conference call from this invitation and presents its call context, or reports the request failure."),
        LoomFunction("devices", kind: .source, access: .app, summary: "Source: a record with ready (false until the first value), camera, input and output (lists of [\"id\", \"title\", \"available\"]; available is connected and not suspended), defaultCamera and defaultInput (the system default ids, \"\" when none) and selected ([\"camera\", \"input\", \"output\"], \"\" for Default). Updates when devices are plugged in or the settings change."),
        LoomFunction("setDevice", ["kind", "id"], kind: .action, access: .app, summary: "Chooses the device calls use: kind is \"camera\", \"input\" or \"output\", id a device id from calls.devices or \"\" for Default."),
        LoomFunction("requestAccess", kind: .action, access: .app, summary: "Asks macOS for camera and microphone access when the app does not have it yet, as Call Settings does when it opens."),
        LoomFunction("inputLevel", ["deviceId"], kind: .source, access: .app, summary: "Source: the microphone level, 0 to 36, for the displayed input device UID. Pass an empty string to stop listening and reset the meter."),
        LoomFunction("captionState", kind: .source, access: .app, summary: "Reports whether live captions are enabled for the private call. Emits nil when live captions are unavailable or there is no call."),
        LoomFunction("setCaptions", ["on"], kind: .action, access: .app, summary: "Turns live captions on or off for the current private call."),
        LoomFunction("rate", ["call", "stars", "comment", "userInitiated", "logs"], kind: .action, access: .app, summary: "Rates a finished call (call is [\"id\", \"accessHash\"], stars 1-5) with comment, as the app's call feedback does; with logs true the call's technical log is sent along, and a non-empty comment is also sent to Telegram's feedback chat."),
        LoomFunction("displayAs", kind: .source, access: .app, summary: "Source (Display Me As screen only): watches the current user's personal account and the peers available to appear as in the target chat's video chat. Emits a record with ready (false until the personal account loads), isGroup (true when the target chat is a group or supergroup), account (a record with id, title, compactTitle, avatar and trust, or nil while loading) and peers (nil while loading, otherwise a list of records with id, title, compactTitle, avatar, kind (\"channel\", \"group\" or \"\"), subscribers (integer count or nil) and trust). Installs peer avatar loading on the screen."),
        LoomFunction("startRTMP", ["event", "scheduleDate"], kind: .action, access: .app, summary: "Opens the RTMP external streaming setup modal for the video chat's target chat with scheduleDate (seconds since 1970, or nil to start immediately), forwarding the caller's completion. Replies to the named event with whether the setup modal was opened."),
        LoomFunction("countdown", ["seconds"], access: .public, summary: "Formats a signed duration in seconds like Telegram's scheduled stream countdown: zero-padded mm:ss or hh:mm:ss under a day (with a leading \"-\" when negative), and a localized interval such as \"2 days\" at one day or more."),
    ])
}

extension LoomTelegramLibraries {
    public static let groupcall = LoomLibrary(name: "groupcall", summary: "Settings of the voice chat or live stream the user is in: its title, how the user appears, recording, who may speak, push to talk, noise suppression, the invite link, RTMP credentials and ending it.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source (voice chat settings screen only): a record with ready (false until the call, the account and the voice settings load), title (the call title when the screen opened), canManage (the user manages the call), isStream (a live stream), scheduledAt (the scheduled timestamp, or nil), peer (the loaded chat's isCreator flag, or nil), callPeer (the call chat's isChannel and isGigagroup flags, or nil), hasActiveVideo (the call's video list has an active member), recordingStart (server seconds since 1970 when recording began, or nil), timeOffset (server clock minus the local clock, in seconds), mutedByDefault (nil when unknown, else true when only admins may speak), messagesEnabled (whether messages canChange and whether they are isEnabled, or nil), joinAs (the peer id the user appears as), account (the user's own peer record: id, title, avatar), peers (nil while loading, else the other peers the user may appear as: id, title, avatar, kind \"channel\", \"group\" or \"\", subscribers), mode (\"none\", \"always\" or \"pushToTalk\"), shortcut (the push-to-talk shortcut text, nil when none), noise (noise suppression on), permission (nil until checked, else whether the app may monitor the keyboard) and credentials (nil until loaded, else keyLength and revision, which grows when the RTMP URL or key changes). Installs peer avatar loading on the screen."),
        LoomFunction("credential", ["field", "revision"], optional: 1, access: .app, summary: "The loaded RTMP credential: field is \"server-url\" or \"stream-key\". Pass groupcall.state credentials.revision as revision so the value is read again after a revoke. Returns \"\" before the credentials load. Use only to display or copy it at the user's request."),
        LoomFunction("setTitle", ["title", "force"], kind: .action, access: .app, summary: "Renames the call. force false debounces as typing does; the screen's last title is also saved with force when the screen closes."),
        LoomFunction("joinAs", ["id"], kind: .action, access: .app, summary: "Reconnects to the call as the peer with this id (from groupcall.state account or peers)."),
        LoomFunction("setComments", ["on"], kind: .action, access: .app, summary: "Turns messages in the call on or off."),
        LoomFunction("record", ["on", "title", "portrait"], kind: .action, access: .app, summary: "Starts (on true) or stops recording the call. title names the recording; portrait is nil for an audio-only recording, else true for a portrait and false for a landscape video recording."),
        LoomFunction("setMuted", ["on"], kind: .action, access: .app, summary: "Sets whether new participants start muted (only admins may speak)."),
        LoomFunction("setMode", ["mode"], kind: .action, access: .app, summary: "Sets the microphone mode of calls: \"none\" (push to talk off), \"always\" or \"pushToTalk\"."),
        LoomFunction("recordShortcut", ["event"], kind: .action, access: .app, summary: "Listens for the next key or mouse button combination anywhere on the Mac, saves it as the push-to-talk shortcut and runs `on <event>()`. Checks the keyboard monitoring permission first. Call groupcall.stopShortcut to stop listening."),
        LoomFunction("stopShortcut", kind: .action, access: .app, summary: "Stops listening for a push-to-talk shortcut without changing it."),
        LoomFunction("checkPermission", kind: .action, access: .app, summary: "Rechecks whether the app may monitor the keyboard; groupcall.state permission updates."),
        LoomFunction("openPermissions", kind: .action, access: .app, summary: "Opens the Input Monitoring pane of System Settings."),
        LoomFunction("setNoise", ["on"], kind: .action, access: .app, summary: "Turns noise suppression on or off for calls."),
        LoomFunction("captions", kind: .source, access: .app, summary: "Source: a record with available and enabled flags for the call's live captions session. The source stays empty without a session."),
        LoomFunction("setCaptions", ["on"], kind: .action, access: .app, summary: "Turns live captions on or off for this call."),
        LoomFunction("resetLink", kind: .action, access: .app, summary: "Revokes the call's listener invite link and makes a new one."),
        LoomFunction("revokeKey", kind: .action, access: .app, summary: "Revokes the RTMP stream key and loads a new one with a progress indicator; groupcall.state credentials update."),
        LoomFunction("copy", ["field"], kind: .action, access: .app, sensitive: .secrets, summary: "Copies the RTMP credential field (\"server-url\" or \"stream-key\") to the Mac clipboard."),
        LoomFunction("end", kind: .action, access: .app, summary: "Ends the call for everyone, with a progress indicator."),
        LoomFunction("confirm", ["event", "title", "text", "ok", "cancel"], optional: 1, kind: .action, access: .app, summary: "Shows a confirmation drawn in the call's dark appearance with title, text, an ok button and an optional cancel title; runs `on <event>()` when ok is pressed."),
    ])
}

extension LoomTelegramLibraries {
    public static let rtmp = LoomLibrary(name: "rtmp", summary: "Credentials for broadcasting a Telegram live stream from external streaming software.", sensitive: .secrets, functions: [
        LoomFunction("credentials", ["peerId"], kind: .source, access: .app, summary: "Fetches the RTMP server URL and stream key for the group or channel identified by peerId (a packed Telegram peer id). Publishes nil while loading, a record containing a temporary reference and keyLength (characters) on success, or a record with failed set to true on error. Leaves the existing key valid. Closing the screen cancels the request and invalidates the reference."),
        LoomFunction("credential", ["reference", "field"], access: .app, summary: "Reads one credential from a reference returned by rtmp.credentials. Field is \"server-url\" or \"stream-key\". Returns an empty string for an expired reference or an unknown field. Use only to display a visible credential or copy it at the user's request."),
        LoomFunction("copyCredential", ["value"], kind: .action, access: .app, summary: "Copies an RTMP server URL or stream key to the Mac clipboard. Pass the original credential, including when the displayed key is masked."),
    ])
}

extension LoomTelegramLibraries {
    public static let reactions = LoomLibrary(name: "reactions", summary: "Reactions allowed in a group or channel, and the account's quick reaction.", functions: [
        LoomFunction("settings", ["peer", "mode", "allowed"], kind: .source, access: .app, summary: "Source: the reaction settings of chat peer (its id) as a record: chat (\"all\", \"some\" or \"none\"), allowed (true while any reaction is on) and reactions (a list of records id, title and on, one per available reaction; the image \"reaction:\" + id is its picture). mode is \"group\", \"channel\" or \"quick\" (on is then the account's quick reaction). allowed is what the chat allows when the screen opens, as the host passes it: [\"chat\": c, \"ids\": [ids]]. Changes made with the actions below show at once and are saved to the chat once, when the screen closes."),
        LoomFunction("setChat", ["chat"], kind: .action, access: .app, summary: "Chooses which reactions a group allows: \"all\", \"some\" (keeps only the first two available reactions that were on) or \"none\"."),
        LoomFunction("toggle", ["id"], kind: .action, access: .app, summary: "Turns one reaction (an id from reactions.settings) on or off for the chat."),
        LoomFunction("toggleAll", kind: .action, access: .app, summary: "The channel switch: turns every reaction off when any is on, otherwise turns on every reaction the account may use (premium ones only with Telegram Premium)."),
        LoomFunction("setQuick", ["id"], kind: .action, access: .app, summary: "Makes the reaction with this id the account's quick reaction; reactions.settings shows it when the setting is saved."),
    ])
}

extension LoomTelegramLibraries {
    public static let aiAccess = LoomLibrary(name: "aiAccess", summary: "What the AI assistant and each custom agent may see and change (Agent Access). Keys come from these sources: one per agent, and one for the general assistant.", functions: [
        LoomFunction("list", kind: .source, access: .app, summary: "Source: [\"general\": access, \"agents\": [access]], where an access record is [\"id\", \"key\", \"name\", \"level\", \"folders\"]: level is \"full\", \"ask\" or \"readOnly\", folders the number of chosen folders (0: all chats). Agents arrive from the assistant service; the list updates when any access changes."),
        LoomFunction("get", ["key"], kind: .source, access: .app, summary: "Source: the access with this key as [\"level\", \"allChats\"] (allChats: no folder chosen). Updates when it changes."),
        LoomFunction("folders", ["key"], kind: .source, access: .app, summary: "Source: the account's chat folders as [\"id\" (\"folder.<id>\"), \"folderId\", \"title\" (emoji and name), \"on\" (chosen for this key)]. Updates when folders or the access change."),
        LoomFunction("setLevel", ["key", "level"], kind: .action, access: .app, sensitive: .security, summary: "Sets what the agent may change: level is \"full\", \"ask\" or \"readOnly\". The sources update at once."),
        LoomFunction("setFolders", ["key", "folders"], kind: .action, access: .app, sensitive: .security, summary: "Sets the folders the agent may see: a list of folder records from aiAccess.folders (their folderId is used); an empty list means all chats. The sources update at once."),
        LoomFunction("open", ["key", "name"], kind: .action, access: .app, summary: "Pushes the access screen for this key, titled name."),
    ])
}

extension LoomTelegramLibraries {
    public static let proxy = LoomLibrary(name: "proxy", summary: "The app's proxy servers. Every function changes how the app connects, so only app-shipped screens may call them.", sensitive: .connection, functions: [
        LoomFunction("settings", kind: .source, access: .app, summary: "Proxy preferences with enabled, selectedKind (nil without a saved selection), serverCount and calls."),
        LoomFunction("servers", kind: .source, access: .app, summary: "Distinct saved servers in stored order, preceded by the active server if absent. Each record has an opaque id, kind, host, numeric port, Web address (empty for other kinds), selected, active, network (waitingForNetwork, connecting, updating or online for the active server, otherwise nil), availability (checking, unavailable, available or nil) and round-trip seconds when available."),
        LoomFunction("enable", kind: .action, access: .app, summary: "Turns proxy on with the last server, or the first saved one."),
        LoomFunction("disable", kind: .action, access: .app, summary: "Turns proxy off."),
        LoomFunction("connect", ["id"], kind: .action, access: .app, summary: "Connects through the server with this id."),
        LoomFunction("remove", ["id"], kind: .action, access: .app, summary: "Removes the server with this id."),
        LoomFunction("useForCalls", ["on"], kind: .action, access: .app, summary: "Uses the proxy for calls too, or stops."),
        LoomFunction("edit", ["id"], kind: .action, access: .app, summary: "Opens the server editor for this id; an empty id adds a new server."),
        LoomFunction("preview", ["kind", "host", "port", "username", "hasPassword", "edits"], kind: .source, access: .app, summary: "Editor QR image handle in qr, empty without a share link. Credentials and the link stay with the host. edits refreshes the source after a secret or password edit."),
        LoomFunction("check", ["event", "kind", "host", "port", "username", "hasPassword"], kind: .action, access: .app, summary: "Replies to event with the checked kind, host, parsed port and whether the private link changed. MTProto adds secretEmpty and convertedSecretValid. Web adds addressParsed, secretParsed, convertedAddressValid and convertedSecretValid. Credentials stay in the native fields."),
        LoomFunction("clearSecrets", kind: .action, access: .app, summary: "Empties the secret and password fields."),
        LoomFunction("copyLink", ["kind", "host", "port", "username", "hasPassword"], kind: .action, access: .app, summary: "Copies the share link of the server being edited to the clipboard."),
        LoomFunction("save", ["kind", "host", "port", "username", "hasPassword"], kind: .action, access: .app, summary: "Saves the server being edited (a new one is added, selected and turned on) and runs `on saved()` when it is stored."),
    ])
}

extension LoomTelegramLibraries {
    public static let peerInfo = LoomLibrary(name: "peerInfo", summary: "Data for screens that open from a Telegram peer's profile.", functions: [
        LoomFunction("photoConfirmation", kind: .source, access: .app, summary: "Watches the contact and the photo or video thumbnail provided by the editor that opened the screen. Emits nil while there is no contact or thumbnail, then a record with name (the contact's compact display name), current (the image name for their current avatar), and proposed (the image name for the editor's thumbnail). Use the image names in Image views on the same screen."),
    ])
}

extension LoomTelegramLibraries {
    public static let agentPicker = LoomLibrary(name: "agentPicker", summary: "Model catalog and reasoning preferences for the active AI provider on the agent profile. Each open picker has its own draft and catalog request.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Watches the open picker's provider and draft. The record has active (false once the provider changes), ready (whether settings have loaded), query (the trimmed search), models (records with id, name, description, reasoning support and icon image name), hasMore, loading, catalogError, selectedModel, selectedEffort, saving, canSave and saveError. Error fields are nil without an error, a localisation key for a specific error, or an empty string when the screen should use its own fallback."),
        LoomFunction("singleLine", ["text"], access: .public, summary: "Replaces each line break in the model search field with a space. Other characters are preserved."),
        LoomFunction("search", ["text"], kind: .action, access: .app, summary: "Updates the model search from a single line of text. A changed query cancels the previous query and any pending page. Nonempty queries are debounced."),
        LoomFunction("pick", ["id"], kind: .action, access: .app, summary: "Stages a model ID from the current catalog or a reasoning level (fast, medium, expert, ultra), according to which picker is open. The choice is applied to the provider only when saved."),
        LoomFunction("page", ["retry"], kind: .action, access: .app, summary: "When retry is false, loads the next catalog page using the server's cursor. When retry is true, resends the last failed catalog request, including its cursor."),
        LoomFunction("save", kind: .action, access: .app, summary: "Saves the staged model or reasoning level to the active provider. The state source reports progress and errors. A save already sent to the provider can finish after the picker is closed."),
    ])
}

extension LoomTelegramLibraries {
    public static let peers = LoomLibrary(name: "peers", summary: "Users, groups and channels of the current account, as records for PeerRow.", functions: [
        LoomFunction("get", ["ids"], kind: .source, access: .app, summary: "Source: a list of records, one per peer id in ids (a list of ids as ints or strings, kept in that order; peers the account does not know are left out until they load): id (the id as a string), title (the display name), status (what legacy peer rows show under the name: \"online\", \"last seen …\", \"bot\", \"N members\", \"N subscribers\", \"group\", \"channel\"), statusColor (\"accent\" while the user is online, else \"secondary\"), username (\"\" when none), avatar (the image name for PeerRow's avatar or Image: the peer's photo, or its coloured letters, loaded asynchronously by the screen), and verified, premium, scam, fake, bot, user, group and channel flags. Updates when a peer, its presence or its member count changes."),
    ])
}

extension LoomTelegramLibraries {
    public static let language = LoomLibrary(name: "language", summary: "Language packs of the app interface.", functions: [
        LoomFunction("apply", ["code"], kind: .action, access: .app, summary: "Downloads the language pack code and switches the interface to it, behind the modal progress indicator."),
        LoomFunction("openPlatform", ["code"], kind: .action, access: .user, summary: "Opens the page of the language pack code on the translation platform, through the app's external link handling."),
        LoomFunction("list", kind: .source, access: .app, summary: "Watches Language settings. ready indicates whether any packs are available, current is the active pack code, and loading is the downloading pack code or an empty string. saved and official contain ordered packs with code, title and localized title. premium controls access to translateChats. ignoreTitle is the localized list of languages excluded from translation, and codes is the ordered exclusion menu with id, title and checked."),
        LoomFunction("change", ["code"], kind: .action, access: .app, summary: "Downloads and activates the selected interface language in Language settings. Replaces any in-flight download. The list source reports progress on the row and clears it on completion or failure."),
        LoomFunction("remove", ["code"], kind: .action, access: .app, summary: "Removes a saved community language pack from Language settings. Call after the user confirms deletion."),
        LoomFunction("toggleTranslateChats", kind: .action, access: .app, summary: "Toggles the preference to show the translation bar in chats and channels. Language settings makes this switch available to Telegram Premium subscribers."),
        LoomFunction("doNotTranslate", ["code"], kind: .action, access: .app, summary: "Toggles a language in the stored exclusions from chat translation. The code is an id from the Language settings exclusion menu."),
    ])
}

extension LoomTelegramLibraries {
    public static let business = LoomLibrary(name: "business", summary: "Telegram Business settings of the current account: opening hours and their time zone.", functions: [
        LoomFunction("hours", kind: .source, access: .app, summary: "Source: the account's saved business hours as a record for the screen to edit: ready (false until loaded), enabled (hours are set), timezone (the saved time-zone id, \"\" when none), days (seven records, Monday first: open, and hours, a list of records id (an int, unique within the day), from and to in minutes from the day's start; an open day with no hours is open 24 hours) and saved (the saved schedule as business.schedule returns it, nil when none). Loaded once: a screen that already holds a ready record keeps its edits when it restarts (theme change)."),
        LoomFunction("timezones", kind: .source, access: .app, summary: "Source: the server's time-zone list as a record: ready (false until it loads), items (records id, title and offset in seconds from UTC) and local (the id of the first zone with this Mac's current UTC offset, \"\" when none). Keeps the list up to date while the screen is open."),
        LoomFunction("schedule", ["enabled", "timezone", "days"], access: .app, summary: "The weekly schedule that saving would store, from the editable record's fields: [\"timezone\": id, \"intervals\": [[start, end]]] in minutes from Monday 00:00, adjacent sets merged; an open day with no hours counts as the whole day. nil when enabled is false or timezone is \"\"; \"invalid\" when two sets of hours overlap, also across Sunday into Monday."),
        LoomFunction("time", ["minutes"], access: .app, summary: "Minutes from midnight as a short time in the system locale and time zone, as the legacy business rows show it: business.time(540) is \"9:00 AM\" in English, business.time(1440) is \"12:00 AM\"."),
        LoomFunction("save", ["schedule"], kind: .action, access: .app, summary: "Saves schedule (a business.schedule result; nil removes the business hours) to the account."),
        LoomFunction("pickTimezone", ["event", "current"], kind: .action, access: .app, summary: "Opens the time-zone picker with the zone id current selected; the pick runs `on <event>(id)`. Does nothing until the time-zone list has loaded."),
        LoomFunction("pickHours", ["event", "from", "to", "title"], kind: .action, access: .app, summary: "Opens the opening and closing time picker titled title for a set of hours (from and to in minutes from the day's start); Save runs `on <event>(from, to)` with the picked minutes, in the order they were picked."),
        LoomFunction("openDay", ["event", "key", "day", "title"], kind: .action, access: .app, summary: "Pushes the day screen business.hours.day titled title for day (a record open and hours, as in business.hours); every change made there runs `on <event>(key, day)` with the updated record."),
        LoomFunction("location", kind: .source, access: .app, summary: "Source: the account's saved business location as a record with ready (false until loaded), address (nil when no location is saved), and lat and lon (nil when no map point is saved). Loaded once: a screen that already holds a ready record keeps that snapshot when it restarts."),
        LoomFunction("address", kind: .source, access: .app, summary: "Source: the saved business address, nil when none, for an InputRow's slot. Loaded once: a slot that already holds text keeps it when the screen restarts."),
        LoomFunction("pickLocation", ["event", "lat", "lon"], kind: .action, access: .app, summary: "Opens the map location picker, centred on lat and lon when both are set; the pick runs `on <event>(lat, lon)`."),
        LoomFunction("geocode", ["event", "lat", "lon"], kind: .action, access: .app, summary: "Looks up the street address of a map point and runs `on <event>(address)`, with \"\" when none is found."),
        LoomFunction("geocode", ["lat", "lon"], kind: .async, access: .app, summary: "Looks up the street address of a map point and resolves to the address string, or \"\" when none is found."),
        LoomFunction("saveLocation", ["address", "lat", "lon"], kind: .action, access: .app, summary: "Saves the business location: address with the map point lat, lon (nil for none); an empty address removes the location."),
    ])
}

extension LoomTelegramLibraries {
    public static let loomdev = LoomLibrary(name: "loomdev", summary: "The Loom Developer workspace: add-on projects in development folders, their files, running them in the app as development plugins, the errors, the log and the access journal, and the AI Assistant sidebar. Only the bundled workspace screen may call it.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Provides the workspace as a record: templates (kind, title, summary), projects (key, name, pluginID, linked, installed, running), project (the open project or an empty record: key, name, pluginID, folder, files with path and current, file, dirty, installed, enabled, phase stopped/installing/running/failed, access full/user, grants with id, required, allowed and reason, manifestName, manifestID, version, author, entries, points, catalog, tree (the project navigator rows: kind group or file, id, path, name, depth, icon, current), kind (addon or screen) and, for a screen, kindTitle, overridden, draft (saved but not applied), canRevert and readOnly), screens (Telegram's bundled screens: id, key, group, note, overridden, locked), screenGroups (group, count, current, items), screensAvailable, demos (phase empty/loading/ready/failed, stale, source, done, total, sections with section and items: id, key, title, summary), library (filter, items with id, name, kind, category, summary, selected; selected with id, name, signature, summary, example, trust), preview (available for screens and demos, error, blocked (the permission title while it waits), state with name and value, events with index, time, name and args, tree with index, depth, kind, id, frame, layers and flags), diagnostics (file, line, column, message, location), issues (diagnostics grouped by file: file, name, icon, count, items), log (time, text, error), journal (time, permission, operation, allowed), runError, notice and assistant (nil until known, else Dictator, the agent the AI Assistant sidebar runs on: supported (this Mac can run it: Apple silicon and macOS 14 or later), installed, running, enabled (connected to Telegram), ready (the sidebar chat works), task (\"\", checking, downloading, installing, quitting or removing), progress (download percent) and error (the last install failure, or \"\"))."),
        LoomFunction("newProject", ["kind", "name"], kind: .action, access: .app, summary: "Creates a project from the template kind with the display name, in the workspace's Projects folder, and opens it."),
        LoomFunction("openProject", ["key"], kind: .action, access: .app, summary: "Opens the project with this key (its folder path) and its plugin.json."),
        LoomFunction("closeProject", kind: .action, access: .app, summary: "Returns to the project list; a running project keeps running."),
        LoomFunction("linkFolder", kind: .action, access: .app, summary: "Asks for a folder with a plugin.json and adds it to the list as a linked project."),
        LoomFunction("duplicate", ["key"], kind: .action, access: .app, summary: "Copies the project into a new folder with a new plugin id and opens the copy."),
        LoomFunction("rename", ["key", "name"], kind: .action, access: .app, summary: "Sets the project's display name in plugin.json."),
        LoomFunction("delete", ["key"], kind: .action, access: .app, summary: "Uninstalls the project's development plugin, then moves its folder to the Trash (a linked folder is only removed from the list)."),
        LoomFunction("reveal", ["key"], kind: .action, access: .app, summary: "Shows the project's folder in Finder."),
        LoomFunction("export", ["key"], kind: .action, access: .app, summary: "Builds a source-only .loomplugin package of the project and asks where to save it."),
        LoomFunction("install", ["key"], kind: .action, access: .app, summary: "Installs or updates the project as a development plugin without opening its entries."),
        LoomFunction("uninstall", ["key"], kind: .action, access: .app, summary: "Removes the project's development plugin and its data from the app."),
        LoomFunction("openFile", ["path"], kind: .action, access: .app, summary: "Shows a project file in the editor; unsaved edits of the previous file are saved first."),
        LoomFunction("save", kind: .action, access: .app, summary: "Writes the editor's text to the open file; a running project reloads."),
        LoomFunction("undo", kind: .action, access: .app, summary: "Undoes the last project change: a manifest edit, a new, renamed, duplicated or deleted file, a new, renamed or deleted project, an access-level or permission change, or an assistant edit. The editor reloads and a running project reinstalls."),
        LoomFunction("redo", kind: .action, access: .app, summary: "Redoes the last undone project change."),
        LoomFunction("renameFile", ["path", "name"], kind: .action, access: .app, summary: "Renames a project file within its folder; undoable."),
        LoomFunction("duplicateFile", ["path"], kind: .action, access: .app, summary: "Copies a project file next to itself as <name>_copy and opens it; undoable."),
        LoomFunction("addDocument", ["name"], kind: .action, access: .app, summary: "Adds documents/<name>.loom with a starter screen and opens it."),
        LoomFunction("removeFile", ["path"], kind: .action, access: .app, summary: "Deletes a project file other than plugin.json."),
        LoomFunction("run", kind: .action, access: .app, summary: "Saves, checks, installs or updates the open project as a development plugin at the chosen access level, opens its panel, page or overlay, and reloads it after every saved change."),
        LoomFunction("stop", kind: .action, access: .app, summary: "Turns the running development plugin off, closes its panels and stops reloading."),
        LoomFunction("setAccess", ["level"], kind: .action, access: .app, summary: "Chooses how the project runs: \"full\" grants every declared permission without the consent sheet, \"user\" installs it like an ordinary add-on with the consent sheet. Saved per project."),
        LoomFunction("setGrant", ["permission", "allowed"], kind: .action, access: .app, summary: "Turns one declared permission off or back on for the project's runs, to test denial paths. Saved per project."),
        LoomFunction("setManifestName", ["name"], kind: .action, access: .app, summary: "Sets the name in plugin.json."),
        LoomFunction("setManifestField", ["field", "value"], kind: .action, access: .app, summary: "Sets \"name\", \"version\" or \"author\" in plugin.json."),
        LoomFunction("togglePermission", ["permission"], kind: .action, access: .app, summary: "Adds a permission from the catalog to plugin.json, or removes it."),
        LoomFunction("toggleRequired", ["permission"], kind: .action, access: .app, summary: "Makes a declared permission required or optional."),
        LoomFunction("addEntry", ["point"], kind: .action, access: .app, summary: "Adds an extension entry for the point to plugin.json."),
        LoomFunction("removeEntry", ["id"], kind: .action, access: .app, summary: "Removes the extension entry with this id from plugin.json."),
        LoomFunction("revealDiagnostic", ["index"], kind: .action, access: .app, summary: "Opens the file of the diagnostic at this index and moves the caret to its line and column."),
        LoomFunction("openScreen", ["id"], kind: .action, access: .app, summary: "Opens one of Telegram's bundled screens as a project of the screen kind: its file is the screen's override (an unapplied draft, else the applied override, else the bundled source); Run checks it against the bundled screen's contract and applies it live."),
        LoomFunction("revert", kind: .action, access: .app, summary: "Screen kind: removes the screen's override and its draft, so the bundled screen shows again."),
        LoomFunction("discardDraft", kind: .action, access: .app, summary: "Screen kind: drops the change that was not applied and goes back to the applied version."),
        LoomFunction("openDemo", ["id"], kind: .action, access: .app, summary: "Opens a downloaded Loom demo page read-only as a project of the demo kind; Run shows its live preview."),
        LoomFunction("downloadDemos", kind: .action, access: .app, summary: "Downloads or updates the Loom demos from github.com/TelegramMessenger/Loom-demo (the user pressed Download); progress and the pages arrive in demos."),
        LoomFunction("duplicateDemo", kind: .action, access: .app, summary: "Demo kind: copies the open demo, with its modules, into a new add-on project and opens it."),
        LoomFunction("searchLibrary", ["query", "filter"], kind: .action, access: .app, summary: "Fills library with the views, modifiers, prelude components, library functions and stdlib entries available to the open file at its trust, matching query; filter is all, views, modifiers, prelude, libraries or stdlib."),
        LoomFunction("selectLibrary", ["id"], kind: .action, access: .app, summary: "Shows the library entry with this id (its qualified name) in library.selected."),
        LoomFunction("insertLibrary", ["id"], kind: .action, access: .app, summary: "Inserts the library entry's snippet at the editor's caret, adding the import its library needs."),
        LoomFunction("setPreviewState", ["name", "value"], kind: .action, access: .app, summary: "Sets a state slot of the live preview from a Loom literal (true, 3, \"text\", [1, 2]), as the State scope edits it."),
        LoomFunction("clearEvents", kind: .action, access: .app, summary: "Empties the preview's event list."),
        LoomFunction("reviewPermissions", kind: .action, access: .app, summary: "Opens the permission sheet for a preview that waits for the user to allow what its code uses."),
        LoomFunction("restartPreview", kind: .action, access: .app, summary: "Runs the preview again from its initial state."),
        LoomFunction("fetchScreens", kind: .action, access: .app, summary: "Loads the screen sources when this build ships without them (asking before it downloads the build's baseline), then lists them in screens."),
        LoomFunction("decidePairing", ["ticket", "allow"], kind: .action, access: .app, summary: "Answers the pending request to pair a local developer tool."),
        LoomFunction("removeTool", ["name"], kind: .action, access: .app, summary: "Revokes a paired local developer tool."),
        LoomFunction("copyToolSetup", ["client"], kind: .action, access: .app, summary: "Copies the line that connects an AI tool to Telegram over MCP: client is \"claudeCode\", \"codex\" or \"json\" (an mcpServers entry for other tools)."),
        LoomFunction("addToClaude", kind: .action, access: .app, summary: "Adds Telegram as an MCP server to Claude Desktop's configuration, keeping its other servers."),
        LoomFunction("clearLog", kind: .action, access: .app, summary: "Empties the run log."),
        LoomFunction("dictator", ["action"], kind: .action, access: .app, summary: "Gets Dictator ready for the AI Assistant sidebar: \"install\" downloads and installs it (progress arrives in assistant.task), \"open\" opens the installed app so it can connect, \"settings\" shows the Dictator page from Settings over the workspace."),
    ])
}

extension LoomTelegramLibraries {
    public static let developer = LoomLibrary(name: "developer", summary: "The Developer screen's switches and tools. Every function changes logging, networking or the account, crashes the app or resets its data, so only app-shipped screens may call them.", sensitive: .developer, functions: [
        LoomFunction("settings", kind: .source, access: .app, summary: "Source: a record with ready (true once the stored settings have loaded), the switch states logs, animateInputEmoji, nativeGraphicContext, remoteVideo, remoteAudio, compactMemory, debugWebApp, network, downloads, showPeerId, newsSkipReadHistory and accessibilityTree, engine (the chosen network engine, \"mtProtoKit\" or \"rust\") and activeEngine (the one running now), and the flags newsFeed (the news feed API exists), debug (a Debug build) and loomTools (the app installed Loom Developer), which add rows."),
        LoomFunction("set", ["key", "on"], kind: .action, access: .app, summary: "Turns the switch key (one of the switch names in developer.settings) on or off and stores it."),
        LoomFunction("setEngine", ["engine"], kind: .action, access: .app, summary: "Chooses the network engine (\"mtProtoKit\" or \"rust\"): switches at once when it can, or explains why not (the server disabled Rust, or a restart is needed, with a Restart button)."),
        LoomFunction("addAccount", kind: .action, access: .app, sensitive: .signIn, summary: "Asks whether to add an account, with a Test Environment option, and starts the login flow."),
        LoomFunction("openLogs", kind: .action, access: .app, summary: "Shows the logs folder in Finder."),
        LoomFunction("memoryReport", kind: .action, access: .app, summary: "Writes a memory report (footprint, malloc, layer contents by owner) to the log and shows its top lines."),
        LoomFunction("accessibilityAudit", kind: .action, access: .app, summary: "Audits the accessibility of every visible window, copies the report to the clipboard and shows a summary."),
        LoomFunction("crash", kind: .action, access: .app, summary: "Crashes the app on purpose."),
        LoomFunction("reset", ["kind"], kind: .action, access: .app, summary: "Asks with a red confirmation, keeps the login, clears the database (kind \"database\") or the database and the cache (\"databaseAndCache\") and relaunches."),
        LoomFunction("loomDeveloper", kind: .action, access: .app, summary: "Opens the Loom Developer workspace window: add-on projects created, edited and run in the app as development plugins, Telegram's own screens edited as overrides and applied live, and the AI Assistant."),
        LoomFunction("plugins", kind: .action, access: .app, summary: "Opens the plugin manager. Stable and App Store builds reach plugins only from here, because General settings hide them."),
        LoomFunction("mockups", kind: .action, access: .app, summary: "Debug builds: shows the menu of mockups in the checkout's mockups folder to open one as a modal or a page."),
        LoomFunction("resetLoomOverrides", kind: .action, access: .app, summary: "Debug builds: deletes every screen override in the Loom override folder (the screens go back to their bundled versions)."),
        LoomFunction("resetLoomPermissions", kind: .action, access: .app, summary: "Forgets every permission given to code in the Loom editor and demos, so it asks again before it uses the Telegram account."),
    ])
}

extension LoomTelegramLibraries {
    public static let privacySecurity = LoomLibrary(name: "privacySecurity", summary: "Settings > Privacy and Security of the current account (a per-screen library: PrivacySecurityLoomLibrary.make(context:initialSettings:twoStep:)). Each open screen keeps its own copy of the account's privacy settings, updated by the pages it opens.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Publishes loaded, twoStepSet, passcode, blocked, passkeyCount, passkeyOptions, appStore, emailPattern, phonePrefix, languageCode and debug. Optional privacy contains the account and message timeouts in seconds, selective rules with mode, allowed and denied user counts and premium, and the messages selection. A nil exception count means the set is empty. accountTimeout, globalTimeout and sensitiveOverride are local edits. canAdjustSensitiveContent, sensitiveContentEnabled, suggestions, webSessions and optional secretPreview reflect account settings."),
        LoomFunction("refreshTwoStep", kind: .action, access: .app, summary: "Asks the server again whether a cloud password is set, as the screen does every time it appears."),
        LoomFunction("open", ["id"], kind: .action, access: .app, summary: "Opens what a row leads to: twoStep, passkeys, passcode, hiddenChats, blocked, globalTimer, loginEmail (the login email setup), webSessions or lockdown. globalTimer waits for the privacy settings."),
        LoomFunction("openPrivacy", ["kind"], kind: .action, access: .app, summary: "Once the privacy settings arrived and while this screen is on top with no modal, pushes the page of one kind: phoneNumber, presence, groupInvitations, voiceCalls, profilePhoto, bio, gifts, birthday, savedMusic, forwards, voiceMessages or messages. Its changes update state()."),
        LoomFunction("setAccountTimeout", ["seconds"], kind: .action, access: .app, sensitive: .account, summary: "Deletes the account after this many seconds without coming online, and shows it in state() at once."),
        LoomFunction("setSuggestions", ["on"], kind: .action, access: .app, summary: "Turns suggesting frequent contacts on or off; turning it off deletes that data on the server."),
        LoomFunction("clearDrafts", kind: .action, access: .app, summary: "Deletes every cloud draft of the account, with the modal progress."),
        LoomFunction("setSensitive", ["on"], kind: .action, access: .app, summary: "Shows (true) or filters sensitive media in public channels on all of the account's devices."),
        LoomFunction("setSecretPreview", ["on"], kind: .action, access: .app, summary: "Lets Telegram servers generate link previews in secret chats on this Mac."),
    ])
}

extension LoomTelegramLibraries {
    public static let notifications = LoomLibrary(name: "notifications", summary: "Notification settings of the current account.", functions: [
        LoomFunction("reactions", kind: .source, access: .app, summary: "Source: reaction notifications as a record with messages (\"everyone\", \"contacts\" or \"nobody\": whose reactions to my messages notify), showSender and sound (the display name of the reaction sound, the in-app tone when it is the default)."),
        LoomFunction("setReactions", ["from"], kind: .action, access: .app, summary: "Sets whose reactions to my messages notify: \"everyone\", \"contacts\" or \"nobody\" (off)."),
        LoomFunction("toggleReactionSender", kind: .action, access: .app, summary: "Shows or hides the sender's name in reaction notifications."),
        LoomFunction("reactionSound", kind: .action, access: .app, summary: "Pushes the notification sound picker for reactions."),
        LoomFunction("preferences", kind: .source, access: .app, summary: "Source: Notifications and Sounds as a record: loaded (false until every part arrived), denied (macOS notifications are turned off for the app), accounts (more than one account is logged in), allAccounts, enabled, previews, tone (the display name of the default sound), attention (bounce the Dock icon), inFocus (show notifications while the app is in focus), inAppSounds (the sent message sound), badge, groups and channels (muted chats counted in the badge), countMessages (the badge counts messages instead of chats), contactsJoined, session (the current session is known), secretChats and calls (this session accepts them), and categories: privateChats, groupChats and channels as {on, exceptions}, stories as {mute: \"default\", \"muted\" or \"unmuted\", exceptions}, reactions as {on}."),
        LoomFunction("toggle", ["key"], kind: .action, access: .app, summary: "Flips one switch of preferences(): allAccounts, enabled, previews, attention, inFocus, inAppSounds, badge, groups, channels, countMessages, contactsJoined, secretChats or calls."),
        LoomFunction("tone", kind: .action, access: .app, summary: "Pushes the notification sound picker for the default sound of this device."),
        LoomFunction("openCategory", ["id"], kind: .action, access: .app, summary: "Pushes the settings of a category: privateChats, groupChats, channels or stories; its exceptions stay shared with preferences()."),
        LoomFunction("openReactions", kind: .action, access: .app, summary: "Pushes the reaction notification settings."),
        LoomFunction("resetAll", kind: .action, access: .app, summary: "Resets every custom notification setting of every chat and removes all exceptions at once. Ask first with ui.confirm."),
        LoomFunction("openSystemSettings", kind: .action, access: .app, summary: "Opens the Notifications pane of macOS System Settings."),
        LoomFunction("category", kind: .source, access: .app, summary: "Source (notification category screen only): the settings of the category it was opened for as a record: ready, loaded (false until the exceptions arrive), enabled (Show Notifications), storyMute (\"default\", \"muted\" or \"unmuted\"; stories), previews (message previews, or the sender's name for stories), sound (the category sound's display name, the in-app tone when it is the default), exceptions (the category's exceptions sorted by title) and automatic (stories: the top 5 recent peers). Each peer is a record with id, title, avatar (for PeerRow), mute (\"default\", \"unmuted\" or \"muted\"), forever (muted forever), mutedNow (muted until a time still ahead), until (that time as a medium date), sound (a custom sound), previews and hideSender (\"default\", \"show\" or \"hide\") and storyMute."),
        LoomFunction("toggleCategory", kind: .action, access: .app, summary: "Toggles Show Notifications for the category (stories: New Stories, all stories on or back to the default)."),
        LoomFunction("toggleImportant", kind: .action, access: .app, summary: "Stories: toggles Important Stories (off mutes all stories, on goes back to the default)."),
        LoomFunction("toggleCategoryPreviews", kind: .action, access: .app, summary: "Toggles message previews for the category (stories: the sender's name)."),
        LoomFunction("categorySound", kind: .action, access: .app, summary: "Pushes the notification sound picker for the category."),
        LoomFunction("addException", kind: .action, access: .app, summary: "Picks a chat of the category that is not an exception yet and opens its exception settings as a modal."),
        LoomFunction("editException", ["id", "automatic"], kind: .action, access: .app, summary: "Opens the exception settings of this peer as a modal; automatic marks a stories peer shown automatically."),
        LoomFunction("muteException", ["id", "seconds"], kind: .action, access: .app, summary: "Mutes this peer for seconds (0 unmutes, 2147483647 is forever)."),
        LoomFunction("muteExceptionUntil", ["id", "timestamp"], kind: .action, access: .app, summary: "Mutes this peer until the timestamp (seconds since 1970); nothing when it has passed."),
        LoomFunction("setExceptionStories", ["id", "muted"], kind: .action, access: .app, summary: "Stories: keeps this peer in the exceptions and mutes (true) or unmutes (false) its stories."),
        LoomFunction("setExceptionSender", ["id", "hide"], kind: .action, access: .app, summary: "Stories: keeps this peer in the exceptions and hides (true) or shows (false) the sender's name."),
        LoomFunction("setExceptionPreviews", ["id", "show"], kind: .action, access: .app, summary: "Shows (true) or hides (false) message previews for this peer."),
        LoomFunction("exceptionSound", ["id"], kind: .action, access: .app, summary: "Keeps this peer in the exceptions and pushes the notification sound picker for it."),
        LoomFunction("removeExceptions", ["ids"], kind: .action, access: .app, summary: "Removes these peers (a list of ids) from the category's exceptions."),
        LoomFunction("exception", kind: .source, access: .app, summary: "Source (notification exception modal only): one chat's notification settings in a category, read once when the modal opens, with the tone list kept live, as a record: ready; mute, the chat's own setting (\"default\", \"on\": unmuted or a mute that has ended, \"off\": muted now; stories: the chat's story setting); categoryMute, the category's (\"on\" or \"off\"; stories: \"default\" while the category follows the default); previews, the chat's own message previews (stories: the sender's name), \"default\", \"on\" or \"off\", and categoryPreviews (Bool); sound, the chat's own tone id; canAdd (fewer uploaded tones than the account may keep); cloud (uploaded tones), modern (Default, None and the 12 alert tones) and classic (the 8 classic tones) as {id, title} records, Default titled with the category's sound. Tone ids are \"default\", \"none\", \"modern.<n>\", \"classic.<n>\" and \"cloud.<file id>\"."),
        LoomFunction("playTone", ["id"], kind: .action, access: .app, summary: "Plays the tone with this id once without saving it; Default and None play nothing."),
        LoomFunction("saveException", ["mute", "previews", "sound"], kind: .action, access: .app, summary: "Saves the exception modal's chat: mute \"on\" (always on) or \"off\" (always off), previews \"on\" or \"off\" (stories: show or hide the sender's name), sound a tone id; \"\" leaves that setting as it is. Keeps the chat in the category's exceptions when anything was saved."),
        LoomFunction("uploadTone", ["event"], kind: .action, access: .app, summary: "Shows the .m4a file panel and uploads the picked file as a notification tone (an alert when it is too big), behind the modal progress; replies `on <event>(id)` with the new tone's id."),
        LoomFunction("removeTone", ["id"], kind: .action, access: .app, summary: "Removes the uploaded tone with this id (\"cloud.<file id>\"), behind the modal progress."),
        LoomFunction("sounds", kind: .source, access: .app, summary: "Source: the notification sound picker as a record with tone (the id of the tone the screen edits), listed (true once the account's uploaded sounds have loaded), canAdd (fewer uploaded sounds than the server allows), cloud (the uploaded sounds) and tones (the 22 built-in choices: default, none, 12 modern and 8 classic), both lists of records with id and title. Ids are \"default\", \"none\", \"modern.<n>\", \"classic.<n>\" and \"cloud.<file id>\". The presenter decides which tone is edited: the in-app tone, a category, a chat or reactions."),
        LoomFunction("setTone", ["id"], kind: .action, access: .app, summary: "Plays the sound with this id (nothing for default or none), reports turning sounds on or off to analytics and saves it as the edited tone."),
    ])
}

extension LoomTelegramLibraries {
    public static let botAdmin = LoomLibrary(name: "botAdmin", summary: "Adding a bot to a group or channel as an admin or a member (Add Bot). Each open screen is bound to one bot and one chat. App-shipped screens only.", functions: [
        LoomFunction("setup", kind: .source, access: .app, summary: "Provides the initial Add Bot data as a record. ready is true when the data is available. kind is channel (broadcast), forum, supergroup or group (basic group). isGroup selects group permission titles. creator indicates the account can grant all rights, and allowed lists the rights other accounts may grant. rights lists the initially selected rights, adminId is the bot's id as a string, adminTitle and chatTitle are display names, and bot contains the title and avatar image name for the bot row. Right names: changeInfo, postMessages, editMessages, deleteMessages, banUsers, inviteUsers, pinMessages, addAdmins, manageCalls, anonymous, postStories, editStories, deleteStories, manageTopics, welcome, manageDirect."),
        LoomFunction("add", ["event", "admin", "rights", "rank"], kind: .action, access: .app, summary: "Adds the screen's bot as a member or, when admin is true, as an administrator with the named rights and custom rank (nil until edited). Promoting a bot in a basic group upgrades the group first. Replies to event with a record containing ok and peerId (the destination chat id as a string, including the new id after an upgrade) on success. On failure ok is false. rightsError carries a promotion error code, memberError carries a membership or generic error code, and inactive is true if the account must make room for another channel. If the progress overlay is cancelled, the reply contains only ok: false."),
    ])
}

extension LoomTelegramLibraries {
    public static let gigagroup = LoomLibrary(name: "gigagroup", summary: "Converting a group to a broadcast group (Broadcast Groups landing). Each open screen is bound to one group. App-shipped screens only.", functions: [
        LoomFunction("convert", ["event"], kind: .action, access: .app, summary: "Converts the screen's group to a broadcast group behind the modal progress and replies `on <event>(ok)`: true once converted, false on an error (show l10n(\"UnknownError\") with ui.info)."),
    ])
}

extension LoomTelegramLibraries {
    public static let storageExceptions = LoomLibrary(name: "storageExceptions", summary: "Keep Media exceptions of one storage category (Storage Usage > Keep Media > a category). Each open screen is bound to its category. App-shipped screens only.", functions: [
        LoomFunction("list", kind: .source, access: .app, summary: "Source: a record ready (false until the first load) and items: every chat with its own Keep Media period in the account's settings order, hidden chats left out, as records id, title, avatar (for PeerRow), kind (\"user\" for users and bots, \"group\" for basic groups, supergroups and gigagroups, \"channel\" for broadcast channels, \"\" otherwise: filter by the screen's category) and timeout (seconds; 2147483647 is never)."),
        LoomFunction("setTimeout", ["id", "seconds"], kind: .action, access: .app, summary: "Sets the Keep Media period of the chat with this id: 86400, 604800, 2678400 or 2147483647 (forever)."),
        LoomFunction("remove", ["ids"], kind: .action, access: .app, summary: "Removes the exceptions of these chat ids. Ask first with ui.confirm when removing several."),
        LoomFunction("add", kind: .action, access: .app, summary: "Opens the chat picker of the category; picked chats become exceptions kept forever, added first."),
    ])
}

extension LoomTelegramLibraries {
    public static let privacyExceptions = LoomLibrary(name: "privacyExceptions", summary: "The always/never exception list of one privacy setting (Privacy and Security > a setting > Always/Never Share With, and the paid-messages exceptions). Each open screen edits the list it was opened with and reports every change back to the setting's screen. App-shipped screens only.", functions: [
        LoomFunction("list", kind: .source, access: .app, summary: "Source: a record ready (true once loaded) and items: the exceptions, hidden chats left out, with the Mini Apps and Premium Users categories first when the setting offers them, as records id, title, avatar (for PeerRow) and status (\"N members\" for groups with a known count, else \"\")."),
        LoomFunction("remove", ["id"], kind: .action, access: .app, summary: "Removes the exception with this id."),
        LoomFunction("add", kind: .action, access: .app, summary: "Opens the users-and-groups picker with the current exceptions selected; the picked set replaces the list (kept order, new ones appended, picked categories first)."),
        LoomFunction("open", ["id"], kind: .action, access: .app, summary: "Opens the info page of the chat with this id; categories open nothing."),
    ])
}

extension LoomTelegramLibraries {
    public static let selectivePrivacy = LoomLibrary(name: "selectivePrivacy", summary: "One selective privacy setting of the account (Privacy and Security > Last Seen, Phone Number, Profile Photos, Forwards, Calls, Groups, Voice Messages, Bio, Birthday, Gifts, Saved Music): its rule, exceptions, peer-to-peer calls, phone discovery, read time, accepted gifts and public photo. App-shipped screens only.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Publishes kind, premium, counts (numbers of users in disable, enable, p2pDisable and p2pEnable), enableForPremium, enableForBots, disablePeerCount (number of peers in disable), hasBirthday, hasFallbackPhoto, fallbackAvatar and uploading. The initial record holds setting and optional p2p (everybody, contacts or nobody), optional discovery, and the global settings hideReadTime, gifts and showGiftButton (nil when unavailable). Each gifts flag (unlimited, limited, unique, premium and channel) is true when disallowed."),
        LoomFunction("select", ["mode"], kind: .action, access: .app, summary: "Records the analytics step of picking the rule everybody, contacts or nobody."),
        LoomFunction("exceptions", ["list"], kind: .action, access: .app, summary: "Pushes the exceptions list disable, enable, p2p.disable or p2p.enable; a change there removes the picked chats from the opposite list and updates the counts."),
        LoomFunction("photo", ["source"], kind: .action, access: .app, summary: "Starts setting the public photo: file opens the photo-or-video panel and the image editor, customize opens the avatar constructor; the upload progress shows through uploading."),
        LoomFunction("removePhoto", kind: .action, access: .app, summary: "Removes the public (fallback) photo with a progress modal."),
        LoomFunction("birthday", kind: .action, access: .app, summary: "Opens the birthday picker and saves the picked date."),
        LoomFunction("save", ["selection"], kind: .action, access: .app, summary: "Saves the screen when it leaves: selection is a record setting, p2p, discovery, hideReadTime, gifts and showGiftButton. Sends only what changed (the rule with its exceptions, phone discovery, the global privacy settings) and reports the change to the presenting screen."),
    ])
}

extension LoomTelegramLibraries {
    public static let quickReplies = LoomLibrary(name: "quickReplies", summary: "The account's Telegram Business quick replies (message shortcuts). App-shipped screens only.", functions: [
        LoomFunction("list", kind: .source, access: .app, summary: "Source: a record ready (false until the first load), limit (how many shortcuts the account may have: quick_replies_limit from the app configuration, 20 by default, minus 2, plus 1 for each of the greeting and away shortcuts present), avatar (the image name of the account's own avatar) and items, one record per shortcut in server order: id (its name, without the slash), spans (\"/name \" in the text colour, then its first message as the chat list shows it: plain runs that take the Text's colour and custom emoji) and more (how many further messages it has, 0 when one). Keeps the list updated from the server."),
        LoomFunction("open", ["shortcut"], kind: .action, access: .app, summary: "Opens the message editor chat of the shortcut with this name; a name that does not exist yet starts a new shortcut."),
        LoomFunction("add", kind: .action, access: .app, summary: "Shows the New Quick Reply name modal (business.quickreplyname); Done opens the message editor chat for the new name."),
        LoomFunction("editName", ["shortcut"], kind: .action, access: .app, summary: "Shows the Edit Quick Reply name modal prefilled with this shortcut's name; Done renames it on the server."),
        LoomFunction("remove", ["shortcut"], kind: .action, access: .app, summary: "Deletes the shortcut and its messages on the server. Ask first with ui.confirm."),
        LoomFunction("reorder", ["shortcuts"], kind: .action, access: .app, summary: "Saves the shortcuts' order: the list of their names, first to last."),
        LoomFunction("cleanName", ["text"], access: .app, summary: "text without the leading and trailing characters that are not letters or digits, as the shortcut name field filters what is typed: quickReplies.cleanName(\"/hi there!\") is \"hi there\"."),
    ])
}

extension LoomTelegramLibraries {
    public static let aiStyle = LoomLibrary(name: "aiStyle", summary: "Creating or editing a custom AI text style (its icon, name, instructions and author link). Each open screen is bound to the style it edits, if any. App-shipped screens only.", functions: [
        LoomFunction("pickEmoji", ["event", "id"], kind: .action, access: .app, summary: "Opens the style emoji picker under the element with this id. A pick runs `on <event>(fileId)` with the custom emoji file id as a string."),
        LoomFunction("save", ["event", "name", "prompt", "displayAuthor", "fileId"], kind: .action, access: .app, summary: "Creates the style, or saves the edited one, behind the modal progress. The saved-style limit, its Premium upsell and errors are shown by the app. Runs `on <event>(ok)`: true once saved and reported to the presenter."),
        LoomFunction("delete", ["forAll"], kind: .action, access: .app, summary: "Deletes the edited style for everyone when forAll is true, or removes it from the account's saved styles, and reports it to the presenter. Close the screen after it."),
    ])
}

extension LoomTelegramLibraries {
    public static let community = LoomLibrary(name: "community", summary: "Communities of the current account: their admins, the admin editor, and linking chats. App-shipped screens only.", functions: [
        LoomFunction("linkSubject", kind: .source, access: .app, summary: "Source: the chat or bot the current picker was opened for, as {kind, avatar, stackScale}. Kind is channel, bot or group. Avatar is the image name for its header photo, or an empty string if the peer is missing. StackScale sizes the community artwork so its front card matches the avatar. The caller supplies the peer when opening the picker."),
        LoomFunction("linkTargets", kind: .source, access: .app, summary: "Source: the current account's joined communities in list order ({ids, details, limit}). Each decimal-string id maps to {canManage, linkedCount} in details. CanManage means the account may add linked chats. LinkedCount is the cached number of linked chats, or zero while unknown. Limit is the maximum number of linked chats per community."),
        LoomFunction("openCreate", kind: .action, access: .app, summary: "Opens the form for creating a community with the chat or bot the current picker was opened for. Sends linkFinished() after a successful creation."),
        LoomFunction("openAdd", ["communityId"], kind: .action, access: .app, summary: "Opens the form for adding the current picker's chat or bot to the community with this decimal-string peer id. Sends linkFinished() when the link or join request succeeds."),
        LoomFunction("admins", ["communityId"], kind: .source, access: .app, summary: "Source: {canAdd, loaded, ids, roles} for the community with this peer id: canAdd is true when the account may change the community's info (and so add admins), loaded is false until the first admins page arrives, ids lists the admins' peer ids in order (pass it to peers.get for the rows) and roles maps each id to {creator, promoter (the display name of whoever promoted the admin, \"\" when unknown)}. Updates when the community or its admins change."),
        LoomFunction("addAdmin", ["communityId"], kind: .action, access: .app, summary: "Picks a member who is not an admin yet and opens the admin editor for them as a modal."),
        LoomFunction("openAdmin", ["communityId", "peerId"], kind: .action, access: .app, summary: "Opens the admin editor for this admin as a modal."),
        LoomFunction("adminEditor", kind: .source, access: .app, summary: "Reads the target supplied by the community admin editor's caller. Returns the target's decimal-string peer id, role (creator, admin, or member), and rights (changeInfo, manageLinkedPeers, and banUsers booleans). A member starts with the default community admin rights. Returns nil when no editor was supplied."),
        LoomFunction("updateAdminRights", ["rights"], kind: .action, access: .app, summary: "Updates the selected admin in the community supplied by the caller. Pass changeInfo, manageLinkedPeers, and banUsers booleans in a record to add or edit an admin, preserving rights outside the record. Pass nil to dismiss an existing admin. Runs on adminRightsResult(error) with nil on success or a localization key on failure."),
        LoomFunction("addChatMemberCount", ["peerId"], kind: .source, access: .app, summary: "Refreshes the cached data of the group or channel with this peer id and publishes its member count as it changes. Publishes zero when the count is unavailable. Pass the peer id as a decimal string."),
        LoomFunction("addChat", ["communityId", "peerId", "visible"], kind: .action, access: .app, summary: "Links the group or channel to the community using decimal-string peer ids. When visible is false, only invited members and community admins can see the chat. Keep addChatMemberCount(peerId) active for the lifetime of the request. Replies to addChatResult(status, text) with added or requestCreated on success, or peersTooMuch, adminRequired, generic, or serverProvided on failure. Only serverProvided includes the server's error text."),
        LoomFunction("create", ["peerId", "title", "visible"], kind: .action, access: .app, summary: "Creates a community with this title for the group or channel with this decimal-string peer id, linking the chat as visible or, when visible is false, hidden (only invited members and community admins can see it). Keep addChatMemberCount(peerId) active for the lifetime of the request. Replies to createResult(status) with created on success, or adminRequired or generic on failure."),
        LoomFunction("viewState", kind: .source, access: .app, summary: "Watches the community supplied by the caller. Returns its title (nil until known), admin rights as admin, collapsed chat-list setting, pending request count, and chats in link order with nil for unresolved peers. Each chat supplies its decimal-string id, title, channel participation status as participation (0 for a member, nil for other peer types), botHasWebApp (nil for non-bots), addressName, canViewHistory, optional link visibility as visible, members, attributed message preview as text spans, latest timestamp and display date, unread count, markedUnread and muted."),
        LoomFunction("setViewCollapsed", ["collapsed"], kind: .action, access: .app, summary: "Sets whether the caller's community appears as one chat in the main chat list. Sends communityViewFailed() on error."),
        LoomFunction("toggleViewMute", ["peerId"], kind: .action, access: .app, summary: "Toggles notification muting for the linked chat with this decimal-string peer id."),
        LoomFunction("changeViewLink", ["peerId", "visible"], kind: .action, access: .app, summary: "Sets the visibility of the linked chat with this decimal-string peer id in the caller's community. Pass nil to remove the link after confirmation. Sends communityViewFailed() on error."),
        LoomFunction("openViewEdit", kind: .action, access: .app, summary: "Opens the caller's community settings. Close the community view first."),
        LoomFunction("openViewRequests", kind: .action, access: .app, summary: "Shows the pending chat suggestions for the caller's community above the current view. Sends communityViewRequestSettings() when the user chooses to open community settings from that modal."),
        LoomFunction("pickViewChat", ["title"], kind: .action, access: .app, summary: "Opens a group and channel picker with the given title, excluding chats already linked to the caller's community. Sends communityViewChatPicked(peerId) with the selected decimal-string peer id."),
        LoomFunction("openViewAddChat", ["peerId"], kind: .action, access: .app, summary: "Opens the visibility and confirmation form for adding this decimal-string peer id to the caller's community. Refreshes the community data when the form succeeds."),
        LoomFunction("openMiniApp", ["peerId"], kind: .action, access: .app, summary: "Opens the main Mini App for a bot shown in the caller's community. Pass the bot's decimal-string peer id and close the current modal first."),
    ])
}

extension LoomTelegramLibraries {
    public static let payments = LoomLibrary(name: "payments", summary: "Chooses a payment method for the current checkout. App-shipped screens only.", sensitive: .money, functions: [
        LoomFunction("methods", kind: .source, access: .app, summary: "Source: the checkout's available methods in display order. Each record has id, title and kind (savedCard, provider or webToken)."),
        LoomFunction("selectSavedCard", ["id"], kind: .action, access: .app, summary: "Selects the saved card with this method id for the current checkout."),
        LoomFunction("openProvider", ["id"], kind: .action, access: .app, summary: "Opens the payment form for the checkout's additional provider with this method id."),
        LoomFunction("addCard", kind: .action, access: .app, summary: "Opens the new card form for the current checkout."),
    ])
}

extension LoomTelegramLibraries {
    public static let aiProfile = LoomLibrary(name: "aiProfile", summary: "Profiles of AI assistant chats and agent groups, shown in the AI profile modal or pushed in the sidebar. Every function reads or changes the user's AI chats, so only app-shipped screens may use them.", functions: [
        LoomFunction("chat", ["id"], kind: .source, access: .app, summary: "Source: the AI chat with this conversation id as a record: ready, title, main (the main chat, which can't be moved or deleted), project (\"\" for none), projects (every project name), pinned, chatList, peer (the chat is tied to a Telegram chat, so agents can join it), agents (records with id, name, detail and avatar, an agentAvatar: image name; the agents tied to the chat), candidates (records with title and id: the custom agents that can still join) and known (how many custom agents exist). The profile closes itself when the chat is deleted."),
        LoomFunction("renameChat", ["id"], kind: .action, access: .app, summary: "Asks for a new title for the chat and renames it."),
        LoomFunction("openChat", ["id"], kind: .action, access: .app, summary: "Closes the profile and opens the chat."),
        LoomFunction("deleteChat", ["id"], kind: .action, access: .app, summary: "Closes the profile and deletes the chat with the agent's memory of it. Ask first with ui.confirm."),
        LoomFunction("setPinned", ["id", "on"], kind: .action, access: .app, summary: "Pins or unpins the chat."),
        LoomFunction("setChatList", ["id", "on"], kind: .action, access: .app, summary: "Shows the chat in the Telegram chat list, or hides it."),
        LoomFunction("move", ["id", "project"], kind: .action, access: .app, summary: "Moves the chat into the named project; \"\" takes it out of its project."),
        LoomFunction("newProject", ["id"], kind: .action, access: .app, summary: "Asks for a project name, creates the project and moves the chat into it."),
        LoomFunction("openAgent", ["id"], kind: .action, access: .app, summary: "Opens the profile of the custom agent with this id, pushed onto the same profile stack."),
        LoomFunction("addAgent", ["id", "agent"], kind: .action, access: .app, summary: "Ties the custom agent to the chat's Telegram chat; shows an alert if that fails."),
        LoomFunction("removeAgent", ["id", "agent"], kind: .action, access: .app, summary: "Unties the custom agent from the chat's Telegram chat; shows an alert if that fails. Ask first with ui.confirm."),
        LoomFunction("group", ["id"], kind: .source, access: .app, summary: "Source: the agent group with this id as a record: ready, name, avatar (an agentAvatar: image name), members (records with id, name, role, avatar and known; the first one is the lead), known (how many custom agents exist), candidates (records with title and id: agents not in the group), maximum (most members a group can have), discuss, summary, saving (a change is being saved), chat (the group has a chat) and chatList. The profile closes itself when the group is deleted."),
        LoomFunction("reloadGroup", ["id"], kind: .action, access: .app, summary: "Reloads the group when the screen comes back from a member's profile opened with openMember; does nothing otherwise. Call it from `on reappear()`."),
        LoomFunction("renameGroup", ["id"], kind: .action, access: .app, summary: "Asks for a new group name and saves it."),
        LoomFunction("openGroupChat", ["id"], kind: .action, access: .app, summary: "Closes the profile and opens the group's chat."),
        LoomFunction("deleteGroup", ["id"], kind: .action, access: .app, summary: "Deletes the group and its chat (the agents stay) and closes the profile. Ask first with ui.confirm."),
        LoomFunction("setMembers", ["id", "members"], kind: .action, access: .app, summary: "Saves the group's members, a list of agent ids with the lead first; an empty list does nothing."),
        LoomFunction("setDiscuss", ["id", "on"], kind: .action, access: .app, summary: "Turns the group's discussion round on or off."),
        LoomFunction("setSummary", ["id", "on"], kind: .action, access: .app, summary: "Turns the lead summary on or off."),
        LoomFunction("setGroupChatList", ["id", "on"], kind: .action, access: .app, summary: "Shows the group's chat in the Telegram chat list, or hides it; creates the chat entry when there is none yet."),
        LoomFunction("openMember", ["id", "agent"], kind: .action, access: .app, summary: "Opens a member's agent profile, pushed onto the same profile stack."),
    ])
}

extension LoomTelegramLibraries {
    public static let device = LoomLibrary(name: "device", summary: "This device as the account's other sessions see it.", functions: [
        LoomFunction("systemName", kind: .source, access: .user, summary: "Source: the system model name of this Mac, which other sessions show when no custom name is set."),
        LoomFunction("rename", ["name"], kind: .action, access: .app, summary: "Saves the name other sessions show for this device (spaces collapsed, cut to the limit); an empty name goes back to the system name. The session list refreshes once the screen has closed."),
    ])
}

extension LoomTelegramLibraries {
    public static let lockdown = LoomLibrary(name: "lockdown", summary: "Lockdown Mode: an extreme, optional protection with a rule (allow, ask or never) per kind of content or action.", functions: [
        LoomFunction("state", kind: .source, access: .user, summary: "Source: enabled (Lockdown Mode is on) and rules, a list in category order of records with id (the category: nonContactChats, bots, media, automaticMedia, riskyFiles, links, miniApps, webEmbeds, webPayments, advancedWebFeatures, rareImageFormats, destructiveActions, assistant), supported (the rules it offers: allow, ask, never) and selected (the index of its current rule in supported). Follows every change."),
        LoomFunction("privacy", kind: .source, access: .app, summary: "Source: loaded (false until the account's privacy settings arrive; they load only while Lockdown Mode is on) and contactsOnly (calls, group invites and chats from non-contacts are limited to contacts)."),
        LoomFunction("setEnabled", ["on"], kind: .action, access: .app, sensitive: .security, summary: "Turns Lockdown Mode on (after its feature intro, or an alert that can also limit calls and messages to contacts) or off (after a confirmation)."),
        LoomFunction("setRule", ["category", "rule"], kind: .action, access: .app, sensitive: .security, summary: "Sets the rule (allow, ask or never) of a category; blocking rare image formats takes effect at once."),
        LoomFunction("setContactsOnly", ["on"], kind: .action, access: .app, sensitive: .security, summary: "Limits calls, group invites and chats from non-contacts to contacts, or restores what the account had before; shows progress, and an alert when there is nothing to restore."),
    ])
}

extension LoomTelegramLibraries {
    public static let savedTag = LoomLibrary(name: "savedTag", summary: "Text labels for emoji tags in the account's Saved Messages.", functions: [
        LoomFunction("save", ["reaction", "title"], kind: .action, access: .app, summary: "Updates the text label for a Saved Messages tag. Pass a reaction record with one of builtin (an emoji string), custom (a numeric emoji file id), or stars (true). Pass nil as title to remove the label. The change is applied locally while it syncs."),
        LoomFunction("showSuccess", kind: .action, access: .user, summary: "Schedules Telegram's half-second checkmark over the account window on the next main-loop turn so the tag label editor can close first."),
    ])
}

extension LoomTelegramLibraries {
    public static let coldStartLock = LoomLibrary(name: "coldStartLock", summary: "The passcode lock: shown at launch while Telegram's encrypted local data can't be opened yet, and over every window when the app locks itself with the passcode. It has the passcode entry, Touch ID and the recovery panel for an unavailable, missing or damaged device key (a per-screen library: ColdStartLockLoomLibrary.make(lock)). App-shipped screen only.", sensitive: .security, functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: observes the lock session and starts it when the screen opens. coldStart identifies a launch session. recovery is nil for passcode entry or a recovery reason: opening, waiting, deviceKeyUnavailable, databaseUnavailable, deviceKeyMissing, deviceKeyMismatch, deviceKeyDamaged, damaged or notReady. canRetry indicates an installed retry handler. actions is an ordered list of available recovery operations (reset, quit). logout and touchId are the session's link and biometric availability. verifying is true during a check and repeated passcodes are ignored. The session sends lockRejected, lockFocus, lockCleared and lockUnlocked to shake, focus or clear the secret field or close the screen."),
        LoomFunction("submit", kind: .action, access: .app, summary: "Checks the passcode in the screen's secret TextField (secretField coldStartLock.passcode) against the local data off the main thread. The passcode never passes through the document. Ignored while a check runs, after the data opened, while the device key is being retried or while the recovery panel shows. A wrong passcode keeps the spinner for at least one second and then counts a reject."),
        LoomFunction("retry", kind: .action, access: .app, summary: "Runs the recovery panel's accent button: retries opening the local data now (immediately, when the device key is being retried automatically)."),
        LoomFunction("action", ["index"], kind: .action, access: .app, summary: "Runs the recovery panel's link button at index in state.actions: Log Out and Reset asks for a destructive confirmation (dismissed automatically if the data opens meanwhile), checks the data once more and erases only if it still can't be opened; Quit quits Telegram."),
        LoomFunction("logOut", kind: .action, access: .app, sensitive: .signIn, summary: "The log out link: the destructive Log Out and Erase confirmation, then the erase. At launch it rechecks the data first, as the panel's Log Out and Reset does; in the app lock it stops any running check, shows a progress indicator while it logs out, and closes the lock or shows an error."),
        LoomFunction("touchId", kind: .action, access: .app, summary: "The Touch ID button: asks for Touch ID (falling back to the Mac password when biometry fails) and unlocks the app on success (`on lockUnlocked()`). The app lock also asks once by itself when its window becomes key while Telegram is active."),
        LoomFunction("appearance", kind: .source, access: .app, summary: "Source: reports bubbled from the app theme and backgroundMode for gradient and background modes. In other modes, sameColors indicates whether the app's chat background and service item NSColors match. Updates whenever the app appearance changes."),
    ])
}

extension LoomTelegramLibraries {
    public static let passcodeSettings = LoomLibrary(name: "passcodeSettings", summary: "The Passcode settings page: whether a local passcode is set, auto-lock, Touch ID and wallet protection.", sensitive: .security, functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record with ready, hasPasscode, timeout (auto-lock seconds or nil), biometric (the Mac can unlock with Touch ID), useTouchId, walletAvailable, walletProtection (nil or a record with enabled and biometricsEnabled), and walletBiometricsAvailable (macOS can evaluate a biometric-only policy). Updates on every change."),
        LoomFunction("open", ["mode", "enabled"], optional: 1, kind: .action, access: .app, summary: "Pushes the passcode screen for mode: install, change, disable, walletProtection or walletBiometrics (the last two with enabled, the state to switch to)."),
        LoomFunction("setTimeout", ["seconds"], kind: .action, access: .app, summary: "Sets the auto-lock timeout in seconds; -1 disables auto-lock."),
        LoomFunction("setTouchId", ["on"], kind: .action, access: .app, summary: "Turns unlocking with Touch ID on or off."),
    ])
}

extension LoomTelegramLibraries {
    public static let passcode = LoomLibrary(name: "passcode", summary: "The local passcode that locks the app (a per-screen library: PasscodeLoomLibrary.make()).", sensitive: .security, functions: [
        LoomFunction("measure", kind: .action, access: .user, summary: "Estimates the strength of the text in the screen's secret new-passcode field (secretField passcode.new) as the legacy strength meter does, from dictionary words, keyboard sequences, repeats and character classes, and runs `on measured(level)`: 0 for an empty passcode, 1 weak (under 28 bits), 2 normal (under 50 bits), 3 strong. The passcode never passes through the document."),
        LoomFunction("checkNew", ["event", "walletResetConfirmed"], kind: .action, access: .app, summary: "Compares the secret new-passcode and repeat fields and runs `on <event>(newEmpty, againEmpty, different, matchesDefaultKey, walletResetConfirmed)`. The first two flags report whether each field is empty, different reports whether the fields differ, and matchesDefaultKey reports whether the new passcode matches the database key used by profiles without a passcode. The passcodes stay in the native fields."),
        LoomFunction("walletProtectionEnabled", ["active"], parameterTypes: ["bool"], kind: .source, access: .app, summary: "While active, reads once whether wallet protection is enabled so the form can warn that disabling the passcode also removes that protection."),
        LoomFunction("verifyCurrent", ["event"], kind: .action, access: .app, summary: "Checks whether the passcode in the secret current-passcode field (secretField passcode.current) decrypts the local Telegram database. Replies to event with a Boolean. This check leaves the active passcode unchanged."),
        LoomFunction("apply", ["event", "walletResetConfirmed"], kind: .action, access: .app, summary: "Using the secret fields passcode.current and passcode.new, applies the credential change selected when this form opened: installs, changes or disables the Telegram passcode, or toggles wallet passcode or biometric protection. Pass true for walletResetConfirmed only after the user acknowledges wallet key loss and confirms a retry. Replies to event with a status and the number of cooldown seconds (zero for other outcomes). Status is saved, installedWithoutWalletProtection, invalidCode, cooldown, failed, recoveryRequired, earlierWalletPasscode or differentWalletPasscode."),
    ])
}

extension LoomTelegramLibraries {
    public static let tonFunding = LoomLibrary(name: "tonFunding", summary: "Formats balances for Telegram's TON funding screen.", functions: [
        LoomFunction("amount", ["nanotons"], summary: "Formats an integer number of nanotons as TON with comma grouping and up to two decimal digits, truncating extra precision and omitting trailing zeros and the currency label."),
    ])
}

extension LoomTelegramLibraries {
    public static let media = LoomLibrary(name: "media", summary: "Message media shown in lists: thumbnails and the shared audio player. Thumbnail image names (\"media:<key>\") come in the records of the sources that list messages; the key of a message is \"<peerId>_<namespace>_<id>\".", functions: [
        LoomFunction("audio", kind: .source, access: .app, summary: "Source: the shared audio player as a record: id (the key of the message it holds, \"\" when nothing is loaded) and playing (true while it plays). Updates when the player starts, pauses, stops or moves to another message, like legacy rows that listen as APDelegate."),
        LoomFunction("playOrPause", ["id"], kind: .action, access: .app, summary: "Plays or pauses the message id (a message key) in the shared audio player when the player's queue holds it. Otherwise replies `on audioNotQueued(id)`, so the screen starts its own playback (for example its preview action)."),
    ])
}

extension LoomTelegramLibraries {
    public static let settingsSearch = LoomLibrary(name: "settingsSearch", summary: "Search in Settings: results for the query typed in the Settings search field, recent results and opening them. The results are built when the field gets focus and dropped when it loses it.", functions: [
        LoomFunction("results", kind: .source, access: .app, summary: "Source: a record with items (a list of [id, title, desc, icon] records: icon names the settings section, e.g. \"privacy\" or \"faq\"; desc is the section path), recent (true when items are the recent results shown for an empty query) and animated (false on the first value, true after it)."),
        LoomFunction("open", ["id"], kind: .action, access: .app, summary: "Opens the result with this id and records it as a recent result."),
        LoomFunction("clearRecent", kind: .action, access: .app, summary: "Clears the recent results; the results source updates."),
    ])
}

extension LoomTelegramLibraries {
    public static let countryPicker = LoomLibrary(name: "countryPicker", summary: "The countries available in Telegram's country picker.", functions: [
        LoomFunction("countries", kind: .source, access: .app, summary: "Source: Telegram's country list in provider order. Refreshes with the app's language. Each record has an ISO country id, a flag emoji (empty if unavailable), the original name, localizedName (nil if absent), hidden flag and countryCodes. Each countryCodes entry has a calling code and lists of prefixes and phone number patterns."),
    ])
}

extension LoomTelegramLibraries {
    public static let ageVerification = LoomLibrary(name: "ageVerification", summary: "Telegram's age verification prompt and its configured verification Mini App.", functions: [
        LoomFunction("openBot", kind: .action, access: .app, summary: "Looks up the verification bot named in the current account's server configuration, showing progress if the lookup takes time. Opens that bot's main Mini App through Telegram's normal Mini App policy. Does nothing if the bot is missing or cannot be found."),
    ])
}

extension LoomTelegramLibraries {
    public static let contactsList = LoomLibrary(name: "contactsList", summary: "The current account's Contacts tab and its integration with the active chat and pending navigation actions.", functions: [
        LoomFunction("rows", ["visible"], kind: .source, access: .app, summary: "While visible, watches the current account's contacts and presence data, excluding the account itself, duplicates and hidden chats. Publishes {ready, items}, sorted by the configured contact order. Each item has a packed decimal id, avatar image name, title, formatted presence, statusColor, and optional verification and premium marks. When hidden, pauses updates and retains the last list for the tab transition."),
        LoomFunction("selection", kind: .source, access: .app, summary: "Tracks the packed decimal peer id of the currently open chat. Emits an empty string when no chat is open and preserves the previous selection while a message thread is open."),
        LoomFunction("validate", ["ids", "event", "reveal"], kind: .action, access: .app, summary: "Tries the visible contacts in ids, in order, against the tab's pending navigation action. Shows that action's error for each rejected contact. For the first accepted contact, runs the acceptance callback and replies to on event(id, reveal). A click supplies one id, and a keyboard move may supply several."),
        LoomFunction("refreshSelection", kind: .action, access: .app, summary: "Re-emits the current chat location to keep the main navigation's selection in sync before opening another contact's chat."),
        LoomFunction("reselect", kind: .action, access: .app, summary: "Invokes the root navigation's pending action on the already-open chat, when there is one. Does nothing otherwise."),
    ])
}

extension LoomTelegramLibraries {
    public static let contacts = LoomLibrary(name: "contacts", summary: "Adding people to the current account's Telegram contacts: a known Telegram user, or anyone by phone number.", functions: [
        LoomFunction("candidate", ["peerId"], kind: .source, access: .app, summary: "Watches the user identified by the decimal string peerId while the form is open. Returns nil until the user is available, then a record with firstName, lastName, raw phone and formatted displayPhone (both nil when hidden), avatar (an Image name), and canSharePhone (whether Telegram offers a phone privacy exception when adding this user)."),
        LoomFunction("add", ["event", "peerId", "firstName", "lastName", "phone", "note", "sharePhone", "noteEntities"], optional: 1, kind: .action, access: .app, summary: "Adds a known user to this account's contacts using the names and optional private note, with the note's rich-text entities as RichInputRow reports them (optional). Pass an empty phone string when the user's phone is hidden. sharePhone grants that user a phone privacy exception. Shows Telegram's cancellable progress and success checkmark, and replies to on <event>(status) with saved, failed or cancelled."),
        LoomFunction("formatPhone", ["number"], access: .app, summary: "Filters phone input to digits, spaces and plus signs and formats it using the current account's country calling-code patterns. An empty input stays empty."),
        LoomFunction("importPhone", ["event", "request"], kind: .source, access: .app, summary: "Imports a contact for the current account using request.id, firstName, lastName, phone and a private note. Give each attempt a new id and pass nil when idle. Shows progress on slow requests and replies to on event(id, peerId, cancelled). peerId is a packed decimal string on success or nil if the import did not find a Telegram user. Closing the progress indicator reports cancellation. Removing the request cancels its subscription."),
    ])
}

extension LoomTelegramLibraries {
    public static let vcard = LoomLibrary(name: "vcard", summary: "The contact card opened from a Telegram message.", functions: [
        LoomFunction("details", kind: .source, access: .user, summary: "Source: the current contact preview as a record with fields (a list of records with id, kind, label and value), organization, jobTitle and birthday (a localized long date or nil). Fields use the original vCard labels and values. The source starts with cached or fallback details and updates when the validated contact is ready."),
        LoomFunction("displayText", ["value"], summary: "Formats a contact field for display by trimming surrounding whitespace, normalizing line separators and collapsing runs of blank lines. Use the original value when copying the whole field."),
        LoomFunction("copy", ["value"], kind: .action, access: .user, summary: "Copies the complete contact field value to the clipboard."),
    ])
}

extension LoomTelegramLibraries {
    public static let invitePrivacy = LoomLibrary(name: "invitePrivacy", summary: "Offers to message a chat invite link to people who could not be added directly.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Returns whether the invite data has loaded (ready), whether there is a link to send (hasLink: the chat's cached exported invite link, else its public t.me link), and the failed recipients in display order (peers: id, avatar, title, name, requiresPremium). The premiumPeers list contains the people who can be added directly with Premium (id, name, avatar). Updates when the cached link changes."),
        LoomFunction("send", ["ids"], kind: .action, access: .app, summary: "Enqueues the current chat's exported invite link as a message to the selected recipient IDs. Accepts decimal-string peer IDs from invitePrivacy.state and ignores recipients who cannot be contacted or were outside this invitation."),
    ])
}

extension LoomTelegramLibraries {
    public static let invitePermanent = LoomLibrary(name: "invitePermanent", summary: "The permanent invite link of the group or channel that opened the screen (the legacy Invite Link screen).", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record with ready (true once the chat's exported invite link is known), link (that link) and channel (true for a channel, which changes the description and the revoke confirmation)."),
        LoomFunction("copy", kind: .action, access: .app, summary: "Copies the permanent invite link to the clipboard."),
        LoomFunction("share", kind: .action, access: .app, summary: "Opens Telegram's share picker with the permanent invite link."),
        LoomFunction("revoke", kind: .action, access: .app, summary: "Revokes the permanent invite link; the server makes a new one and the state source updates with it. Ask first with ui.confirm."),
    ])
}

extension LoomTelegramLibraries {
    public static let inviteJoin = LoomLibrary(name: "inviteJoin", summary: "Previews and joins Telegram chats from invite links using the account that opened the preview.", functions: [
        LoomFunction("preview", kind: .source, access: .app, summary: "Returns this invite's chat title and member count (title and count), plus a participants list with each preview member's name and avatar image name. Exposes the group avatar as joinLinkPreview:group and the overflow count as joinLinkPreview:remaining:<count>."),
        LoomFunction("join", ["event"], kind: .action, access: .app, summary: "Attempts to join the chat linked to this preview and shows the account's progress modal while it waits. Replies to on <event>(status, peer) with joined, webView, requestSent, tooMuchJoined, tooMuchUsers, flood, generic or empty. Peer is the joined chat's ID for ui.done(peer), or nil when the server did not return a chat."),
        LoomFunction("cancelJoin", kind: .action, access: .app, summary: "Cancels this preview's pending direct join and suppresses later replies. Call before dismissing the preview if the user closes it."),
        LoomFunction("request", ["event"], kind: .action, access: .app, summary: "Submits the invite linked to this screen and shows Telegram's progress over the account window. Close the preview first with ui.done. The request survives dismissal and runs on <event>(status) once. Status is joined (the server returned a peer or a join bot), requestSent (the admins must approve), tooMuchJoined, tooMuchUsers, flood, generic, or empty (no result)."),
        LoomFunction("openDestination", kind: .action, access: .app, summary: "After a join result, consumes the destination once. Hands a joined chat to the invite link's caller, or opens the join bot's Mini App with the server's join parameters. A result without a peer has no destination."),
        LoomFunction("openChannelLimit", kind: .action, access: .app, summary: "Opens the inactive-channels recovery flow for a failed invite join so the account can make room for another channel."),
    ])
}

extension LoomTelegramLibraries {
    public static let channelAdmins = LoomLibrary(name: "channelAdmins", summary: "The administrators list of the group or channel that opened the screen (Peer Info > Administrators). App-shipped screens only.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: [\"ready\", \"group\", \"events\" (Recent Actions row shown, supergroups and channels), \"antispam\" (anti-spam switch shown), \"antispamOn\", \"canAdd\", \"canSign\", \"sign\", \"show\", \"editing\", \"title\"/\"enabled\"/\"hidden\" (the Edit bar button state; hidden unless the account owns the chat), \"admins\": [[\"id\", \"avatar\", \"title\", \"isOwner\", \"promotedBy\" (the promoter's display name, or nil), \"editable\"]]]. Updates when the chat, its admins or the local edit state change."),
        LoomFunction("toggleEditing", kind: .action, access: .app, summary: "Switches the list between normal and edit mode (delete buttons on admins the account may dismiss)."),
        LoomFunction("setSignatures", ["sign", "show"], kind: .action, access: .app, summary: "Sets the channel's Sign Messages and Show Authors' Profile switches locally; the change is saved when the screen closes."),
        LoomFunction("toggleAntispam", ["enabled"], kind: .action, access: .app, summary: "Turns aggressive anti-spam on or off for the group, with the progress modal."),
        LoomFunction("eventLog", kind: .action, access: .app, summary: "Pushes the chat's Recent Actions."),
        LoomFunction("add", kind: .action, access: .app, summary: "Picks a member and opens the admin rights editor for them."),
        LoomFunction("open", ["id"], kind: .action, access: .app, summary: "Opens the admin rights editor for the listed admin with this peer ID."),
        LoomFunction("remove", ["id"], kind: .action, access: .app, summary: "Dismisses the admin with this peer ID; shows the server's error if it refuses."),
    ])
}

extension LoomTelegramLibraries {
    public static let inviteEdit = LoomLibrary(name: "inviteEdit", summary: "The invite link editor (new or edit) of the group or channel that opened it.", functions: [
        LoomFunction("peer", kind: .source, access: .app, summary: "Source: [\"ready\": true, \"isPublic\": b] for the chat the link belongs to; isPublic is true while it has a public username (public chats can't request admin approval). Updates when the chat changes."),
        LoomFunction("maxFee", kind: .source, access: .app, summary: "Source: the most Stars a subscription link may charge per month (app configuration stars_subscription_amount_max, 2500 when missing)."),
        LoomFunction("usd", ["stars"], access: .app, summary: "The approximate monthly price of stars in US dollars as the fee row writes it: \"~$6.5/month\" for 500."),
        LoomFunction("number", ["n"], access: .app, summary: "n written short as legacy prettyNumber: 950 is \"950\", 1500 is \"1.5K\"."),
        LoomFunction("expiry", ["seconds"], access: .app, summary: "The moment seconds from now as a medium date and a short time in the system locale (\"Nov 24, 2026 at 5:00 PM\")."),
        LoomFunction("pickDate", ["event", "seconds"], kind: .action, access: .app, summary: "Shows the expiry date picker starting seconds from now (a week from now for 2147483647, never); the pick runs `on <event>(seconds)` with the chosen moment as seconds from now."),
        LoomFunction("pickCount", ["event", "count"], kind: .action, access: .app, summary: "Shows the number-of-users modal prefilled with count (empty for 2147483647, unlimited); Save runs `on <event>(n)` with the number, or nil when the field was left empty."),
    ])
}

extension LoomTelegramLibraries {
    public static let inviteDetails = LoomLibrary(name: "inviteDetails", summary: "Manages the invite link selected for this modal and lists the people who requested access or joined through it.", functions: [
        LoomFunction("data", kind: .source, access: .app, summary: "Publishes the selected invite and live importer pages. The record contains ready, link, revoked, permanent, expiresAt, usageLimit, usedCount, admin, adminIsBot, price, wholeStars, joinedCount, requestedCount, joined, requested, moreJoined and moreRequested. The administrator and importer rows carry id (packed peer ID as a string), title, avatar, date (Unix seconds) and viaFolder. Absent invite fields and an unknown administrator are nil."),
        LoomFunction("loadMore", ["kind"], kind: .action, access: .app, summary: "Requests the next page of people for the selected invite. Pass requested for join requests or joined for people who joined."),
        LoomFunction("copy", kind: .action, access: .app, summary: "Copies the full address of the selected invite to the system clipboard."),
        LoomFunction("share", kind: .action, access: .app, summary: "Opens Telegram's share picker with the selected invite address."),
        LoomFunction("showQR", kind: .action, access: .app, summary: "Shows the QR code for the selected invite, with the appearance for its group or channel."),
        LoomFunction("edit", kind: .action, access: .app, summary: "Opens the invite editor for the selected link and saves the resulting changes through the invite manager."),
        LoomFunction("revoke", ["event"], kind: .action, access: .app, summary: "Starts revoking the selected invite and shows progress while the request runs. Calls on <event>() after starting so the details modal can close. Ask for confirmation first."),
        LoomFunction("openProfile", ["peerId"], kind: .action, access: .app, summary: "Opens the Telegram profile of an importer. Pass the packed peer ID as a decimal string."),
        LoomFunction("dateTime", ["seconds"], access: .user, summary: "Formats Unix seconds as an absolute medium date and short time, using Telegram's language and the local time zone."),
        LoomFunction("monthlyRevenue", ["joined", "stars"], summary: "Formats the estimated monthly USD proceeds for joined subscribers each paying this many whole Stars, with a tilde and at most two fractional digits."),
    ])
}

extension LoomTelegramLibraries {
    public static let inviteQr = LoomLibrary(name: "inviteQr", summary: "Copies, saves or shares the QR code for the group or channel invite that opened this modal.", functions: [
        LoomFunction("copyLink", kind: .action, access: .app, summary: "Copies the full invite URL this modal was opened with to the Mac clipboard."),
        LoomFunction("copyImage", ["event"], kind: .action, access: .app, summary: "Copies the 768-point PNG QR artwork to the Mac clipboard as an image. Runs on <event>() when the clipboard accepts it."),
        LoomFunction("saveImage", kind: .action, access: .app, summary: "Opens the macOS save panel for the 768-point QR image with qr-code.png as the suggested filename."),
        LoomFunction("prepareShare", ["event"], kind: .action, access: .app, summary: "Prepares the 768-point PNG QR image for Telegram's share picker. Runs on <event>() when the file is ready. Finish the modal with ui.done(\"share\") to hand the prepared image and original invite URL to the picker."),
    ])
}

extension LoomTelegramLibraries {
    public static let twoStep = LoomLibrary(name: "twoStep", summary: "Two-Step Verification (the cloud password) of the current account. Every request replies into an `on <event>(…)` handler with outcome codes, never text, and is cancelled when the screen closes. Only app-shipped screens may call them.", sensitive: .security, functions: [
        LoomFunction("configuration", ["event"], kind: .action, access: .app, summary: "Replies to the event with a configuration record. When set is false, pendingEmail is nil or a record with pattern and optional codeLength. When set is true, the record carries hint, hasRecoveryEmail, hasSecureValues and optional resetAt in seconds since 1970."),
        LoomFunction("check", ["event"], kind: .action, access: .app, summary: "Checks the password in the twoStep.password secret field and retains it for subsequent requests on success. The success reply contains an empty error, email, hasSecureValues and optional pendingEmail with pattern and optional codeLength. Failure returns an invalidPassword, limitExceeded or generic error."),
        LoomFunction("confirmEmail", ["event", "code"], kind: .action, access: .app, summary: "Confirms the pending recovery email with the emailed code; replies `on <event>(error)`: \"\" when confirmed, else \"invalidEmail\", \"invalidCode\", \"expired\", \"flood\" or \"generic\"."),
        LoomFunction("disable", ["event"], kind: .action, access: .app, summary: "Turns the password off (the current password is the one twoStep.check kept) and forgets Telegram Passport settings; replies `on <event>(error)`: \"\" or \"generic\". Ask first with ui.confirm."),
        LoomFunction("abort", ["event"], kind: .action, access: .app, summary: "Cancels a password setup that still waits for its recovery email code; replies `on <event>(error)`: \"\" or \"generic\"."),
        LoomFunction("recoveryCode", ["event"], kind: .action, access: .app, summary: "Emails a code for resetting a forgotten password to the recovery email; replies `on <event>(error, pattern)`: error \"\" with the email pattern, or \"generic\"."),
        LoomFunction("recover", ["event", "code"], kind: .action, access: .app, summary: "Removes the forgotten password with the emailed recovery code; replies `on <event>(error)`: \"\" when done, else \"invalidCode\", \"expired\", \"limitExceeded\" or \"generic\"."),
        LoomFunction("reset", ["event", "progress"], kind: .action, access: .app, summary: "Asks the server to reset the forgotten password (a 7-day wait without a recovery email), behind the modal progress when progress is true; replies `on <event>(r)` with r [\"result\": \"done\", \"waiting\", \"declined\", \"limit\" or \"error\", \"at\": the reset or retry time (seconds since 1970, 0 when unknown), \"date\": at as a medium date and time, \"fullDate\": at as the app's full date]."),
        LoomFunction("declineReset", ["event"], kind: .action, access: .app, summary: "Cancels a pending password reset, then reads the state again behind the modal progress; replies `on <event>(configuration)` with the record twoStep.configuration gives."),
        LoomFunction("forgetNew", kind: .action, access: .app, summary: "Forgets the new password twoStep.holdPassword kept, when its stage opens again or the flow returns to the management screen."),
        LoomFunction("holdPassword", kind: .action, access: .app, summary: "Keeps the text of the secret field twoStep.value as the new password the flow is choosing."),
        LoomFunction("matchPassword", ["event"], kind: .action, access: .app, summary: "Compares the text of the secret field twoStep.value with the password twoStep.holdPassword kept; replies `on <event>(same)` with true when they are equal."),
        LoomFunction("setPassword", ["event", "usesCurrent", "hint", "email"], kind: .action, access: .app, summary: "Sets the retained new password with the supplied hint and recovery email. usesCurrent selects the retained current password. Success returns an empty error and a result of password or none. A password result includes the optional pendingEmail record. Failure returns an invalidEmail or generic error."),
        LoomFunction("setEmail", ["event", "email"], kind: .action, access: .app, summary: "Sets the recovery email (the current password is the one twoStep.check kept); replies `on <event>(r)` as setPassword does."),
        LoomFunction("show", ["screen", "state", "root", "animated", "title", "analytics"], optional: 2, kind: .action, access: .app, summary: "Opens a screen of this Two-Step Verification flow (\"settings.twostep\", \"settings.twostep.entry\" or \"settings.twostep.reset\") with this state through the navigation of whoever opened the flow: root true first goes back to where the flow started (as that caller decides), animated false inserts it without the push animation. title (text) and analytics (an analytics screen id) replace the screen's own."),
    ])
}

extension LoomTelegramLibraries {
    public static let factCheck = LoomLibrary(name: "factCheck", summary: "Edit the official fact check of the message the screen was opened for (a per-screen library: FactCheckLoomLibrary.make(context:messageId:)).", functions: [
        LoomFunction("save", ["text", "entities"], kind: .action, access: .app, summary: "Sends the updated fact check: the new nonempty text with the entities a RichInputRow reports (records with type, offset and length), plus detected hashtags, as the legacy editor sent messageTextEntities()."),
        LoomFunction("remove", kind: .action, access: .app, summary: "Deletes the message's fact check. Use this when the editor clears an existing fact check and submits it."),
    ])
}

extension LoomTelegramLibraries {
    public static let location = LoomLibrary(name: "location", summary: "Live locations shared in Telegram messages.", functions: [
        LoomFunction("livePreview", ["message"], kind: .source, access: .app, summary: "Watches the message identified by its peer, namespace and message ID joined with underscores. Emits the current coordinate (latitude and longitude, or nil when no map is available) and the revision of its author pin. An empty message key leaves the original preview unchanged."),
    ])
}

extension LoomTelegramLibraries {
    public static let password = LoomLibrary(name: "password", summary: "Checks an account password for the operation that opened the password prompt.", sensitive: .security, functions: [
        LoomFunction("check", ["event", "attempt"], kind: .source, access: .app, summary: "An attempt number above 0 starts the check supplied by the caller on the password in the screen's secret field (secretField input.password, which never passes through the document) and shows progress if it takes more than one second. Replies to on event(id, result, message) with success, wrong, generic, custom (with the caller's message), or cancelled. Pass nil while idle. Changing the attempt or closing the screen cancels the old subscription."),
    ])
}

extension LoomTelegramLibraries {
    public static let forum = LoomLibrary(name: "forum", summary: "Forum topics of a group: creating and editing a topic. Every request replies into an `on <event>(…)` handler. App-shipped screens only.", functions: [
        LoomFunction("editor", ["peer", "general"], kind: .source, access: .app, summary: "Source: the topic editor of the forum group peer (its id as a string) as a record: ready (false until the topic icon picker has loaded, as the legacy editor waited for it; true at once when general is true, since the General topic has no picker) and canManage (true while the account may manage topics there, which the General topic's Show switch needs). The picker it loads is the view Media(\"forumTopic:picker:<spec>\") shows."),
        LoomFunction("create", ["event", "peer", "title", "icon"], kind: .action, access: .app, summary: "Creates a topic named title in the forum group peer with a random colour and the custom emoji icon (its file id as a string, \"\" for the default letter icon), behind the modal progress; replies `on <event>(threadId, error)`: the new topic's id as a string and error \"\", or threadId \"\" and the error's name."),
        LoomFunction("save", ["event", "peer", "threadId", "title", "icon", "hidden"], kind: .action, access: .app, summary: "Saves the edited topic threadId of the forum group peer behind the modal progress: renames it to title with the icon (a custom emoji file id as a string, \"\" for the default letter icon) unless title is nil, then hides it (hidden true) or shows it unless hidden is nil; replies `on <event>(error)`: \"\" when done, else the error's name."),
        LoomFunction("open", ["peer", "threadId"], kind: .action, access: .app, summary: "Opens the topic threadId of the forum group peer, as the chat list does."),
        LoomFunction("premiumAlert", kind: .action, access: .app, summary: "Shows the notice that the picked custom emoji needs Telegram Premium; its link opens the Premium page for custom emoji."),
    ])
}

extension LoomTelegramLibraries {
    public static let report = LoomLibrary(name: "report", summary: "Reporting a chat or a message. App-shipped screens only.", functions: [
        LoomFunction("select", ["reason"], kind: .action, access: .app, summary: "Report reason picker only: hands the chosen reason (\"spam\", \"fake\", \"violence\", \"porno\", \"childAbuse\", \"copyright\", \"personalDetails\", \"illegalDrugs\") to whoever opened the picker; \"custom\" first opens the report details modal, which hands the reason on with its comment."),
        LoomFunction("request", ["option"], kind: .source, access: .app, summary: "Submits a server-provided option from the report page to the caller that opened the flow. Pass nil while idle. The response has received set to false when the signal emits no reply. Otherwise received is true and page is the returned list or comment page, or nil if the caller returned no next page. Cancel the request by clearing the option or leaving the page."),
        LoomFunction("openPage", ["page"], kind: .action, access: .app, summary: "Pushes the next option list or comment form returned by report.request into the current reporting modal. Back restores the previous report page."),
    ])
}

extension LoomTelegramLibraries {
    public static let shippingInfo = LoomLibrary(name: "shippingInfo", summary: "The shipping and contact information form for the current checkout.", sensitive: .money, functions: [
        LoomFunction("countries", kind: .source, access: .app, summary: "Source: the bundled shipping countries in the order of the legacy checkout picker. Each record has id (the ISO country code) and title (the country name)."),
        LoomFunction("pickCountry", ["event", "title", "selected", "countries"], kind: .action, access: .app, summary: "Presents the searchable country selector over the shipping form. Countries have id and title fields. Choosing a country replies to event with its ISO id."),
        LoomFunction("focus", ["id"], kind: .action, access: .app, summary: "Reveals and focuses the shipping form input with this row id when the modal opens."),
        LoomFunction("validate", ["request"], kind: .source, access: .app, summary: "Source: validates shipping and contact information for the invoice. Pass nil when idle, or a record with id (a new integer for each submission), saveInfo, and info (address1, address2, city, region, country, postcode, name, email, phone). Nil address1 means no shipping address, and nil contact fields were not requested. A response contains id and status: success, cancelled (also when validation ends without a result), shippingNotAvailable, stateInvalid, postcodeInvalid, cityInvalid, nameInvalid, emailInvalid, phoneInvalid, or generic. On success return the id with ui.done to deliver the validated information to checkout. Clearing the request cancels validation."),
    ])
}

extension LoomTelegramLibraries {
    public static let newTheme = LoomLibrary(name: "newTheme", summary: "Creates a cloud theme from the palette (colors and wallpaper) the New Theme form was opened with.", functions: [
        LoomFunction("suggestedName", kind: .source, access: .app, summary: "Source: a suggested theme name based on the accent color of the form's opening palette."),
        LoomFunction("create", ["name", "attempt"], kind: .source, access: .app, summary: "Source: idle for an empty name. Otherwise uploads the opening palette and a preview under that name, shows progress, and records the new cloud theme in Appearance. Emits created, failed, or cancelled. Increase attempt for each retry, even if the name is unchanged. Clearing the name or dismissing the form cancels an unfinished upload."),
        LoomFunction("export", ["name"], kind: .action, access: .app, summary: "Offers to save the form's opening palette as a .palette file with this theme name, and reveals the saved file in Finder. Call after creation succeeds."),
    ])
}

extension LoomTelegramLibraries {
    public static let avatarConstructor = LoomLibrary(name: "avatarConstructor", summary: "Builds a profile photo from an emoji, a sticker or up to two symbols over a gradient or a patterned background, for the avatar constructor that opened this library.", functions: [
        LoomFunction("state", ["emojiText"], kind: .source, access: .app, summary: "Publishes ready, a publication number, peer letters, keys for the first emoji and the first matching the requested text, the available saved, recent and installed sticker keys, gradients (id and colors), and pattern wallpaper files in server order (key and colorCount). The resource ids append -d for day or -n for night. The preview takes bg, file, text, zoom, x and y in steps and reports drag offsets. The emoji and sticker pickers report pick or premium with a file key and an optional premium preview."),
        LoomFunction("retainForegrounds", ["publication", "emojiSource", "stickerSource"], kind: .action, access: .app, summary: "Retains the native files for preview and export for this publication. Pass the emoji source (matching or first) and sticker source (saved, recent or installed). Missing files are ignored."),
        LoomFunction("set", ["file", "color", "text", "zoom", "x", "y"], kind: .action, access: .app, summary: "Hands the finished avatar to the opener: the sticker or emoji with that file key (or, with an empty key, the text in white), over the gradient or pattern with that color id, at zoom 0 to 1 and the x and y offset. Close the screen afterwards."),
        LoomFunction("premiumBoarding", kind: .action, access: .app, summary: "Opens Telegram Premium's introduction at premium stickers, as the premium sticker preview's button does."),
    ])
}

extension LoomTelegramLibraries {
    public static let themePreview = LoomLibrary(name: "themePreview", summary: "Previews a local or cloud theme before setting it as the account's appearance.", functions: [
        LoomFunction("load", kind: .source, access: .app, summary: "Loads the theme that opened this preview, including its wallpaper. Returns status (loading, ready or failed), bubbles and list (image names for the sample conversation in each chat mode), slug (empty for a local theme), and glass (whether the checkbox uses liquid glass). Dismissing the preview cancels unfinished downloads."),
        LoomFunction("apply", ["bubbled"], kind: .action, access: .app, summary: "After load reports ready, saves the previewed palette, wallpaper and associated cloud theme to Appearance, using bubbles when bubbled is true and list mode otherwise."),
        LoomFunction("share", ["slug"], kind: .action, access: .app, summary: "Opens Telegram's share sheet for the cloud theme's addtheme link. Pass the nonempty slug from load. The preview stays open."),
    ])
}

extension LoomTelegramLibraries {
    public static let agentProvider = LoomLibrary(name: "agentProvider", summary: "Connects an AI provider using an API key entered from a Telegram agent bot's profile.", functions: [
        LoomFunction("providers", ["reload"], kind: .source, access: .app, summary: "Source: the AI providers the agent bot whose profile opened the screen can still connect, in server order. Returns status (loading, failed or ready) and items, each with id, name, vendor, keyUrl and icon. Increase reload to try again after a failure."),
        LoomFunction("connect", ["providerId", "key", "attempt"], kind: .source, access: .app, summary: "Source: submits the API key for a provider from this screen's catalog. An empty key leaves it idle and cancels any running subscription. Returns the attempt number, status (connected, invalidKey, unavailable or failed) and the provider name on success."),
        LoomFunction("connected", ["title", "text", "button"], kind: .action, access: .app, summary: "After the screen closes, shows the timed notice for a connected provider (title, text, one button); its button starts the agent bot, as the opener's start callback does."),
    ])
}

extension LoomTelegramLibraries {
    public static let starPurchase = LoomLibrary(name: "starPurchase", summary: "The invoice and live balance for the Stars purchase sheet that opened this library.", sensitive: .money, functions: [
        LoomFunction("checkout", kind: .source, access: .app, summary: "Publishes nil while loading, an unavailable flag on setup failure, or the ready invoice: purchase kind, merchant and item names, price in Stars, live balance and display balance, artwork and avatar image keys, and the numbers of locked photos and videos."),
        LoomFunction("inline", ["text", "icon"], access: .public, summary: "Turns the icon placeholder in an already localized Stars purchase string into text spans. Pass balance for the animated star or pay for the star in the payment button."),
        LoomFunction("topUp", ["event"], kind: .action, access: .app, summary: "Opens the account's Stars top-up sheet for the missing balance on this invoice. Calls the named event when the top-up sheet closes so the user can pay or open it again."),
        LoomFunction("pay", ["event"], kind: .action, access: .app, summary: "Submits the invoice once if the current balance covers the price. Calls the named event with a paid record containing optional receipt and destination IDs, a failed record containing an error key or server text, or an idle record when no request started. A submitted payment settles even if the sheet is dismissed."),
        LoomFunction("dismiss", kind: .action, access: .app, summary: "Stops loading the purchase sheet. Any payment already submitted stays active and still reports its outcome."),
        LoomFunction("celebrate", kind: .action, access: .app, summary: "Plays the Stars confetti in the purchase window after unlocking media or subscribing to a channel."),
    ])
}

extension LoomTelegramLibraries {
    public static let starReactions = LoomLibrary(name: "starReactions", summary: "Paid Stars for the message or live stream that opened this sheet.", sensitive: .money, functions: [
        LoomFunction("details", kind: .source, access: .app, summary: "Watches the target message, or reads the live stream's opening snapshot. Publishes ready, targetTitle (nil for a missing peer), anonymous (saved privacy), own (the account peer), and leaders in source order with peer, mine, amount and anonymous. A peer record contains its packed decimal id, full title, compact name and avatar image name."),
        LoomFunction("balance", kind: .source, access: .app, summary: "Refreshes and watches the current account's available whole Stars. Publishes zero when the account has no balance."),
        LoomFunction("identities", kind: .source, access: .app, summary: "Returns the visible public channels that the current account can send Stars as. Each record has a packed decimal id, title, compact name and avatar image name."),
        LoomFunction("sliderPosition", ["amount", "limit"], access: .public, summary: "Maps a whole Star amount to its integer position on the paid reaction slider. The slider spaces the threshold amounts evenly between one Star and limit."),
        LoomFunction("amountAt", ["position", "limit"], access: .public, summary: "Converts an integer position on the paid reaction slider to a whole Star amount between one Star and limit."),
        LoomFunction("shortCount", ["amount"], access: .public, summary: "Formats Stars in the leaderboard's compact style, using the local decimal separator and a suffix for thousands or millions."),
        LoomFunction("badgeText", ["text"], access: .public, summary: "Shapes the amount label in the current avatar font and returns its measured width, height and hosted text spans."),
        LoomFunction("haptic", kind: .action, access: .user, summary: "Plays the system level-change feedback when the paid reaction slider reaches the account's balance."),
        LoomFunction("updatePrivacy", ["identity"], kind: .action, access: .app, summary: "Saves the visibility of the current account's existing paid reaction on this message. Pass nil for anonymous or a packed decimal peer id for the visible account or channel."),
        LoomFunction("topUp", ["amount"], kind: .action, access: .app, summary: "Opens the Stars top-up sheet for the total Stars needed to support this message or stream. The reaction sheet stays open."),
        LoomFunction("send", ["amount", "identity", "origin"], kind: .action, access: .app, summary: "Sends the whole Star amount to this sheet's message or live stream. Pass nil for an anonymous message reaction or a packed decimal peer id for the visible sender. Origin is the slider knob element id used for the send animation."),
        LoomFunction("openSender", ["peerId"], kind: .action, access: .app, summary: "Opens the profile of a visible sender in the paid reaction leaderboard. Pass the packed decimal peer id."),
    ])
}

extension LoomTelegramLibraries {
    public static let stars = LoomLibrary(name: "stars", summary: "Stars subscriptions, gift auctions, and examples of Telegram Mini Apps that accept Stars.", functions: [
        LoomFunction("auctionInfo", kind: .source, access: .app, summary: "Source (gift auction info modal only): the auction it was opened for. Returns roundSize, the number of gifts per drop or nil when the gift omits it, and sticker, an image key for Media that plays the gift's sticker."),
        LoomFunction("recommendedApps", kind: .source, access: .app, summary: "Watches the current account's recommended Mini Apps. Returns a list of bot peer IDs as strings in recommendation order, or an empty list when no recommendations are cached. Pass the IDs to peers.get to load the rows."),
        LoomFunction("openRecommendedApp", ["id"], kind: .action, access: .app, summary: "Opens the main Telegram Mini App of the bot identified by id from the examples list, using Telegram's in-app browser. The examples modal stays open."),
        LoomFunction("subscription", kind: .source, access: .app, summary: "Source: the Stars subscription selected for this screen, with peerTitle, bot, the avatar image name (for the details table), optional product title, amount text, date and renewDate timestamps, status (active, cancelled or expired), refulfil (membership must be restored) and hasInvite (an invite is available for renewal)."),
        LoomFunction("subscriptionDate", ["seconds", "medium"], access: .app, summary: "Formats a Stars subscription timestamp in Telegram's language and local time zone. With medium true, uses the relative date and time for the cancellation notice. With false, uses the full date for the details table."),
        LoomFunction("subscriptionTable", ["rows", "width"], access: .app, summary: "Measures a Stars subscription's details table at the given modal width. Rows carry id, label and value. Returns the shared shaded column width and the rows with their heights, reserving space for the avatar on id peer."),
        LoomFunction("openSubscriptionChat", kind: .action, access: .app, summary: "Opens the bot or channel chat for this screen's Stars subscription."),
        LoomFunction("setSubscriptionCancelled", ["cancelled"], kind: .action, access: .app, sensitive: .money, summary: "Stops automatic renewal of this screen's Stars subscription when cancelled is true, or re-enables it when false."),
        LoomFunction("fulfilSubscription", kind: .action, access: .app, summary: "Requests restoring membership using the existing Stars subscription for this screen."),
        LoomFunction("renewSubscription", kind: .action, access: .app, summary: "Renews this screen's expired Stars subscription through Telegram's invite flow. After the invite opens its destination, opens the subscription's chat and closes the modals of the window that showed this screen. Works after the screen has closed; close the screen with ui.done right after calling it."),
        LoomFunction("promoAppSpans", ["markdown"], summary: "Turns the localized Mini App description of the Stars promo into Text(spans:) runs: the prose keeps the Text's weight and each [link](target) becomes a regular-weight span with its link target."),
        LoomFunction("openAppExamples", kind: .action, access: .app, summary: "Opens the examples of Telegram Mini Apps that accept Stars in a modal over the current screen."),
    ])
}

extension LoomTelegramLibraries {
    public static let walletDetails = LoomLibrary(name: "walletDetails", summary: "Measuring for the wallet details table (prelude WalletDetailsTable) of the transaction and collectible sheets.", functions: [
        LoomFunction("table", ["rows", "width", "receipt"], summary: "Measures a wallet details table at the card width as legacy WalletDetailsTableRowItem does. Rows are records: id, label, value, address (true for a TON address, drawn as a monospaced grid of four groups per line), icon (an image name or empty), secondary (grey text after the value), badge (a tinted pill after the value; badgeColor is the colour token), action (a small accent pill such as Send or ?), loading (a placeholder instead of the value) and tap (the row is clickable). receipt true uses the gift receipt paddings. Returns column (the shared label column width) and rows: each input record plus height, valueMax, showAction (false when an address needs more than three lines), spans (address grid), and the maximum widths and vertical offsets of the icon, badge, secondary text and action pill (iconY, badgeY, badgeMax, secondaryY, secondaryMax, actionY, actionMax, actionWidth, placeholderY)."),
        LoomFunction("scramble", ["spans", "tick", "reveal"], summary: "The wallet intro's address scramble (legacy WalletAddressReveal) over an address grid's spans (walletDetails.table rows' spans): characters not yet revealed are replaced by a letter or digit picked from their place and tick, at 35 % of their colour; spaces and line breaks stay. reveal is the sweep progress (characters with place / (count - 1) at or below it are settled; -1 scrambles all). Returns the new spans."),
        LoomFunction("scrambleIntro", ["ms", "pace"], summary: "The wallet intro's address scramble clock (legacy WalletAddressReveal) at ms milliseconds after the reveal began, for the roll duration factor pace (walletIntro.state's pace): a record with phase (\"reveal\" while the addresses scramble and settle, \"\" once they are settled), tick (the scramble step, one per 140 ms of the sped-up clock) and reveal (the sweep progress, -1 while every character scrambles). Feed it ms from time.frame and pass the record as WalletDetailsTable(intro:)."),
        LoomFunction("hero", ["fields", "width"], summary: "Lays out the collectible hero (prelude WalletCollectibleHero) as legacy WalletCollectibleHeroRowItem at the modal width. fields: gift (a gift on its backdrop), pill (the status as a pill), glass (the pill on dark glass), close (leave 56 pt for the header buttons above a non-gift), multiline (the status may wrap), name (\"Title #123\"), subtitle, subtitleTap (the subtitle opens the collection, with a chevron) and description (non-gifts). Returns the record WalletCollectibleHero reads: side, mediaY, centerY, title (spans, the #number tail dimmed and 15 pt from #1000 on a gift), titleY, textWidth, subtitle with its y, height, size, weight and colour, description and its y, and the total height."),
    ])
}

extension LoomTelegramLibraries {
    public static let walletAmount = LoomLibrary(name: "walletAmount", summary: "Measuring for the transaction amount hero (prelude WalletAmountHero) of the wallet transaction sheet.", functions: [
        LoomFunction("hero", ["fields", "width", "labels"], summary: "Lays out the amount hero as legacy WalletTransactionAmountRowItem at the row width. fields: amount (the amount in the currency's smallest units, as a decimal string; the sign is ignored), direction (incoming, outgoing or unknown), currency (ton or usdt), fiat (the fiat text or empty), pending, failed and showsHero (false hides the diamond or USDT image, as on a gift receipt). labels: the GRAM, USDT, Processing and Failed texts (l10n keys Wallet.TransactionAmountRowItem.Gram, .Usdt, .Processing and .Failed). Returns hero (diamond, usdt or empty), pending, amount (spans: the 48/32 pt SF Rounded bold amount with the currency, shrunk to fit width - 60 down to 22/15 pt), amountFontSize (the fitted integral size used for the line metrics), amountMax, amountY, fiat (\"—\" while pending without a fiat text), fiatY, status and statusColor (the processing or failed text after a dot), height, date, spokenDuration and seenCount (VoiceOver)."),
    ])
}

extension LoomTelegramLibraries {
    public static let walletIntro = LoomLibrary(name: "walletIntro", summary: "The open intro of this wallet transaction sheet (legacy WalletOpenIntro): the amount roll and the address scramble, timed to the end of the sheet's presentation.", functions: [
        LoomFunction("begin", kind: .action, access: .app, summary: "Starts the transaction opening animation from the modal’s presentation."),
        LoomFunction("state", kind: .source, access: .user, summary: "Source: the intro as a record: phase (\"pending\" until the sheet's presentation timing is known, \"roll\" once the start is set, \"reveal\" from the start until the sheet closes, \"\" when there is no intro), at (the absolute start, CACurrentMediaTime; 0 without an intro), pace (the roll duration factor, 1 at full length). Feed it to WalletAmountHero(intro:); WalletDetailsTable(intro:) takes walletDetails.scrambleIntro(ms, pace) from a time.frame clock while phase is \"reveal\"."),
    ])
}

extension LoomTelegramLibraries {
    public static let walletHero = LoomLibrary(name: "walletHero", summary: "The collectible shown by this wallet sheet (transaction or collectible details): its gift artwork and media.", functions: [
        LoomFunction("artwork", kind: .source, access: .user, summary: "Source: the collectible's artwork as a record: rev (changes with every update), styled (the gift backdrop colours are known), art (the still model image name or empty), model (the animated model exists, shown by Media(\"walletHero.model\")), tint, actionTint and pill (colours: the backdrop edge, centre and the status pill fill; the wallet accent until styled), photo (the NFT image name or empty) and lottie (the NFT animation exists, shown by Media(\"walletHero.lottie\")). The backdrop image is walletHero:backdrop:<rev>:<centerY>."),
        LoomFunction("replay", kind: .action, access: .user, summary: "Plays the gift model's animation again (a click on the model)."),
    ])
}

extension LoomTelegramLibraries {
    public static let walletAuthorize = LoomLibrary(name: "walletAuthorize", summary: "The wallet passcode prompt that opened this modal: checks the Telegram passcode or Touch ID before a wallet operation runs. App-shipped screens only.", sensitive: .money, functions: [
        LoomFunction("verify", ["event"], kind: .action, access: .app, summary: "Checks the text of the screen's secret passcode field (secretField walletAuthorize.passcode) against the Telegram passcode in the background, then runs on <event>(status, seconds). The passcode never passes through the document. status is authorized (the wallet operation may run), invalidCode, cooldown (too many attempts: seconds is how long to wait before the next try), unavailable (the check itself failed), cancelled or empty (the secret field holds no text: nothing was checked); seconds is 0 except for cooldown."),
        LoomFunction("clear", kind: .action, access: .app, summary: "Empties the secret passcode field (secretField walletAuthorize.passcode)."),
        LoomFunction("biometrics", ["event"], kind: .action, access: .app, summary: "Asks for Touch ID, then runs on <event>(status, seconds) with the statuses of verify (a refused or failed Touch ID is cancelled). Does nothing when the prompt doesn't offer Touch ID."),
        LoomFunction("whenActive", ["event"], kind: .action, access: .app, summary: "Runs on <event>() once, as soon as this screen is in its window, that window is the key window and the app is active: at once when it already is, otherwise when the window becomes key or the app becomes active. For asking Touch ID only while the prompt is in front of the user."),
    ])
}

extension LoomTelegramLibraries {
    public static let walletRecipient = LoomLibrary(name: "walletRecipient", summary: "The wallet recipient picker that opened this modal: typed address or TON domain resolution, recent and searched people with a wallet, and the send page it pushes.", sensitive: .money, functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Provides the address being looked up, resolving, resolveFailed, searchingLocal, searchingRemote, resolvingPeerId and the recent, local and remote peer lists. Peers carry id, title, avatar, optional username and wallet address. A resolved recipient carries address, optional displayName and optional owner peer."),
        LoomFunction("update", ["query"], kind: .action, access: .app, summary: "Starts resolving and searching for the trimmed query; an unchanged query does nothing."),
        LoomFunction("parseLink", ["text"], access: .app, summary: "Parses a TON link into its input-safe address, optional amount and optional comment."),
        LoomFunction("lines", ["text"], access: .app, summary: "Splits field text at Foundation newline separators, preserving empty lines."),
        LoomFunction("querySyntax", ["query"], access: .app, summary: "Returns the optional signed integer workchain before the first colon and whether any Unicode scalar belongs to the system whitespace and newline character set."),
        LoomFunction("transferAddress", ["text"], access: .app, summary: "Returns the wallet engine's normalized mainnet address, or nil when it cannot be parsed."),
        LoomFunction("depositAddress", access: .app, summary: "Reads the current wallet address when the menu is opened. Returns nil until the wallet is ready."),
        LoomFunction("select", ["id"], kind: .action, access: .app, summary: "Opens the send page for the matching recipient with this peer id (a collectible first looks up the peer's address, showing resolving on its row)."),
        LoomFunction("open", ["amount", "comment"], kind: .action, access: .app, summary: "Opens the resolved recipient: pushes the send page with amount and comment from a pasted link, or previews the collectible transfer."),
        LoomFunction("submit", kind: .action, access: .app, summary: "Submits the pushed send page when it is on top; otherwise replies continue."),
        LoomFunction("close", kind: .action, access: .app, summary: "Asks the pushed send page to confirm discarding a transfer when it is on top, then replies dismiss."),
        LoomFunction("deposit", kind: .action, access: .app, summary: "Opens the wallet's Receive modal."),
        LoomFunction("moveToGifts", kind: .action, access: .app, summary: "Starts moving the gift collectible to My Gifts."),
    ])
}

extension LoomTelegramLibraries {
    public static let giftTransfer = LoomLibrary(name: "giftTransfer", summary: "Recipient selection for the collectible gift that opened this modal.", sensitive: .money, functions: [
        LoomFunction("recipients", kind: .source, access: .app, summary: "Watches eligible, visible contacts, today's birthdays and up to 15 recent users. Returns ready, frequent peers in recent order and contacts in localized name order. Peers carry id, title, uppercase alphabetic initial (empty for other names), birthday and frequent membership, address, presence or nil, accent and avatar."),
        LoomFunction("search", ["query"], kind: .source, access: .app, summary: "For a nonempty query, searches local peers immediately and starts remote search after 400 ms. Returns query, complete (remote search finished) and peers in local-first order, excluding duplicates, hidden peers and peers unable to receive gifts. Changing the query cancels the previous search."),
        LoomFunction("destination", kind: .source, access: .app, summary: "Returns nil when the gift cannot be exported, otherwise {title, icon, unlockAt} for the blockchain destination. unlockAt is the Unix timestamp when the gift can be exported."),
        LoomFunction("openDestination", kind: .action, access: .app, summary: "Starts the blockchain export or wallet move flow for the gift that opened this modal. The recipient picker stays open."),
        LoomFunction("select", ["id"], kind: .action, access: .app, summary: "Pushes the stars.gift.transfer.confirm page for the selected peer id. Sends recipientUnavailable if that peer no longer qualifies, or transferAccepted when the caller accepts the transfer and asks the picker to close."),
    ])
}

extension LoomTelegramLibraries {
    public static let permissions = LoomLibrary(name: "permissions", summary: "Default member permissions of the group or supergroup that opened the screen: the rights, slow mode, paid messages, booster exemption, removed users and per-member exceptions.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: {ready, kind (channel for supergroups, group for basic groups), permissions (id perm.<flag>, kind, selected (members may do it), enabled (false for rights public groups can't change), reveal (the media row with sub-rights), count (allowed/total media sub-rights)), mediaSub (id, kind, selected), gigagroup, canConvert, maxMembers, paidAvailable, price (Stars per message or nil), maxStars, commission, slowMode (seconds), boosters (boosts to bypass restrictions or nil), boostsVisible, kicked (removed users count or \"\"), exceptions (id, title, avatar, restrictions (ordered kinds of rights the member lacks), removing)}."),
        LoomFunction("toggle", ["id"], kind: .action, access: .app, summary: "Flips the permission perm.<flag> (with its dependent rights and media sub-rights) and saves the default rights."),
        LoomFunction("setSlowMode", ["seconds"], kind: .action, access: .app, summary: "Sets slow mode; a basic group is upgraded to a supergroup first and the screen is replaced by the supergroup's chat and permissions."),
        LoomFunction("setBoosters", ["boosts"], kind: .action, access: .app, summary: "Sets how many boosts let a member bypass the restrictions; nil turns the exemption off."),
        LoomFunction("setPrice", ["stars"], kind: .action, access: .app, summary: "Saves the Stars price per message 2 seconds after the last change; nil turns paid messages off."),
        LoomFunction("usd", ["stars"], access: .app, summary: "The group's share of a message price in dollars, formatted."),
        LoomFunction("openKicked", kind: .action, access: .app, summary: "Pushes the removed users list."),
        LoomFunction("convert", kind: .action, access: .app, summary: "Opens the broadcast group conversion."),
        LoomFunction("openException", ["id"], kind: .action, access: .app, summary: "Opens the member restriction editor for the exception with this decimal-string peer id."),
        LoomFunction("addException", kind: .action, access: .app, summary: "Picks a member (admins the account can't demote are refused) and opens the restriction editor for them."),
    ])
}

extension LoomTelegramLibraries {
    public static let members = LoomLibrary(name: "members", summary: "Members (or subscribers) of the group or channel that opened the screen: contacts first, the rest by recency, the hide-members switch, adding, removing, member tags, profiles and search.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: {ready (false until both lists load), isChannel, canAdd (the account may invite), hideMembers (nil when the switch isn't offered, else whether members are hidden), contacts, others}. Rows: id (decimal string), title, avatar, optional formatted presence, isBot, role (owner, admin or member), rank (custom tag or nil), labelColor (premium for the owner, green for admins, \"\" for a plain tag), removable, editTag (the account may edit this member's tag) and removing."),
        LoomFunction("loadMore", kind: .action, access: .app, summary: "Loads the next page of recent members."),
        LoomFunction("toggleHideMembers", ["hidden"], kind: .action, access: .app, summary: "Hides or shows the member list of the group to its members."),
        LoomFunction("remove", ["id"], kind: .action, access: .app, summary: "Removes the member with this decimal-string peer id; the row shows removing until the server answers."),
        LoomFunction("openInfo", ["id"], kind: .action, access: .app, summary: "Pushes the profile of the listed member with this decimal-string peer id."),
        LoomFunction("editTag", ["id"], kind: .action, access: .app, summary: "Opens the member editor (tag) for the listed member with this decimal-string peer id as a modal."),
        LoomFunction("add", kind: .action, access: .app, summary: "Picks contacts to add, adds them behind a progress modal and explains failures (privacy-limited invite, a bot that needs admin rights)."),
        LoomFunction("search", kind: .action, access: .app, summary: "Opens the member search modal; its context menu offers edit tag, open info and remove, and picking a member pushes their profile."),
    ])
}

extension LoomTelegramLibraries {
    public static let blocklist = LoomLibrary(name: "blocklist", summary: "Removed (banned) users of the group, channel or community that opened the screen: the list, unbanning, returning to the group, banning a member and opening a profile.", functions: [
        LoomFunction("state", ["query"], kind: .source, access: .app, summary: "Source for the banned list, or for restricted and banned users matching query when it is not empty: {ready, channel (false while the chat is not a channel or group), loading (no list yet), canBan, isGroup, isChannel, isCommunity, peers}. Each peer has id (decimal string), title, avatar, status (restrictedBy and blocked, botAccess, formatted presence, or nil), editable (false for the creator) and removing (an unban or return is in progress). Restarts with the query."),
        LoomFunction("loadMore", kind: .action, access: .app, summary: "Loads the next page of the current list."),
        LoomFunction("unban", ["id"], kind: .action, access: .app, summary: "Lifts the ban of the user with this decimal-string peer id behind a progress modal; the row shows removing until it finishes."),
        LoomFunction("returnToGroup", ["id"], kind: .action, access: .app, summary: "Adds the removed user with this decimal-string peer id back to the group behind a progress modal."),
        LoomFunction("add", kind: .action, access: .app, summary: "Picks one member to remove from the chat (an admin the account can't demote is refused with an alert) and bans them."),
        LoomFunction("openInfo", ["id"], kind: .action, access: .app, summary: "Pushes the profile of the user with this decimal-string peer id."),
    ])
}

extension LoomTelegramLibraries {
    public static let secretChatKey = LoomLibrary(name: "secretChatKey", summary: "The encryption key of the secret chat that opened the screen.", sensitive: .secrets, functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: {ready: false} until the secret chat has a key fingerprint, then {ready: true, image (the identicon image name), hex (four lines of hex: SHA-1 then SHA-256 halves), title (the other participant's short name)}. Updates when the key changes."),
    ])
}

extension LoomTelegramLibraries {
    public static let diceStake = LoomLibrary(name: "diceStake", summary: "The TON stake modal of the dice emoji game for the chat that opened it: game returns, stake limits, the TON balance and sending the staked dice.", sensitive: .money, functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: {balance (nanotons or nil), balanceLabel, rolls (7 records id, side 1-6, jackpot, text like x1.3), presets (rows of 3 as {id, items: [{label}]}), minStake, maxStake (nanotons or nil), minLabel, maxLabel (TON amounts formatted for the field)}. Updates with the TON balance and the game configuration."),
        LoomFunction("previousStake", kind: .source, access: .app, summary: "Source: the stake of the previous game, formatted for the field, each time the game configuration arrives; nothing while the game is unavailable."),
        LoomFunction("sticker", kind: .source, access: .app, summary: "Source: the image name of a random animated dice face, changing every 6 seconds; nothing until the dice stickers load (show the bundled dice animation meanwhile)."),
        LoomFunction("parse", ["text"], access: .app, summary: "The stake typed in TON as nanotons, or nil for an empty, zero or invalid entry."),
        LoomFunction("usd", ["text"], access: .app, summary: "The typed TON stake in dollars at the app's TON rate, as ~$1.23."),
        LoomFunction("streakSpans", ["text"], access: .app, summary: "Text spans of a localized string with the 🤡 placeholder replaced by the six-dot dice image."),
        LoomFunction("topUp", ["missing"], kind: .action, access: .app, summary: "Opens Add TON balance for the missing nanotons."),
        LoomFunction("send", ["amount"], kind: .action, access: .app, summary: "Sends the dice emoji with this stake in nanotons (nil: no stake) to the chat that opened the modal. Close the modal with ui.done() after it."),
    ])
}

extension LoomTelegramLibraries {
    public static let viewOnce = LoomLibrary(name: "viewOnce", summary: "The view-once voice or round video message the full-screen viewer plays: its message, playback and the dust effect on close.", functions: [
        LoomFunction("exists", kind: .source, access: .app, summary: "Source: true while the message exists, false once it is deleted."),
        LoomFunction("consume", kind: .action, access: .app, summary: "Marks the message content as consumed, unless lockdown mode blocks the file."),
        LoomFunction("stop", kind: .action, access: .app, summary: "Stops playback; the viewOnce Media then reports finished."),
        LoomFunction("dust", kind: .action, access: .app, summary: "Disintegrates the playing media view with the dust effect (skipped in lite mode). Call it right before ui.done()."),
    ])
}

extension LoomTelegramLibraries {
    public static let storyStarMessage = LoomLibrary(name: "storyStarMessage", summary: "The Stars amount picker for a paid message in a live story stream: the logarithmic slider (positions 0...10000, real amounts up to 10000 Stars, never below the stream's minimum) and the perks each amount buys.", sensitive: .money, functions: [
        LoomFunction("balance", kind: .source, access: .app, summary: "Source: the account's Stars balance as an integer; reloads the balance when it starts."),
        LoomFunction("position", ["amount"], access: .app, summary: "The slider position (0...10000) of a Stars amount, raised to the stream's minimum."),
        LoomFunction("clampPosition", ["position"], access: .app, summary: "The slider position, raised to the position of the stream's minimum amount."),
        LoomFunction("amountAt", ["position"], access: .app, summary: "The Stars amount at a slider position, never below the stream's minimum."),
        LoomFunction("config", ["amount"], access: .app, summary: "What a message of this many Stars gets: {minutes (how long it stays pinned), length (characters), emojis}."),
        LoomFunction("colors", ["amount"], access: .app, summary: "The two hex colours of the slider fill and badge for this amount (the live-stream star colour scale)."),
        LoomFunction("badgeLayout", ["label"], access: .app, summary: "Badge geometry for the formatted amount label, including width and inset."),
        LoomFunction("preview", ["amount"], access: .app, summary: "The record of the message bubble a message of this many Stars would show for the draft text, drawn by the StreamPreview component of the stories.stream.row module: {kind, h, bw, bh, bg, spark, label, value, av, texts, chips, icons, labels}."),
        LoomFunction("haptic", kind: .action, access: .app, summary: "Plays the level-change haptic (the amount reached the balance)."),
        LoomFunction("submit", ["amount", "balance"], kind: .action, access: .app, summary: "Opens the Stars top-up for the amount when it exceeds balance, otherwise hands the amount to the caller as the message price. Close the modal with ui.done() after it."),
    ])
}

extension LoomTelegramLibraries {
    public static let auctionAcquired = LoomLibrary(name: "auctionAcquired", summary: "The gifts the account won in one Star gift auction, listed by the acquired-gifts modal. The host passes the items (round, recipient, date, accepted bid and place) as state.", functions: [
        LoomFunction("openPeer", ["peerId"], kind: .action, access: .app, summary: "Opens the profile of the recipient with this decimal-string peer id, when that recipient is one of the listed items. Close the modals first with ui.closeModals(true)."),
    ])
}

extension LoomTelegramLibraries {
    public static let giftTransferConfirm = LoomLibrary(name: "giftTransferConfirm", summary: "The confirmation page pushed by giftTransfer.select for one collectible gift and recipient. The host passes the gift state (title, peer, stars, leftWidth, rows, header); header carries the gift-to-recipient header: title, label (VoiceOver value), backdrop (uniqueGiftBackdrop: image), sticker (giftTransferConfirm:sticker hosted layer), and avatar (peer: image, or giftTransferConfirm:fragment, the Fragment avatar, for a withdrawal to the own account).", sensitive: .money, functions: [
        LoomFunction("transfer", kind: .action, access: .app, summary: "Runs the caller's transfer for the recipient: it may first ask to buy Stars and keep the page open, or close the picker on success. Every call runs it again, as the legacy page did."),
    ])
}

extension LoomTelegramLibraries {
    public static let aboutFeature = LoomLibrary(name: "aboutFeature", summary: "The feature introduction modal (Cocoon, content protection, first Grams, hidden space, lockdown): hands taps back to the caller that opened it.", functions: [
        LoomFunction("link", ["kind", "index", "url"], kind: .action, access: .app, summary: "Runs the caller's handler for a link clicked in the modal. kind is \"description\", \"footer\" or \"feature\" (index is then the feature's position, otherwise 0); url is the link target. Replies on linked(close), where close is true when the caller handled the link and the modal should close."),
        LoomFunction("accept", kind: .action, access: .app, summary: "Runs the caller's primary button handler (for example opens Premium or turns content protection on). Call it before ui.done()."),
        LoomFunction("confirm", ["on"], kind: .action, access: .app, summary: "Runs the caller's confirmation with the state of the modal's toggle (false when there is none). Call it after ui.done(), as the legacy modal closed first."),
    ])
}

extension LoomTelegramLibraries {
    public static let about = LoomLibrary(name: "about", summary: "The About Telegram modal: copying the app version. The host passes the name, version and year as the info state.", functions: [
        LoomFunction("copyVersion", kind: .action, access: .app, summary: "Copies the app's version string (version, build and channel, as the About modal and Settings show it) to the clipboard. Show the copied notice with ui.toast yourself."),
    ])
}

extension LoomTelegramLibraries {
    public static let usernames = LoomLibrary(name: "usernames", summary: "The public usernames of the account (or of the bot) whose username screen opened this library: the editable username, collectible usernames from Fragment, their order and whether each shows on the profile.", functions: [
        LoomFunction("list", kind: .source, access: .app, summary: "Source: a record with ready (false until the peer loads), username (the peer's current public username, \"\" when none) and items, the usernames in server order: records id and username (the name without @), active (shown on the profile) and editable (the one username the user types; the others are collectibles)."),
        LoomFunction("check", ["name"], kind: .source, access: .app, summary: "Source: checks name as the username field types it. nil gives [\"state\": \"none\"]. Otherwise a record state (\"none\" for an empty name, \"progress\" while the server is asked after a 0.3 s pause, \"success\" when it is free, \"fail\" otherwise), username (name), format (\"\" or why the name is malformed: underscoreStart, underscoreEnd, digitStart, invalidCharacters, tooShort) and availability (\"\", available, invalid, taken or purchaseAvailable, which means Fragment sells it). Restarts on every new name."),
        LoomFunction("filter", ["text"], access: .public, summary: "text with every character outside letters, digits and _ trimmed from both ends, as legacy username fields correct typed and pasted text: usernames.filter(\" @my_name! \") is \"my_name\". Characters inside the text are kept."),
        LoomFunction("save", ["name"], kind: .action, access: .app, summary: "Sets the editable username to name on the server (\"\" removes it)."),
        LoomFunction("setActive", ["name", "active"], kind: .action, access: .app, summary: "Shows (active true) or hides the username name on the profile. Ask first with ui.confirm."),
        LoomFunction("reorder", ["names"], kind: .action, access: .app, summary: "Saves the order of the usernames: names is every username in the new order."),
        LoomFunction("fragment", ["name"], kind: .action, access: .user, summary: "Opens fragment.com/username/<name>, where a username that is for sale can be bought."),
    ])
}

extension LoomTelegramLibraries {
    public static let inputURL = LoomLibrary(name: "inputURL", summary: "Prepares and checks the URL in the text link editor.", functions: [
        LoomFunction("decode", ["url"], access: .public, summary: "Decodes percent escapes in an existing link before showing it for editing. Returns nil when no URL was supplied or the escapes cannot be decoded."),
        LoomFunction("readClipboard", ["event"], kind: .action, access: .app, summary: "Reads the Mac clipboard once. Runs on event(url) with the trimmed string if it is one complete link, or nil otherwise."),
        LoomFunction("inspect", ["url"], access: .app, summary: "Checks whether the entire entry is a link using Telegram's link detector. Returns a record with url, the detected link or nil, and host, the lowercase hostname of the detected link or of the input if detection failed. A domain without a scheme is read as HTTPS, and an entry without a hostname gives nil."),
    ])
}

extension LoomTelegramLibraries {
    public static let stickerPack = LoomLibrary(name: "stickerPack", summary: "Sticker sets of the current account: the analytics journey of the set name modal. App-shipped screens only.", functions: [
        LoomFunction("titleBlocked", kind: .action, access: .app, summary: "Sticker set name modal only: records that Done was blocked by an empty name."),
        LoomFunction("titleAccepted", kind: .action, access: .app, summary: "Sticker set name modal only: records that the name was accepted."),
        LoomFunction("titleCancelled", kind: .action, access: .app, summary: "Sticker set name modal only: records that naming was cancelled with the close button."),
    ])
}

extension LoomTelegramLibraries {
    public static let stickerPreview = LoomLibrary(name: "stickerPreview", summary: "The sticker and custom emoji sets supplied to one preview. Set and file IDs are decimal strings scoped to that preview.", functions: [
        LoomFunction("packs", ["revision"], kind: .source, access: .app, summary: "Loads the preview's sets. A new revision refreshes the results. Returns status (loading, loaded or missing) and ordered packs with id, title, short name, installed and owner flags, and sticker or emoji records (id, media, label, premium, mask and fitted size)."),
        LoomFunction("chat", kind: .source, access: .app, summary: "Reports whether the preview is over a chat and whether that chat allows scheduled stickers."),
        LoomFunction("install", ["ids"], kind: .action, access: .app, summary: "Adds the listed loaded sticker or emoji sets to the account."),
        LoomFunction("archive", ["id"], kind: .action, access: .app, summary: "Removes a set from the account's installed sets and keeps it in the archive."),
        LoomFunction("send", ["event", "pack", "file", "silent", "scheduled"], kind: .action, access: .app, summary: "Sends this sticker using the current chat and send options. Replies to event with true when handed to the chat. A slow-mode lock shows the chat's timeout tooltip and replies with false."),
        LoomFunction("peek", kind: .action, access: .app, summary: "Starts the standard press-and-hold media preview over the sticker or emoji under the pointer. The preview follows the pointer until the mouse button is released."),
        LoomFunction("insertEmoji", ["event", "pack", "file"], kind: .action, access: .app, summary: "Inserts the selected custom emoji in the current chat composer and shows its use tooltip. Replies to event with true when inserted."),
        LoomFunction("share", ["links"], kind: .action, access: .app, summary: "Opens Telegram's share sheet with the selected pack links, joined by line breaks."),
        LoomFunction("openBot", kind: .action, access: .app, summary: "Opens the @stickers bot in Telegram."),
        LoomFunction("premium", ["kind"], kind: .action, access: .app, summary: "Opens Telegram Premium at the stickers or emoji feature identified by kind."),
        LoomFunction("rename", ["event", "pack", "title"], kind: .action, access: .app, summary: "Opens the sticker set name editor for an owned set. Replies to event with the accepted title and sends the rename request."),
        LoomFunction("editFile", ["event", "pack", "operation", "file"], kind: .action, access: .app, summary: "Opens the sticker image editor or existing sticker picker for an owned set. Operation is create, existing or replace. For replace, file identifies the sticker to replace and keeps its emoji tags. Replies to event with the operation and success when the request finishes."),
        LoomFunction("deletePack", ["id"], kind: .action, access: .app, summary: "Requests permanent deletion of an owned sticker set for all Telegram users. Confirm before calling."),
        LoomFunction("deleteFile", ["event", "pack", "file"], kind: .action, access: .app, summary: "Requests permanent deletion of a sticker from its owned set and replies to event with whether the deletion succeeded."),
        LoomFunction("reorder", ["pack", "file", "index"], kind: .action, access: .app, summary: "Moves a sticker to the zero-based position in its owned set."),
    ])
}

extension LoomTelegramLibraries {
    public static let autoremove = LoomLibrary(name: "autoremove", summary: "Auto-delete and clear-history controls for the chat that opened this screen.", functions: [
        LoomFunction("chat", kind: .source, access: .app, summary: "Source: the selected chat's current timer and permissions, as a record with ready (true once loaded), timeout (seconds, 0 when off), canSetTimer, canClearHistory, canClearForEveryone, kind (saved, user, secret or group), and title (the chat's display name)."),
        LoomFunction("saveTimer", ["event", "seconds"], kind: .action, access: .app, summary: "Sets this chat's auto-delete timer to seconds (0 turns it off) behind the modal progress, then runs `on <event>(result)` with \"saved\", \"failed\" or \"cancelled\" (the progress was cancelled)."),
        LoomFunction("clearHistory", ["event", "forEveryone", "button"], kind: .action, access: .app, summary: "Checks Lockdown authorization, then starts clearing this chat's history for both people when forEveryone is true or for the current account otherwise. Runs on <event>(started) with false if authorization or permission is denied."),
    ])
}

extension LoomTelegramLibraries {
    public static let globalAutoremove = LoomLibrary(name: "globalAutoremove", summary: "The account-wide default auto-delete timer for new chats, as Privacy and Security opens it.", functions: [
        LoomFunction("current", kind: .source, access: .app, summary: "Source: the selected default timer in seconds, 0 when it is off, or -1 until the account's setting is known. The value supplied by the caller shows first and the account's own setting replaces it when it arrives. When the screen closes for any reason, the selected timer is reported to the screen that opened this one."),
        LoomFunction("timers", kind: .source, access: .app, summary: "Source: the choices listed on the screen, as records with value (seconds, 0 for off) and title (the localized duration, empty for off). They are off, one day, one week and one month, plus the selected value when it is not one of those."),
        LoomFunction("title", ["seconds"], access: .app, summary: "Formats a duration in seconds as the localized text used in the screen's footer, for example 1 week. Returns an empty string for a value below 1."),
        LoomFunction("customTimers", access: .app, summary: "The durations offered by the Set Custom Time menu, from one day to one year, as ui.menu records whose id is the number of seconds as a string."),
        LoomFunction("select", ["seconds"], kind: .action, access: .app, summary: "Selects the timer with this many seconds, given as a decimal string or a number. Turning the timer on when it was off first asks for confirmation with the new duration. Nothing changes if the user declines."),
        LoomFunction("applyToExisting", kind: .action, access: .app, summary: "Opens the picker for applying the selected timer to chats that already exist and, once chosen, sets it on them behind a success notice. Does nothing while no timer is selected."),
        LoomFunction("commit", ["save"], parameterTypes: ["bool"], kind: .action, access: .app, summary: "Reports the selected timer to the screen that opened this one before the user goes back. Pass false; the screen reports it once more with true when it closes. Does nothing while no timer is selected."),
    ])
}

extension LoomTelegramLibraries {
    public static let autoNight = LoomLibrary(name: "autoNight", summary: "Auto-night mode settings: when the app switches to its dark theme and which dark theme it uses.", functions: [
        LoomFunction("settings", kind: .source, access: .app, summary: "Source: the auto-night settings as a record: ready (true once loaded), scheduled (a schedule is set), system (follows the system appearance), sunrise (the schedule uses local sunset and sunrise), from and to (the schedule's hours, 0-23), geo (the place name of the saved location, \"\" when none), hasSun (sunset and sunrise could be computed), sunset and sunriseAt (today's times as Unix seconds, nil when not computed), noLatitude and noLongitude (the saved coordinate is 0)."),
        LoomFunction("themes", kind: .source, access: .app, summary: "Source: the preferred dark theme cards as a record: items (records id, title, image (a theme: thumbnail), loading (a cloud theme whose thumbnail has not arrived), platform (a cloud theme without a file)) and selected (the id of the chosen theme)."),
        LoomFunction("disable", kind: .action, access: .app, summary: "Turns auto-night mode off; when it followed the system, the app keeps the appearance it has now."),
        LoomFunction("schedule", kind: .action, access: .app, summary: "Switches to a schedule from 22:00 to 9:00."),
        LoomFunction("system", kind: .action, access: .app, summary: "Makes the app follow the system appearance."),
        LoomFunction("sunrise", ["on"], kind: .action, access: .app, summary: "Turns the local sunset and sunrise schedule on (with no location yet) or back to 22:00 to 9:00."),
        LoomFunction("from", ["hour"], kind: .action, access: .app, summary: "Sets the hour the dark theme starts (0-23) on an hour schedule."),
        LoomFunction("to", ["hour"], kind: .action, access: .app, summary: "Sets the hour the dark theme ends (0-23) on an hour schedule."),
        LoomFunction("locate", ["event", "progress"], kind: .action, access: .app, summary: "Asks the system for the approximate location and saves it as the sunset and sunrise schedule. With progress true it shows the modal progress. Replies `on <event>(ok)` when event is not empty."),
        LoomFunction("setTheme", ["id"], kind: .action, access: .app, summary: "Makes the theme card with this id the preferred dark theme. Does nothing until that card's thumbnail has loaded."),
    ])
}

extension LoomTelegramLibraries {
    public static let accountReset = LoomLibrary(name: "accountReset", summary: "Cancelling a reset of the current account that someone with access to its phone number requested: the code Telegram sent and sending it back. Only app-shipped screens may call them.", sensitive: .account, functions: [
        LoomFunction("code", kind: .source, access: .app, summary: "Source: the code sent to cancel the reset, as a record: length (digits in the code, 0 when unknown), type (\"sms\", \"call\", \"otherSession\" or \"other\": how it was sent), next (\"sms\", \"call\", \"other\" or \"\" when there is none: how it can be sent again), timeout (seconds from countdownStart until it is sent again; -1 when there is no countdown) and countdownStart (the Unix time at the start of the countdown, 0 without one). It publishes once per option; the screen counts down itself with time.tick and calls requestNext when the countdown ends."),
        LoomFunction("requestNext", kind: .action, access: .app, summary: "Asks the server for the next way to send the code. The code source then publishes the new option with a new countdownStart."),
        LoomFunction("cancel", ["event"], kind: .action, access: .app, summary: "Sends the digits typed in the secret field \"accountReset.code\" (the code never passes through state) to cancel the reset, behind the modal progress; replies `on <event>(error)`: \"\" when the reset is cancelled, else \"invalidCode\", \"expired\", \"limitExceeded\" or \"generic\"."),
    ])
}

extension LoomTelegramLibraries {
    public static let webApp = LoomLibrary(name: "webApp", summary: "The confirmation prompts for a Telegram Mini App's emoji status: the suggested status and the bot's request for access.", functions: [
        LoomFunction("emojiStatusPreview", kind: .source, access: .app, summary: "Reads the request that opened this prompt. Returns bot (the Mini App bot's display name), emoji (the suggested custom emoji's Media name, \"emoji:\" followed by its file id), and name and avatar (the current account's display name and Image name, both nil if its profile has not loaded). Returns nil when there is no request. Does not change the account's status."),
        LoomFunction("emojiStatusPermission", kind: .source, access: .app, summary: "Source: the prompt asking whether a Telegram Mini App bot may set the current account's emoji status. Returns a record: ready (true), bgColor (a theme token for the page background), infoColor and secondColor (hex colours for the explanation and the decline button), bot (the bot's display name), name and avatar (the current account's display name and Image name), and emojis (the status emoji pack as Media names, \"emoji:\" followed by the file id, empty until the pack loads; the page cycles through them). Stops loading the pack when the screen closes. Does not change the account's status."),
    ])
}

extension LoomTelegramLibraries {
    public static let webpage = LoomLibrary(name: "webpage", summary: "Live presentation state and actions for a Telegram Mini App web page: loading state, progress bar, standalone header, bottom action buttons and menu actions. Per-screen capabilities bound to one Mini App session.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: watches the Mini App presentation state as a record with standalone (true outside the tabbed browser), title, backgroundColor, headerBackground, headerTextColor, headerSubtitleColor, headerLight, isBackButton, backButtonWidth, backCaptionGeneration (zero without a shaped caption), hasVerification, verificationWidth, verificationHeight, hasStatus, statusWidth, statusHeight, inProgress, placeholderKind (placeholder, sticker, spinner or none), preloadSticker (the tinted sticker Media source shown while loading, empty without a thumb), estimatedProgress (0 to 1), bottomBarColor, bottomBarBorderColor, main and secondary button records (nil when hidden; each has text, backgroundColor, pressColor, textColor, isLoading, isShining, and secondary adds position: top, bottom, left or right), needCloseConfirmation, canShowMenuActions, isFullscreen, hasSettings, canInviteToBot, attachMenuState (none, install or remove), closeIcon, closeIconWidth, closeIconHeight, backIcon, backIconWidth, backIconHeight, moreIcon, moreIconWidth and moreIconHeight."),
        LoomFunction("pressMain", kind: .action, access: .app, summary: "Sends main_button_pressed to the Mini App web page."),
        LoomFunction("pressSecondary", kind: .action, access: .app, summary: "Sends secondary_button_pressed to the Mini App web page."),
        LoomFunction("back", kind: .action, access: .app, summary: "Sends back_button_pressed to the Mini App web page."),
        LoomFunction("close", ["force"], optional: 1, kind: .action, access: .app, summary: "Closes the Mini App tab or standalone modal. Pass true for force to close immediately without asking for confirmation."),
        LoomFunction("toggleFullscreen", kind: .action, access: .app, summary: "Toggles full-screen mode on the window hosting the Mini App."),
        LoomFunction("reload", kind: .action, access: .app, summary: "Cancels pending page actions and reloads the Mini App web page."),
        LoomFunction("openSettings", kind: .action, access: .app, summary: "Sends settings_button_pressed to the Mini App web page."),
        LoomFunction("inviteToBot", kind: .action, access: .app, summary: "Opens the picker to invite users to this Mini App's bot."),
        LoomFunction("installBot", kind: .action, access: .app, summary: "Adds this Mini App's bot to the attachment menu."),
        LoomFunction("removeBot", kind: .action, access: .app, summary: "Removes this Mini App's bot from the attachment menu."),
    ])
}

extension LoomTelegramLibraries {
    public static let webGame = LoomLibrary(name: "webGame", summary: "One HTML5 bot game opened as a page of the in-app browser: the game message it was launched from, and sharing the game or the player's score. Per-screen capabilities bound to that game page.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record about the game message the page was opened from, with ready (false until the message is loaded), title (the inline bot's name, or the game title when the message has no inline bot), subtitle (the game's short name), shareUser (the inline bot's username, empty when it has none), gameName (the game's short name) and linkPrefix (the account's t.me link prefix, ending with a slash)."),
        LoomFunction("shareLink", ["url"], kind: .action, access: .app, summary: "Opens the share sheet for url, the game's public link, in the page's window."),
        LoomFunction("shareScore", kind: .action, access: .app, summary: "Opens the chat picker and forwards the game message with the player's score to every chat picked, in the message's thread."),
        LoomFunction("close", kind: .action, access: .app, summary: "Closes the in-app browser tab of this game without asking for confirmation."),
    ])
}

extension LoomTelegramLibraries {
    public static let website = LoomLibrary(name: "website", summary: "Operations bound to one website tab in Telegram's in-app browser.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Watches this tab's URL, title, load progress (0–1), secure content flag, back and forward availability and histories, load error, and mainPage (the origin URL when the tab is on a subpage, empty otherwise)."),
        LoomFunction("load", kind: .action, access: .app, summary: "Starts the original website request once. File URLs give WebKit read access to the containing directory."),
        LoomFunction("navigate", ["command", "target"], kind: .action, access: .app, summary: "Controls this tab's web view. Use back, forward, reload, or stop with nil; address with a URL string (subject to extended link Lockdown); or backHistory or forwardHistory with an index in the corresponding state list."),
        LoomFunction("copyLink", ["url"], kind: .action, access: .app, summary: "Copies this tab's displayed URL to the system clipboard."),
        LoomFunction("openPopup", ["url"], kind: .action, access: .app, summary: "Routes a WebKit popup request through Telegram's link handler. TON sites respect baseline link Lockdown before opening a new browser tab."),
        LoomFunction("enterFullscreen", kind: .action, access: .app, summary: "Enters fullscreen once for a loaded local file if its browser window is not already fullscreen. Exiting posts fullscreenExited to this screen."),
        LoomFunction("authorize", ["request"], kind: .action, access: .app, summary: "Validates the main-frame website's OAuth request JSON and asks Telegram to authorize its URL and origin. Opens Telegram's login widget if requested and reports oauthResult(accepted, url) for the requesting document."),
        LoomFunction("oauthReply", ["event", "url"], kind: .action, access: .app, summary: "Sends the website's OAuth support, confirmed result, or failure event to its page script. An accepted URL is passed as result_url in the event data."),
    ])
}

extension LoomTelegramLibraries {
    public static let loginEmail = LoomLibrary(name: "loginEmail", summary: "Sets or changes the account's login email address and verifies it with an emailed code. App-shipped screens only.", sensitive: .security, functions: [
        LoomFunction("isValid", ["email"], access: .public, summary: "Fallback for inputs that exceed the document regex budget. Applies Telegram's email address format check using the system regex and URL parsers."),
        LoomFunction("hasURLHostOrScheme", ["email"], access: .public, summary: "Returns whether Foundation parses the input as a URL with a host or scheme."),
        LoomFunction("sendCode", ["attempt", "email"], kind: .source, access: .app, summary: "Source: idle (returns nil) while attempt is 0 or email is empty. Otherwise requests a login email change code for email behind Telegram's cancellable modal progress and publishes a record with attempt, status (sent, limitExceeded, timeout, invalidEmail, emailNotAllowed, generic, or cancelled), email (the server's canonical email when sent), and length (the code length when sent). Changing attempt starts a new request; resetting attempt to 0 or closing the screen cancels any running request."),
        LoomFunction("verifyCode", ["attempt"], kind: .source, access: .app, summary: "Source: idle (returns nil) while attempt is 0 or the screen's secret CodeField (secretField loginEmail.code) is empty. Otherwise verifies the code typed in that field (it never passes through the document) behind Telegram's cancellable modal progress and publishes a record with attempt and status (verified, limitExceeded, invalidCode, codeExpired, timeout, invalidEmailToken, emailNotAllowed, generic, or cancelled). Changing attempt starts a new request; resetting attempt to 0 or closing the screen cancels any running request."),
        LoomFunction("trackCodeScreen", kind: .action, access: .app, summary: "Records analytics when the login email modal moves to the code entry step, once per screen."),
    ])
}

extension LoomTelegramLibraries {
    public static let authEmail = LoomLibrary(name: "authEmail", summary: "The sign-in step that asks for the 6-digit code emailed to the account's recovery address, to switch off a forgotten cloud password.", sensitive: .signIn, functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record with ready (false until the sign-in flow supplies the step), locked (true while a code or a reset is being checked), error (invalid, expired, flood, generic, or empty when there is none), errorRevision (advances for each error), lastError (the last non-empty error, kept while its label fades out) and pattern (the masked recovery email address)."),
        LoomFunction("submit", kind: .action, access: .app, summary: "Sends the code in the step's secret CodeField (secretField authEmail.code) to the sign-in flow, which locks the step, checks the code and either signs in or reports an error. A short code shakes its first empty cell instead. The code never passes through the document."),
        LoomFunction("edit", kind: .action, access: .app, summary: "Tells the sign-in flow the code was edited, which clears the shown error."),
        LoomFunction("reset", kind: .action, access: .app, sensitive: .account, summary: "Asks the sign-in flow to reset the account; it confirms first."),
    ])
}

extension LoomTelegramLibraries {
    public static let authEmailSetup = LoomLibrary(name: "authEmailSetup", summary: "The sign-in step that asks for an email address before the login code can be sent there, when the server requires one.", sensitive: .signIn, functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record with ready (false until the sign-in flow supplies the step), locked (true while the address is being sent) and error (flood, invalid, notAllowed, expired, generic, or empty when there is none) and errorRevision (advances for each error)."),
        LoomFunction("submit", ["email"], kind: .action, access: .app, summary: "Sends the trimmed address to the sign-in flow, which locks the step and asks the server to send the login code there, reporting an error if it can't."),
        LoomFunction("edit", kind: .action, access: .app, summary: "Tells the sign-in flow the address was edited, which clears the shown error."),
    ])
}

extension LoomTelegramLibraries {
    public static let authPassword = LoomLibrary(name: "authPassword", summary: "The sign-in step that asks for the account's cloud password (two-step verification).", sensitive: .signIn, functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record with ready (false until the sign-in flow supplies the step), locked (true while the password is being checked), error (invalid, flood, generic, or empty when there is none), hint (the password hint, empty when there is none) and reset (true once the recovery email could not be sent, so the link offers to reset the account instead)."),
        LoomFunction("submit", kind: .action, access: .app, summary: "Sends the password in the step's secret TextField (secretField authPassword.password) to the sign-in flow, which locks the step, checks it and either signs in or reports an error. An empty password does nothing. The password never passes through the document."),
        LoomFunction("edit", kind: .action, access: .app, summary: "Tells the sign-in flow the password was edited, which unlocks the step and clears the shown error."),
        LoomFunction("forgot", kind: .action, access: .app, summary: "Follows the link under Next: asks for a recovery code by email (moving to the email code step), or, when that failed before, confirms and resets the account."),
    ])
}

extension LoomTelegramLibraries {
    public static let authCode = LoomLibrary(name: "authCode", summary: "The sign-in step that asks for the login code sent by SMS, a call, the Telegram app, email or Fragment.", sensitive: .signIn, functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record with ready (false until the sign-in flow supplies the step), locked (true while the code is being checked), error (flood, invalid, expired, emailNotAllowed, or empty), errorRevision (advances for each error), kind (sms, call, otherSession, fragment or email), length (digits), number (the formatted phone number), pattern (the masked email for kind email), fragmentUrl, nextType (sms, call, flashCall, missedCall, fragment, or empty when there is no next way), countdownStart (the Unix time at the start of the countdown) and timeout (duration in seconds, -1 without a timeout). A code delivered from outside, e.g. a login link, fills the secret CodeField directly and is submitted without passing through the state."),
        LoomFunction("submit", kind: .action, access: .app, summary: "Sends the code in the step's secret CodeField (secretField authCode.code) to the sign-in flow, which locks the step and checks it. A short code shakes its first empty cell instead. The code never passes through the document."),
        LoomFunction("clear", kind: .action, access: .app, summary: "Empties the step's secret CodeField, as legacy moveToStart did after a wrong code and when the step appears again."),
        LoomFunction("edit", kind: .action, access: .app, summary: "Tells the sign-in flow the code was edited, which clears the shown error."),
        LoomFunction("changeNumber", kind: .action, access: .app, summary: "Goes back to the phone number step (the Edit link in the explanation), cancelling the pending request."),
        LoomFunction("resend", kind: .action, access: .app, summary: "Asks the server to send the code another way (Didn't get the code? under a code sent to the Telegram app)."),
        LoomFunction("openLink", ["url"], kind: .action, access: .app, summary: "Opens an external link from the step (a link in the explanation, or Fragment for an anonymous number) in the browser."),
    ])
}

extension LoomTelegramLibraries {
    public static let auth = LoomLibrary(name: "auth", summary: "The root sign-in flow shell that hosts each authorization step, manages proxy/language/close chrome and coordinates confirmation prompts.", sensitive: .signIn, functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: the sign-in shell state as a record with ready, step (active step id: loading, token, phone, code, password, email, awaitingReset, signup, word, emailSetup, or empty), stepIndex (0-8), hasOtherAccounts, proxyReady, proxyForceHidden, proxyHasServers, proxyEnabled, proxyHasActiveServer, proxyConnection (connecting, online, waitingForNetwork, updating), languageTitle, languageCode, and prompt (a record with monotonic id, kind, value and secondary when a step or server call requests a dialog)."),
        LoomFunction("activate", kind: .action, access: .app, summary: "Brings the Telegram app to the front when the sign-in screen appears."),
        LoomFunction("openProxy", kind: .action, access: .app, summary: "Unhides the proxy button and opens the proxy settings modal for the unauthorized account."),
        LoomFunction("removeAuth", kind: .action, access: .app, summary: "Cancels in-flight sign-in requests and removes the unauthorized account session when another account is already signed in."),
        LoomFunction("cancelLogin", kind: .action, access: .app, summary: "Cancels in-flight sign-in requests, clears errors and QR state, and resets the unauthorized account back to the initial empty state. Confirm first with ui.confirm."),
        LoomFunction("applyLanguage", ["code"], kind: .action, access: .app, summary: "Downloads and applies the suggested localization identified by code behind a modal progress overlay and hides the suggestion button."),
        LoomFunction("sendCode", ["phoneNumber"], kind: .action, access: .app, summary: "Checks whether phoneNumber is already signed in on another account (publishing an alreadyAuthorized prompt if so) or requests an authorization code with a 20-second timeout (publishing connectionError on timeout). Confirm the phone number first with ui.confirm."),
        LoomFunction("switchToAccount", ["accountId"], kind: .action, access: .app, summary: "Removes the pending sign-in session and switches to the already-authorized account identified by accountId."),
        LoomFunction("performAccountReset", ["lockStep"], kind: .action, access: .app, sensitive: .account, summary: "Starts resetting the account on the server (behind modal progress when lockStep is false, or locking the recovery step when lockStep is true); publishes an unknownError prompt on failure. Confirm first with ui.confirm."),
        LoomFunction("showAlreadyAuthorized", ["event"], kind: .action, access: .app, summary: "Shows the already-authorized alert (OK with no Cancel button, plus Switch); runs `on <event>()` if the user chooses Switch."),
        LoomFunction("showConnectionError", ["event"], kind: .action, access: .app, summary: "Shows the connection-timeout alert with Try Again and Use Proxy buttons; runs `on <event>(choice)` with 0 for Try Again and 1 for Use Proxy."),
        LoomFunction("showSmsAppError", ["event"], kind: .action, access: .app, summary: "Shows the SMS/app code help alert; runs `on <event>()` if the user chooses the secondary button to open Telegram's website."),
        LoomFunction("showAlert", ["header", "info"], kind: .action, access: .app, summary: "Shows an informational alert with a custom header and body text."),
        LoomFunction("openExternal", ["url"], kind: .action, access: .app, summary: "Opens an external URL through AuthUI's in-app link hook."),
    ])
}

extension LoomTelegramLibraries {
    public static let fragmentPrice = LoomLibrary(name: "fragmentPrice", summary: "The TON price a unique gift is listed for on Fragment. Each instance is bound to the minimum and maximum nanotons from the app configuration.", functions: [
        LoomFunction("limits", access: .public, summary: "The allowed listing price as a record: min and max (integer nanotons) and minText and maxText (each formatted with every decimal and the TON unit, as `1,000 TON`)."),
        LoomFunction("correct", ["text"], access: .public, summary: "Corrects a typed price before it is accepted: ',' becomes '.', leading zeros are dropped, at most two decimals stay, and a value above the maximum becomes the maximum. Returns a record with text and clamped (true when the maximum replaced the value), or nil when the text has other characters or more than one separator."),
        LoomFunction("valid", ["text"], access: .public, summary: "The price in integer nanotons when text is a positive TON amount within the limits, otherwise nil."),
        LoomFunction("result", ["amount"], access: .app, sensitive: .money, summary: "Wraps a valid price in nanotons with the screen's authorization token. Pass it to ui.done so the caller can tell an app-confirmed price from a result supplied by a user override."),
    ])
}

extension LoomTelegramLibraries {
    public static let authSignup = LoomLibrary(name: "authSignup", summary: "The sign-up step of a new account: name and optional profile photo.", sensitive: .signIn, functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record with ready (false until the sign-in flow supplies the step), locked (true while the account is being created) and error (flood, expired, firstName, lastName, generic, or empty)."),
        LoomFunction("submit", ["firstName", "lastName", "photo"], kind: .action, access: .app, summary: "Creates the account with the names and the photo at the local file path photo (empty for none); the sign-in flow locks the step and reports an error if it fails."),
        LoomFunction("pickPhoto", ["event"], kind: .action, access: .app, summary: "Opens the file panel. A selection runs `on <event>(path, preview)` with its local path and an empty preview, then again with the decoded thumbnail image name if available."),
        LoomFunction("removePhoto", kind: .action, access: .app, summary: "Discards the sign-up photo thumbnail and invalidates work for its selection."),
    ])
}

extension LoomTelegramLibraries {
    public static let authWord = LoomLibrary(name: "authWord", summary: "The sign-in step that asks for the secret word or phrase sent by SMS.", sensitive: .signIn, functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record with ready (false until the sign-in flow supplies the step), locked (true while the word is being checked), error (flood, invalid, expired, or empty), errorRevision (advances for each error), kind (word or phrase), startsWith (the beginning the SMS hint gives, empty when none) and number (the phone number as entered)."),
        LoomFunction("submit", kind: .action, access: .app, summary: "Sends the word or phrase in the step's secret TextField (secretField authWord.word) to the sign-in flow, which locks the step and checks it. An empty text does nothing. The text never passes through the document."),
        LoomFunction("edited", kind: .action, access: .app, summary: "Tells the sign-in flow the text was edited: it clears the shown error, or shows the invalid-code error when the text doesn't start with the hinted beginning (state.startsWith), as the legacy check while typing."),
        LoomFunction("resend", kind: .action, access: .app, summary: "Didn't get the code?: the sign-in flow explains that the SMS can't be resent from the app and offers telegram.org."),
    ])
}

extension LoomTelegramLibraries {
    public static let authQr = LoomLibrary(name: "authQr", summary: "The sign-in step that shows a QR code to scan with a logged-in phone.", sensitive: .signIn, functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record with ready (false until the sign-in flow supplies the step), url (the tg://login?token= link the QR code encodes; empty while loading), loading (true until the token arrives), loadingCycle (advances on each new load), revealDelay (seconds until the QR code appears) and passkeyAvailable."),
        LoomFunction("cancel", kind: .action, access: .app, summary: "Leaves the QR step for the phone number step."),
        LoomFunction("passkey", kind: .action, access: .app, summary: "Starts signing in with a saved passkey (App Store builds)."),
    ])
}

extension LoomTelegramLibraries {
    public static let giftOffer = LoomLibrary(name: "giftOffer", summary: "Offers to buy an off-chain Telegram collectible gift with Stars or TON. Each instance is bound to the gift and recipient selected by its caller.", sensitive: .money, functions: [
        LoomFunction("details", kind: .source, access: .app, summary: "Source: the selected gift title and number (giftTitle, giftNumber), recipient names (peerTitle, compactPeerTitle), configured minimums and maximums (minStars, maxStars, minTon, maxTon), USD rates per Star and per TON (starRate, tonRate), and debug (whether to include the two-minute duration). TON limits are in nanotons."),
        LoomFunction("balances", kind: .source, access: .app, summary: "Source: updates stars and ton (available integer Stars and nanotons, respectively), and messageFee (the recipient's paid-message charge in Stars as a value and nanos record, or nil if no charge is required)."),
        LoomFunction("tonAmount", ["text"], access: .public, summary: "Parses a nonnegative decimal TON entry into integer nanotons, accepting up to nine decimal places. Empty and zero drafts return zero; malformed, negative or overflowing drafts return nil."),
        LoomFunction("amountLabel", ["currency", "amount"], access: .public, summary: "Formats an offer with the currency label and grouping. Use XTR for whole Stars and TON for nanotons. Shows all entered TON decimal places that affect the value."),
        LoomFunction("fiat", ["value", "rate"], access: .public, summary: "Shows the legacy approximate USD price for a positive amount of Stars or TON multiplied by its USD rate, with up to two decimal places and no trailing zeros. Returns an empty string for zero."),
        LoomFunction("amountValue", ["currency", "amount"], access: .public, summary: "Formats an offer amount without the currency label, as the legacy confirmation table shows it. Use XTR for whole Stars and TON for nanotons."),
        LoomFunction("confirm", ["event", "title", "text", "button", "cancel", "rows"], kind: .action, access: .user, summary: "Shows the legacy offer confirmation: title, text, a button and a cancel button, with a table of rows below the text. Each row is a record with label, value and an optional currency (XTR or TON) that draws the currency icon before the value. When the user agrees, runs `on <event>()`."),
        LoomFunction("confirmedResult", ["offer"], access: .app, summary: "Wraps a confirmed currency, amount, duration and fee with the screen’s authorization token. Pass the record to ui.done so the caller can distinguish an app-confirmed offer from a result supplied by a user override."),
        LoomFunction("fund", ["currency", "amount"], kind: .action, access: .app, summary: "Opens the account's balance top-up while keeping the offer open. For XTR, amount is the total required number of Stars. For TON, amount is the shortfall in nanotons."),
    ])
}

extension LoomTelegramLibraries {
    public static let onchainOffer = LoomLibrary(name: "onchainOffer", summary: "On-chain TON offers for unique Telegram collectible gifts. Per-screen capabilities bound to the gift and submission flow that opened the offer modal.", sensitive: .money, functions: [
        LoomFunction("filterInput", ["text"], access: .public, summary: "Removes every character except ASCII digits 0-9, '.' and ',' from an offer amount entry."),
        LoomFunction("quote", ["text"], access: .app, summary: "Validates text against this gift's minimum and maximum nanotons and returns a record with amount (integer nanotons when valid, else nil), fiat (formatted USD estimate or \"\"), proceeds (formatted owner proceeds after the gift's platform fee without unit, or \"\"), and grams (formatted offer amount with singular or plural Gram unit, or \"\")."),
        LoomFunction("balance", kind: .source, access: .app, summary: "Source: watches the account's TON wallet balance in nanotons (integer) while the offer modal is open, or nil while unavailable."),
        LoomFunction("syncDraft", ["text", "duration"], kind: .action, access: .app, summary: "Updates the live draft text and duration in seconds tracked by this modal so any in-flight preparation knows if the user edited the offer before handoff."),
        LoomFunction("submit", ["event", "text", "duration"], kind: .action, access: .app, summary: "Starts submitting or funding an on-chain offer for text and duration in seconds. Closes the modal without animation on handoff to wallet review or deposit and reopens with the draft if cancelled; runs `on <event>()` when preparation finishes without handoff."),
        LoomFunction("deposit", kind: .action, access: .app, summary: "Opens the TON wallet deposit flow for this account when the offer modal is not already preparing a submission."),
        LoomFunction("markClosed", kind: .action, access: .app, summary: "Marks the offer modal as closed so any in-flight preparation cancels instead of handing off."),
    ])
}

extension LoomTelegramLibraries {
    public static let collectible = LoomLibrary(name: "collectible", summary: "Fragment collectible username or phone number shown in the collectible info modal.", functions: [
        LoomFunction("info", kind: .source, access: .app, summary: "Publishes ready, kind (\"username\" or \"phoneNumber\"), the raw subject, nullable formattedPhone, localized purchase date, formatted crypto and fiat prices, the Fragment url, and nullable peer with an avatar image name and either a title, raw user name fields, or neither for a secret chat."),
        LoomFunction("copy", ["text"], kind: .action, access: .user, summary: "Copies the given collectible username or phone number text to the clipboard."),
    ])
}

extension LoomTelegramLibraries {
    public static let richTextCompose = LoomLibrary(name: "richTextCompose", summary: "Free-form AI generation for the rich-text editor's \"Create with AI\" prompt. App-shipped screens only.", functions: [
        LoomFunction("generation", ["request", "edited"], kind: .source, access: .app, summary: "Source: idle (nil) while request is nil. When request is a record with id (integer) and prompt (text), asks Telegram's AI to write a rich message from the prompt and publishes a record with the same id and error: \"\" on success (the page is kept for the preview media `richTextCompose.preview:<id>` and for insert), else \"limitExceeded\", \"textIsEmpty\", \"textTooLong\" or \"unknown\". Changing request or closing the screen cancels the request. When edited is true the prompt was typed by the user, so analytics no longer attribute it to the screen that opened the editor."),
        LoomFunction("insert", ["id"], kind: .action, access: .app, summary: "Inserts the page generated for request id into the rich-text editor at the caret, once. Does nothing when id is not the latest successful generation."),
    ])
}

extension LoomTelegramLibraries {
    public static let communityList = LoomLibrary(name: "communityList", summary: "The left-hand list of chats in the community that opened this screen. Each instance binds its own account and community id.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Watches the community title, permissions, request count, linked chats and currently selected peer. Each item has a decimal-string id, title, avatar, preview text and date, timestamp, joined, readable, bot, hasPreview, hidden, forum, member count, unread count and markedUnread. Link order breaks timestamp ties."),
        LoomFunction("search", ["active", "query", "peer", "tagged", "page", "filter", "messageSource"], kind: .source, access: .app, summary: "Searches linked chat titles and messages while active. For an external tagged search, use publicPosts or the supplied decimal-string peer id. messageSource is all, private, groups or channels. Increments of page fetch additional messages. The filter is chats, photos, videos, links, music, voice, gif, files, thisChat, myMessages or publicPosts. Returns chat and message rows with packed peer ids, optional message ids, namespace and thread, plus loading and hasMore."),
        LoomFunction("requests", kind: .action, access: .app, summary: "Opens the pending chat requests modal for this community."),
        LoomFunction("updateSelection", kind: .action, access: .app, summary: "Refreshes the application's selected peer before opening a row from the community list."),
        LoomFunction("openForum", ["id"], kind: .action, access: .app, summary: "Opens the full-width topics list for the forum with this decimal-string peer id."),
        LoomFunction("openChat", ["id", "message", "namespace", "thread"], optional: 3, kind: .action, access: .app, summary: "Opens a community chat by packed peer id, following the account's split layout. Pass a message id and namespace to focus a search match, and a decimal-string thread id when the match belongs to a forum topic."),
        LoomFunction("showTaggedMessages", ["query", "onlyMy"], kind: .action, access: .app, summary: "Opens the current hashtag results as a message history, keeping the already loaded results. onlyMy restricts the history to the account's own messages."),
        LoomFunction("chatMenu", ["id"], kind: .action, access: .app, summary: "Presents the chat list's standard peer context menu for the linked chat with this packed peer id."),
        LoomFunction("searchMenu", ["id"], kind: .action, access: .app, summary: "Presents the standard search result menu for a linked chat with this packed peer id, including opening it in a new window."),
        LoomFunction("rememberSearchPeer", ["id"], kind: .action, access: .app, summary: "Stores the selected linked chat and records it among the account's recent searches. Pass the packed peer id as a decimal string."),
        LoomFunction("unhide", ["id"], kind: .action, access: .app, summary: "Shows a chat in the main list by removing it from the current private list."),
    ])
}

extension LoomTelegramLibraries {
    public static let chatList = LoomLibrary(name: "chatList", summary: "Dialog lists of the current account as records for ChatListRow. A per-screen library: ChatListLoomLibrary.make(context:) in ChatListUI, whose images also draw the rows' avatars. App-shipped screens only.", functions: [
        LoomFunction("searchMessage", ["id", "token", "viewportWidth"], access: .app, summary: "Returns the presentation of a realized message search result for its current placement token and viewport width."),
        LoomFunction("saved", kind: .source, access: .app, summary: "Source: a record with ready (false until the first list arrives) and items, the account's Saved Messages dialogs (one per saved peer, hidden chats left out, pinned first, newest first), each a record id and peerId (packed peer id strings), threadId (the last message’s thread id as a string, or nil), title (\"My Notes\" for the account itself, else the peer's name), avatar (the image name for ChatListRow), text (the last message as the chat list previews it, at most two lines), date (the chat list date of the last message: a time today, a weekday this week, else a date), pinned, muted, canUnhide (true in the Hidden Chats private space) and isMyNotes (true for the account itself). Updates when the list or a peer changes."),
        LoomFunction("openSaved", ["id"], kind: .action, access: .app, summary: "Opens the Saved Messages thread id (a threadId from chatList.saved, or a saved-chat search result id) in the main navigation, as a saved chat list row does."),
        LoomFunction("rows", kind: .source, access: .app, summary: "Source: the main chat list body (chatlist.list) as a record of three row lists in list order: head (rows above the pinned chats), pinned (the contiguous pinned chat rows, which can be dragged) and rest, fed by ChatListController from the same entries its legacy table used. Every record has id (the entry key) and kind: \"chat\" for a dialog or topic row, \"legacy\" for a row still drawn by its legacy view (archive, reveal, stories space, banners, empty and loading states) with its height. A chat record has avatar, title, titleColor, secret, mark (the verified, premium, scam or fake image name, or \"\"; its selected variant adds Active), status and statusWidth (the emoji status media key, or \"\"), muted, pinned, date, state (\"\" or the outgoing check image: sending, sent, read, failed), text and sender (spans), typing (a signature of the input activities, \"\" for none; a change re-creates the hosted legacy activity view, which replaces the preview), badge (unread count text, \" \" for marked unread, \"\" for none), badgeMuted, mention, reaction, online, compact (avatar-only layout), ring (\"\" or the story ring media key chatlist-ring:<total>:<unseen>:<closeFriends>, add :loading for the progress ring; the avatar is then 44 pt inside it), storyTap (the avatar opens the stories), miniApp (the bot's OPEN button shows: a bot with a main mini app and no unread messages) and label (VoiceOver)."),
        LoomFunction("open", ["id"], kind: .action, access: .app, summary: "Opens the row with this key as a click on the legacy chat list row does: the chat, topic list, archive, community or forum, with the forward/share modal actions and the discard-recording confirmation."),
        LoomFunction("openMiniApp", ["id"], kind: .action, access: .app, summary: "Opens the main mini app of the bot chat row with this key in the in-app browser, as the legacy row's OPEN button does."),
        LoomFunction("openPreview", ["id"], kind: .action, access: .app, summary: "Opens the chat preview when its unread badge is clicked and chat previews are enabled."),
        LoomFunction("openCommunity", ["id"], kind: .action, access: .app, summary: "Opens the community preview of the chat row with this key, a chat that belongs to a community, as a click on the legacy row's avatar or its community dropdown does."),
        LoomFunction("openTopic", ["id"], kind: .action, access: .app, summary: "Opens the unread recent topic of the forum row with this key, as a click on the legacy row's unread topic block (TopicNameAndTextView) does."),
        LoomFunction("openStory", ["id"], kind: .action, access: .app, summary: "Opens the stories of the chat row with this key from its avatar, as a click on the legacy row's story ring does: the story viewer zooms from the element with id avatar-<key>, and while the stories load the screen's storyLoading state holds the key (after 0.2 s, as the legacy ring progress)."),
        LoomFunction("menu", ["id"], kind: .action, access: .app, summary: "Shows the context menu of the row with this key at the mouse (the legacy chat list row menu: pin, mute, archive, mark read, folders, delete...)."),
        LoomFunction("reorder", ["from", "to"], kind: .action, access: .app, summary: "Moves the pinned chat row at index from to index to within rows.pinned and saves the new pinned order (reorderPinnedItemIds next to the row it was dropped by, as the legacy pinned drag did). The screen reorders its own rows.pinned first."),
        LoomFunction("drop", ["id", "files", "pasteboard"], kind: .action, access: .app, summary: "Files or an image dropped on the chat row with this key: opens that chat with them attached, as a drop on the legacy chat list row did (an image from the named pasteboard is saved to a temporary file first; files over the size limit are left out; nothing happens when the chat can't receive messages)."),
        LoomFunction("loadMore", ["direction"], kind: .action, access: .app, summary: "Moves the chat list window when the list is scrolled near its \"bottom\" (older chats) or \"top\" (newer chats), as TableView's scroll handler did."),
        LoomFunction("rowMenuPick", ["id"], kind: .action, access: .app, summary: "Runs the item picked from the last chat row menu the host sent as rowMenuItems (ChatListRowLoomMenu records, ui.menu with rowMenuPick/rowMenuHover): the legacy ChatListRowItem menu item's handler."),
        LoomFunction("rowMenuHover", ["id"], kind: .action, access: .app, summary: "Runs the hover action of a chat row menu item (the Sound submenu previews the sound), as the legacy ContextMenuItem hover does.")
    ])
}

extension LoomTelegramLibraries {
    public static let downloads = LoomLibrary(name: "downloads", summary: "The account's file downloads shown in the chat list search: files being downloaded and recently downloaded files. A per-screen library: DownloadsLoomLibrary.make(context:searchValue:) in ChatListUI, whose images draw the rows' thumbnails and file-type icons.", functions: [
        LoomFunction("items", kind: .source, access: .app, summary: "Source: a record with ready (false until the first lists arrive), active (files the fetch manager is downloading or has paused) and recent (recently downloaded files, newest first), both filtered by the chat list search text (file names starting with it) and without hidden chats. Each item has id, name, meta (size and date text), thumb (an Image name: the preview or the file-type icon), preview (true when there is a real preview image), status (local, remote, paused or fetching), progress (0 to 1 while fetching), canSave and canForward. Updates as downloads progress."),
        LoomFunction("control", ["id"], kind: .action, access: .app, summary: "The row's main action, as a click on the file icon: starts the download of a remote file, pauses a running one, resumes a paused one, and opens a downloaded file (the media viewer for images and videos, Quick Look for anything else, zooming from the row's element with id thumb_<id>)."),
        LoomFunction("finder", ["id"], kind: .action, access: .app, summary: "Shows the downloaded file in Finder."),
        LoomFunction("save", ["id"], kind: .action, access: .app, summary: "Asks where to save a copy of the file."),
        LoomFunction("forward", ["id"], kind: .action, access: .app, summary: "Opens the forward dialog for the file's message."),
        LoomFunction("goto", ["id"], kind: .action, access: .app, summary: "Opens the chat at the file's message."),
        LoomFunction("delete", ["id"], kind: .action, access: .app, summary: "Deletes the downloaded copy of the file from the cache. The message stays."),
        LoomFunction("clearRecent", kind: .action, access: .app, summary: "Clears the list of recently downloaded files. The files stay in the cache."),
    ])
}

extension LoomTelegramLibraries {
    public static let chatListChrome = LoomLibrary(name: "chatListChrome", summary: "The chat list chrome around the dialog rows: the folders tab strip, row context menus and swipe actions. A per-screen library: ChatListChromeLoomLibrary in ChatListUI. App-shipped screens only.", functions: [
        LoomFunction("miniAppMenu", ["id", "text"], kind: .action, access: .app, summary: "Shows the text context menu anchored to the Mini App button in the chat row."),
        LoomFunction("appearance", kind: .source, access: .app, summary: "Publishes a new revision when the chat list appearance changes."),
        LoomFunction("refreshCaptions", kind: .action, access: .app, summary: "Updates the chat list's native caption layouts for the current appearance."),
        LoomFunction("selectFolder", ["index"], kind: .action, access: .app, summary: "Opens the folder at index of the folders strip (0 is All Chats), as a click on a ChatListRevealView tab does."),
        LoomFunction("moveFolder", ["from", "to"], kind: .action, access: .app, summary: "Moves the folder at from to to in the account's folder order (updateChatListFiltersInteractively), as the legacy hold-and-drag resort of the folders strip does."),
        LoomFunction("folderMenu", ["index"], kind: .action, access: .app, summary: "Shows the context menu of the folder at index under the pointer: edit, share, mark as read, mute all, reorder, delete or the All Chats options, built by the chat list as the legacy strip does."),
        LoomFunction("menuPick", ["index"], kind: .action, access: .app, summary: "Runs the item picked from the last folder menu the strip sent to the screen as folderMenuItems (ui.menu records whose id is the index): the legacy ContextMenuItem handler. Folder menus whose items need a hover action, a custom title view, a key equivalent or a lock fall back to the legacy menu."),
        LoomFunction("emptyLink", ["id", "url"], kind: .action, access: .app, summary: "A link in the text of the empty chat list row id: \"filter\" opens the folder's settings, as ChatListEmptyRowItem's link does."),
        LoomFunction("createTopic", ["id"], kind: .action, access: .app, summary: "Opens the new topic screen of the forum whose empty topic list is the row id (ChatListEmptyRowItem Create Topic)."),
        LoomFunction("disableForum", ["id"], kind: .action, access: .app, summary: "Asks to turn topics off for the forum whose empty topic list is the row id, for its creator (ChatListEmptyRowItem)."),
        LoomFunction("bannerOpen", ["id"], kind: .action, access: .app, summary: "Runs the action of the chat list banner or notice row id, as a click on the legacy row does: the grace period, a custom text action, today's birthdays (gift), add your birthday (date picker), an active auction (bid or list), the shared folder update (join), the deprecated system notice (confirm hiding)."),
        LoomFunction("bannerClose", ["id"], kind: .action, access: .app, summary: "Dismisses the chat list banner or notice row id, as the close button of the legacy row does (grace, custom, birthdays, add birthday, shared folder update)."),
        LoomFunction("sessionAccept", ["id"], kind: .action, access: .app, sensitive: .signIn, summary: "Confirms the new login of the suspicious session card row id (SuspiciousAuthRowItem It's me)."),
        LoomFunction("sessionRevoke", ["id"], kind: .action, access: .app, sensitive: .sessions, summary: "Terminates the new login of the suspicious session card row id (SuspiciousAuthRowItem It's not me)."),
        LoomFunction("swipe", ["id", "action"], kind: .action, access: .app, summary: "Runs the swipe action of the chat row id, an option id from the row's swipeLeading or swipeTrailing records (ChatListChromeLoomLibrary.swipeOptions, legacy ChatListRowView reveal options): pin, unpin, mute, unmute, delete (asks first), read, unread, archive, unarchive (both fill), hide (fills), unhide, collapse, closeTopic, reopenTopic."),
    ])
}

extension LoomTelegramLibraries {
    public static let recentActions = LoomLibrary(name: "recentActions", summary: "A group's or channel's Recent Actions log and its filter sheet, bound to the chat that opened them. App-shipped screens only.", functions: [
        LoomFunction("admins", kind: .source, access: .app, summary: "Source: a record with ready (true), channel (true for a broadcast channel, false for a group), admins (the chat's administrators in the caller's order) and antiSpamBot (the configured bot when available, otherwise nil). Each peer record has id (the packed peer id as a string), title (the display name) and role (creator or member)."),
        LoomFunction("history", kind: .source, access: .app, summary: "Watches the chosen chat's Recent Actions log and returns status (loading, history, or empty), olderCursor (the oldest loaded event key when more events are available, or nil), and oldest-first integer keys for its hosted chat and service rows."),
        LoomFunction("searchButton", ["active"], kind: .source, access: .app, summary: "Updates the event log's toolbar button image and accessibility label between search and cancel as the native search band opens or closes."),
        LoomFunction("older", ["cursor"], kind: .source, access: .app, summary: "Requests the previous page for the given oldest event key while the fallback history remains near the top. Nil requests nothing."),
        LoomFunction("request", ["query", "selection"], kind: .action, access: .app, summary: "Reloads the recent actions for the current chat with the given search query and the event and administrator selection returned by the filter sheet. A nil selection uses the initial filters."),
        LoomFunction("latest", kind: .action, access: .app, summary: "Moves the event log to its newest end and keeps it there for the upcoming search or filter result."),
        LoomFunction("openFilters", ["selection"], kind: .action, access: .app, summary: "Loads the chat's administrators with cancellable progress, then opens the filter sheet with the current selection. Done replies to filtersApplied(selection). Cancelling leaves the log unchanged."),
        LoomFunction("showInfo", ["title", "text"], kind: .action, access: .app, summary: "Shows the titled one-button explanation of which events Recent Actions includes and how long they are retained."),
        LoomFunction("revealRows", ["expandedDeletions", "unhiddenMedia"], kind: .action, access: .app, summary: "Redisplays the loaded events with the specified groups of deleted messages expanded and the specified messages' hidden media revealed."),
        LoomFunction("verifyAge", kind: .action, access: .app, summary: "Starts Telegram's age verification prompt for a protected media item in this event log."),
        LoomFunction("openPeer", ["id"], kind: .action, access: .app, summary: "Pushes the profile of the participant whose packed peer id was tapped in a hosted event row."),
        LoomFunction("focusMessage", ["id"], kind: .action, access: .app, summary: "Opens the chat at the message or quoted text targeted by the hosted row callback, using the focus request id passed to the screen."),
        LoomFunction("playAudio", kind: .action, access: .app, summary: "Shows the inline player for the audio that a hosted event row just started playing."),
        LoomFunction("restoreAudio", kind: .action, access: .app, summary: "Updates the visible navigation audio header with the current inline player when Recent Actions appears."),
    ])
}

extension LoomTelegramLibraries {
    public static let aiStylePreview = LoomLibrary(name: "aiStylePreview", summary: "Reads the Telegram AI Editor style bound to the current preview and opens its author's Telegram profile.", functions: [
        LoomFunction("status", kind: .source, access: .app, summary: "Source: a record with limit, the configured maximum number of rewrite examples or nil if unset, and customSlugs, the account's custom AI Editor style slugs. Emits the limit immediately, then loads the account's styles once."),
        LoomFunction("example", ["index"], kind: .source, access: .app, summary: "Source: fetches the numbered rewrite example for the style bound to this preview. Emits a record with index and example, where example is nil if unavailable or a record with before and after text. Negative indexes make no request."),
        LoomFunction("openAuthor", ["handle", "username"], kind: .action, access: .app, summary: "Opens the style author's profile inside Telegram through the username resolver. Pass the displayed handle including @ and the username without it."),
    ])
}

extension LoomTelegramLibraries {
    public static let storyViewers = LoomLibrary(name: "storyViewers", summary: "Who viewed, reacted to, forwarded or reposted the story opened by the caller.", functions: [
        LoomFunction("story", kind: .source, access: .app, summary: "Publishes the opened story's viewer, reaction and forward counts (seen, reacted, forwarded), whether those counts exist (hasViews), and whether it is a channel story, restricts its audience, has passed the free viewer-history period, or belongs to a Premium account (channel, restricted, expired, premium)."),
        LoomFunction("page", ["mode", "sort", "query"], kind: .source, access: .app, summary: "Streams rows for everyone or contacts, sorted by reactions, reposts or recency, with the current search text. An empty sort uses the story's default. The record includes rows, the server's total and how many results have loaded before hiding private peers. A row carries its stable id, packed peer id, name, relative date, image and badge references, and current moderation menu flags."),
        LoomFunction("loadMore", kind: .action, access: .app, summary: "Requests the next page of viewers for the selected sort, audience and search."),
        LoomFunction("openStory", ["rowId"], kind: .action, access: .app, summary: "Opens the selected viewer's active stories from the row's avatar. Sends storyOpened(rowId) when the loading request finishes or the viewer has no active story to open."),
        LoomFunction("openRepost", ["rowId"], kind: .action, access: .app, summary: "Opens the specific repost shown in the selected row, starting the animation from its preview."),
        LoomFunction("openPremium", kind: .action, access: .app, summary: "Presents the dark Telegram Premium boarding screen with the story viewer history feature selected."),
        LoomFunction("updateViewer", ["peerId", "action", "event"], kind: .action, access: .app, summary: "Updates a viewer by packed peer id. Actions hide or show the account's stories to that viewer, delete a contact, block or unblock a user. On acceptance sends event with the localized notice key and the viewer's short name."),
    ])
}

extension LoomTelegramLibraries {
    public static let storyPrivacy = LoomLibrary(name: "storyPrivacy", summary: "The posting identity, audience and upload for the story that opened this screen.", functions: [
        LoomFunction("saved", kind: .source, access: .app, summary: "Loads a record with preferences (the saved sender, selected audience, peer id lists, forwardingDisabled and pin, or nil) and storyAudience (the edited story’s base audience and peer ids, or nil)."),
        LoomFunction("account", kind: .source, access: .app, summary: "Watches the personal account, available posting identities, close friend ids and permitted names, hidden peer ids, blocked peer ids and story caption limit."),
        LoomFunction("names", ["audiences"], kind: .source, access: .app, summary: "Watches the compact display names of the peer ids in the audience record, keyed by packed peer id."),
        LoomFunction("albums", ["peer"], kind: .source, access: .app, summary: "Watches the posting peer's public story albums as id/title records. An empty peer id disables the source."),
        LoomFunction("persist", ["privacy"], kind: .action, access: .app, summary: "Stores the posting preferences for the next story. Editing an existing story leaves these preferences alone."),
        LoomFunction("chooseSender", ["event", "selected"], kind: .action, access: .app, summary: "Opens the avatar menu for posting as the personal account or a channel and replies to event with the picked peer id."),
        LoomFunction("checkSender", ["event", "peer"], kind: .action, access: .app, summary: "Checks whether the peer can post a story. Replies to event with the peer id and available, boost or unavailable."),
        LoomFunction("openBoost", ["peer"], kind: .action, access: .app, summary: "Loads and opens the channel's story boost requirements."),
        LoomFunction("pick", ["event", "title", "selected"], kind: .action, access: .app, summary: "Opens the story audience contact picker, excluding bots. Replies to event with peer ids or nil when dismissed."),
        LoomFunction("loadBlocked", ["event"], kind: .action, access: .app, summary: "Loads every page of the story block list. Replies to event with the full peer id list, or nil and a failure flag if loading did not finish."),
        LoomFunction("saveList", ["event", "list", "ids"], kind: .action, access: .app, summary: "Replaces the friends or blocked list with the given ids. Replies to event with ok, failed or cancelled."),
        LoomFunction("emoji", ["id"], kind: .action, access: .app, summary: "Opens the emoji picker at the element id and inserts the chosen emoji into the story caption at its selection."),
        LoomFunction("submit", ["event", "privacy", "caption", "entities", "period", "albums"], kind: .action, access: .app, summary: "Edits, uploads or reposts the story using the chosen audience and posting options. Replies to event with a result code and, for the remaining-posts limit, the remaining count."),
        LoomFunction("cancel", kind: .action, access: .app, summary: "Cancels pending pickers and story preparation when the screen closes. Uploads already queued continue independently."),
    ])
}

extension LoomTelegramLibraries {
    public static let storyStealthMode = LoomLibrary(name: "storyStealthMode", summary: "The account's eligibility and cooldown for hiding story views.", functions: [
        LoomFunction("status", kind: .source, access: .app, summary: "Source: observes the account peer and the story configuration. Emits a record with isPremium (boolean), cooldownUntil (server timestamp in seconds, or nil when there is no cooldown) and timeDifference (seconds to add to time.now() to get the server clock)."),
        LoomFunction("openPremium", kind: .action, access: .user, summary: "Opens the Telegram Premium offer at the Stories Stealth Mode feature in dark appearance, keeping the Stealth Mode modal underneath it."),
    ])
}

extension LoomTelegramLibraries {
    public static let monetization = LoomLibrary(name: "monetization", summary: "Telegram sponsored messages and a peer’s Fragment rewards, withdrawals, transaction history, and advertising settings.", functions: [
        LoomFunction("adInfoRuns", ["text"], summary: "Parses the ad information markdown into ordered records with text and an optional link destination."),
        LoomFunction("showAdMenu", kind: .action, access: .app, summary: "Opens the native sponsored-message menu for the ad that opened this screen, including the advertiser information and reporting actions available for that message. The caller must supply the message and its chat interaction."),
        LoomFunction("revenue", ["amountEntry"], kind: .source, access: .app, summary: "Watches one peer's TON and Stars rewards and transaction history. Returns load status and skeletonCharts, peer type, balances (amount, text, positive, usd), graphs (title, chart: a StatsChart record with state and source), transaction rows (protected rows are capture-protected paid media), pagination, withdrawal settings, and advertising options. Does no work in the amount-entry modal."),
        LoomFunction("adControls", ["isChannel"], kind: .source, access: .app, summary: "For a channel, watches whether ads are restricted and resolves the boost level required to switch them off. Returns ready, restricted, level, and unlocked."),
        LoomFunction("openPromo", ["isBot"], kind: .action, access: .app, summary: "Shows the introduction to advertising rewards for this bot or channel."),
        LoomFunction("openAffiliate", kind: .action, access: .app, summary: "Pushes the Stars affiliate program for the peer whose revenue is shown."),
        LoomFunction("loadTransactions", ["currency"], kind: .action, access: .app, summary: "Requests the next page of this peer's TON or XTR transactions."),
        LoomFunction("openTransaction", ["id"], kind: .action, access: .app, summary: "Opens details for a transaction id from revenue. A Stars transaction opens from its tapped row."),
        LoomFunction("setAdsRestricted", ["restricted"], kind: .action, access: .app, summary: "Sets this channel's ad restriction when its boosts meet the required level."),
        LoomFunction("showAdBoosts", kind: .action, access: .app, summary: "Shows the channel boosts needed to disable ads for this channel."),
        LoomFunction("chooseWithdrawalAmount", ["event"], kind: .action, access: .app, summary: "Opens the Stars amount form for this peer's current balance. A confirmed amount replies to the named handler. Dismissal sends no result."),
        LoomFunction("checkWithdrawal", ["event", "progress"], kind: .action, access: .app, summary: "Checks the account's eligibility to withdraw rewards, behind the modal progress indicator when progress is true. Replies to the named handler with password, tooFresh, unknown (any other refusal), or none (no refusal)."),
        LoomFunction("authorizeWithdrawal", ["event", "amount"], kind: .action, access: .app, sensitive: .money, summary: "Opens the existing two-step password prompt to request the Fragment withdrawal URL. Pass nil for the full TON balance or a whole Stars amount. Successful authorization replies to the named handler with the URL."),
    ])
}

extension LoomTelegramLibraries {
    public static let folderSharing = LoomLibrary(name: "folderSharing", summary: "Reads and updates the chats and invite links in the shared folder modal.", functions: [
        LoomFunction("memberCounts", kind: .source, access: .app, summary: "Reads participant counts for the chats supplied to the shared folder modal. Returns a record keyed by packed peer ID as a string, with unknown counts omitted, and makes the supplied chat avatars available to the screen."),
        LoomFunction("links", kind: .source, access: .app, summary: "Watches the folder's invite links in display order. Each record has id (the link slug), title, url, chatCount and revoked. Pending deletions are hidden until their outcome is known."),
        LoomFunction("join", ["event", "peerIds"], kind: .action, access: .app, summary: "Joins the supplied chat IDs through the folder invitation or folder updates that opened this modal, with a cancellable progress overlay. Replies on event(error, folderId, name, joinedCount), where error is empty on success, folderId is nil for updates, and failures report generic, folders, sharedFolders, channels, inactiveChannels or cancelled."),
        LoomFunction("dismissUpdates", kind: .action, access: .app, summary: "Hides the pending chat suggestions for the folder that opened this updates modal, without joining any chats."),
        LoomFunction("remove", ["peerIds"], kind: .action, access: .app, summary: "Removes the folder that opened this modal and leaves the selected chats, identified by packed peer ID strings."),
        LoomFunction("createLink", ["event"], kind: .action, access: .app, summary: "Checks whether the shared folder can export an invite and creates one when eligible. Replies on event(error, linkId), with an empty error on success and a nil linkId when the editor must start without a link. Errors are generic, sharedFolders, sharedInvites, channels, inactiveChannels or someUserTooManyChannels."),
        LoomFunction("openLink", ["linkId"], kind: .action, access: .app, summary: "Opens the folder's invite editor for the matching link ID, or opens the editor without a link when the ID is nil. Editor changes update folderSharing.links."),
        LoomFunction("deleteLink", ["linkId", "event"], kind: .action, access: .app, summary: "Revokes the selected folder invite link after confirmation. Hides it while deleting, restores it if the request fails and replies on event(succeeded)."),
        LoomFunction("copyLink", ["linkId"], kind: .action, access: .app, summary: "Copies the full URL of the selected folder invite link to the Mac clipboard."),
        LoomFunction("showLimit", ["reason"], kind: .action, access: .app, summary: "Shows the folder sharing limit for folders, sharedFolders, sharedInvites or channels, or opens the inactive channel chooser for inactiveChannels."),
        LoomFunction("notify", ["title", "text"], kind: .action, access: .app, summary: "Shows the folder join or update completion notice with a title above its message."),
        LoomFunction("showFolder", ["folderId"], kind: .action, access: .app, summary: "Selects the newly joined folder in the account's chat list using the numeric folder ID returned by folderSharing.join."),
    ])
}

extension LoomTelegramLibraries {
    public static let paidPrice = LoomLibrary(name: "paidPrice", summary: "The attachment composer's paid media price dialog.", functions: [
        LoomFunction("maximum", kind: .source, access: .app, summary: "Source: the configured maximum number of Stars that the composer can charge to unlock media, or nil when there is no numeric limit in the app configuration."),
        LoomFunction("cancelled", kind: .action, access: .app, summary: "Notifies the composer that the user cancelled through the header X (call it from on closeButton() before ui.done()). Escape and clicks outside only dismiss."),
    ])
}

extension LoomTelegramLibraries {
    public static let premiumGifting = LoomLibrary(name: "premiumGifting", summary: "Premium gifts for the recipients supplied when this screen opened.", sensitive: .money, functions: [
        LoomFunction("catalog", kind: .source, access: .app, summary: "Returns ready, recipients (id, name, title and avatar image), products (months, amount in minor units, currency and StoreKit total when available), monthlyAmount for discount comparisons, boostsPerGift and perks (id, title, detail and icon). Preserves the account's recipient, offer and perk order."),
        LoomFunction("purchase", ["event", "months"], kind: .action, access: .app, summary: "Buys the selected duration for this screen's recipients. Uses App Store billing when the offer has a matching StoreKit product and Telegram checkout otherwise. Calls on event(status) with paid, cancelled, invoiceMissing, unknown, network, notAllowed, cantMakePayments or storeCancelled. Closing the gift screen cancels its pending work."),
        LoomFunction("openPerk", ["id"], kind: .action, access: .app, summary: "Prepares the details sheet for the Premium perk with this id, using the gift screen's Premium promo configuration. The document shows the sheet as Media(\"premiumGifting:perk:<id>\") and handles the perkClosed() event this action replies with when the sheet's own back button is pressed."),
        LoomFunction("celebrate", kind: .action, access: .app, summary: "Plays the gift confetti over the current window after payment succeeds."),
    ])
}

extension LoomTelegramLibraries {
    public static let desktopCapturer = LoomLibrary(name: "desktopCapturer", summary: "The Video Source window used to start sharing a screen, window or camera during a call.", functions: [
        LoomFunction("selection", kind: .source, access: .app, summary: "Watches the selected capture source and its permission. Returns nil when nothing is selected, or a record with id, kind (screen or camera) and available (whether macOS grants access)."),
        LoomFunction("defaultMuted", kind: .source, access: .app, summary: "Watches whether the call is muted, for the microphone's initial and externally updated state before the user changes it in the picker."),
        LoomFunction("permissionText", ["text"], access: .app, summary: "Formats the localized unavailable message into runs of plain or bold text and links in the call accent color. Each link carries its System Settings target."),
        LoomFunction("preview", ["id"], kind: .action, access: .app, summary: "Displays the selected source's live native preview while access is granted, or clears the preview for nil, an unavailable source or a stale id."),
        LoomFunction("saveMicrophone", ["on"], kind: .action, access: .app, summary: "Remembers whether the picker microphone is on. The call's live microphone changes only when sharing is accepted."),
        LoomFunction("openPermissionSettings", ["target"], kind: .action, access: .app, summary: "Opens macOS System Settings at Screen Recording for screen or Camera for camera. Other targets do nothing."),
    ])
}

extension LoomTelegramLibraries {
    public static let desktopCapture = LoomLibrary(name: "desktopCapture", summary: "The screen, window and camera strip of a group call's share window.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: ready, tiles [id, title, available (screen recording or camera access granted)] in camera, screen, window order, refreshed every 2 s (screens and windows) and 5 s (access), selected (the id of the chosen source, kept valid as sources come and go), and accent and secondary (#rrggbb ring colours of the call theme). A tile's live preview is Media(\"desktopCapture:<id>\")."),
        LoomFunction("select", ["id"], kind: .action, access: .app, summary: "Chooses the source with that id for sharing and remembers it as the default."),
    ])
}

extension LoomTelegramLibraries {
    public static let premiumBoarding = LoomLibrary(name: "premiumBoarding", summary: "The Telegram Premium promo page (also Telegram Business) for the source it was opened from.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Updates start when a subscription period is available. The record contains revision, source (business, business_standalone, grace_period, limited_gift, gift or other), isPremium, canPay, premiumColor, palette, perkOrder entries in configuration order [id, business], newPerks, and limits [channels, folders, pins, publicLinks, uploadBytes]. The optional gift gives sent, recipient, unclaimed and hasCode, with a display prefix, slug and longSlug or boundedLink at the UTF-16 limit. The header supplies hasEmojiStatus, font weights, sameBodyFont and optional giftLimit, statusName, linkedTitle, label, statusInfo and detail. Also includes periods [months, fullAmount, monthlyAmount for one and six months, discount], status spans, adsEnabled, page [id, animated] or nil, and dim."),
        LoomFunction("appeared", ["event", "close"], kind: .action, access: .app, summary: "Call from on appear(): opens the feature page the source asked for and replies on event() once the first content is shown. A purchase started from a feature page replies on close() when the page should close."),
        LoomFunction("openFeature", ["id", "months"], kind: .action, access: .app, summary: "Shows the detail page of the Premium or Business feature with this id over the page (Business settings open the feature's own screen instead) and clears its new badge. Months is the selected subscription period, used by the page's subscribe button."),
        LoomFunction("back", ["event"], kind: .action, access: .app, summary: "Closes the open feature page; when none is open, replies on event() so the screen can close."),
        LoomFunction("accept", ["event", "months"], kind: .action, access: .app, sensitive: .money, summary: "Activates the gift code or buys the subscription period with that many months (App Store or Telegram checkout); replies on event() when the page should close."),
        LoomFunction("copyLink", kind: .action, access: .app, summary: "Copies the full gift code link of this page to the clipboard."),
        LoomFunction("link", ["event", "target"], kind: .action, access: .app, summary: "Opens a link from the header or status text; replies on event() when it opened a chat and the page should close."),
        LoomFunction("restore", kind: .action, access: .app, summary: "Restores App Store purchases."),
        LoomFunction("toggleAds", ["on"], kind: .action, access: .app, summary: "Turns ads in channels on or off for this Premium account."),
    ])
}

extension LoomTelegramLibraries {
    public static let premiumFeatures = LoomLibrary(name: "premiumFeatures", summary: "The Premium feature pager. The host supplies the initial feature, available dimensions, acceptance model, theme colors, account limits and phone image dimensions. The document assembles the slides and draws the accept button. Native media renders the video demos and the stickers carousel.", functions: [
        LoomFunction("limitInfoSpans", ["info"], parameterTypes: ["string"], access: .app, summary: "Returns decorative link-color spans for a limit description using the app's link detector, or nil for plain text."),
        LoomFunction("back", kind: .action, access: .app, summary: "Closes the feature pager and returns to the page that opened it."),
        LoomFunction("accept", kind: .action, access: .app, summary: "Runs the subscribe or OK button the Premium page handed to the pager."),
    ])
}

extension LoomTelegramLibraries {
    public static let premiumPrivacy = LoomLibrary(name: "premiumPrivacy", summary: "Last Seen and read time privacy changes from the Premium privacy upsell.", functions: [
        LoomFunction("update", ["readTime"], kind: .action, access: .app, summary: "Shares the user's read time when readTime is true, or enables Last Seen for everyone otherwise. Shows the corresponding success notice."),
        LoomFunction("subscribe", kind: .action, access: .app, summary: "Opens the Premium boarding screen from the Last Seen upsell with features expanded."),
    ])
}

extension LoomTelegramLibraries {
    public static let channelAdmin = LoomLibrary(name: "channelAdmin", summary: "Editing one admin of a group or channel (the admin rights modal). Each open screen is bound to one chat and one member; every reply is a code, never text. App-shipped screens only.", functions: [
        LoomFunction("info", kind: .source, access: .app, summary: "Source: the chat and the member, as a record: ready (true once both are read), kind (\"broadcast\", \"supergroup\", \"forum\", \"group\" for a basic group, \"\" when the chat is unknown), creator (the account created the chat), canAddAdmins (the account may add admins), mine (the names of the account's own admin rights, nil when it has none), mask (the rights this kind of chat has, TelegramCore peerSpecific), baseMask (the broadcast or group rights without topics), groupMask (the group rights), inviteRestricted (members may not add members), title (the chat's title), guardBot (the chat's guard bot is this member, read once), admin [id (\"\" until the member is known), title, bot, guardBot (a bot that can process join requests), deleted, me (the member is the account)]. Right names: changeInfo, postMessages, editMessages, deleteMessages, banUsers, inviteUsers, pinMessages, addAdmins, anonymous, manageCalls, manageTopics, postStories, editStories, deleteStories, manageDirect, manageRanks, manageLinkedPeers, manageWelcomeMessages."),
        LoomFunction("update", ["event", "rights", "rank", "guardBot"], kind: .action, access: .app, summary: "Sets the member's admin rights (a list of right names; nil dismisses the admin) and rank, making the member the chat's guard bot when guardBot is true. Tells the presenter the new rights, then replies `on <event>(code)`: \"\" or an error code (notMemberCannotInvite, userBlocked, generic, notMutualContact, limitExceeded, botDoesntSupportGroups, tooMuchBots, tooMuchJoined, restricted, kicked)."),
        LoomFunction("addMember", ["event"], kind: .action, access: .app, summary: "Adds the member to the chat first (before making a non-bot an admin); replies `on <event>(code)`: \"\", or \"failed\" after showing the privacy-limited invite screen."),
        LoomFunction("joinRequests", ["event", "on"], kind: .action, access: .app, summary: "Turns join-request processing by this member (a guard bot) on or off for the chat. With an event, replies `on <event>(code)`: \"\" or \"failed\"; pass \"\" to send it without a reply."),
        LoomFunction("addGroupAdmin", ["event"], kind: .action, access: .app, summary: "Makes the member an admin of the basic group with the default rights; replies `on <event>(code)`: \"\" or \"failed\"."),
        LoomFunction("removeGroupAdmin", ["event"], kind: .action, access: .app, summary: "Removes the member from the basic group's admins and tells the presenter; replies `on <event>(code)`: \"\" or \"failed\"."),
        LoomFunction("upgrade", ["event", "rights", "rank", "guardBot"], kind: .action, access: .app, summary: "Turns the basic group into a supergroup behind the modal progress, sets the member's rights and rank there, waits for its admin list and tells the presenter; replies `on <event>(code)`: \"\", convert.tooManyChannels, convert.generic or an update error code."),
        LoomFunction("checkTransfer", ["event"], kind: .action, access: .app, summary: "Checks behind the modal progress whether ownership can go to the member; replies `on <event>(code)` with the error: requestPassword when the password is the only thing left, or generic, tooMuchJoined, authSessionTooFresh, twoStepAuthMissing, twoStepAuthTooFresh, invalidPassword, restricted, userBlocked, adminsTooMuch, userPublicChannelsTooMuch, limitExceeded, userLocatedGroupsTooMuch."),
        LoomFunction("upgradeForTransfer", ["event"], kind: .action, access: .app, summary: "Turns the basic group into a supergroup behind the modal progress before a transfer; the screen follows the new chat. Replies `on <event>(code)`: \"\", convert.tooManyChannels or convert.generic."),
        LoomFunction("transfer", ["event", "errors"], kind: .action, access: .app, summary: "Asks for the account password and transfers ownership to the member; errors maps checkTransfer codes to the texts the prompt shows. On success replies `on <event>()` and shows the success notice."),
        LoomFunction("twoStep", kind: .action, access: .app, summary: "Opens Two-Step Verification settings at the root of the main navigation."),
        LoomFunction("inactiveChannels", kind: .action, access: .app, summary: "Shows the inactive channels list for an account with too many channels to upgrade a group."),
    ])
}

extension LoomTelegramLibraries {
    public static let session = LoomLibrary(name: "session", summary: "Details and operations for the one active account session supplied when this device-details modal was opened. Available only to app-shipped screens.", sensitive: .sessions, functions: [
        LoomFunction("details", kind: .source, access: .app, summary: "Watches this session in the account's active sessions, using the original record while it is absent. Emits device, renamedDevice (nil unless the current device was renamed), displayName (the animated name for the current device), renamedWhileOpen (whether the local name changed while the modal was open), sticker (the animation asset name or nil), stickerRGB (the theme-adjusted RGB integer or nil), stickerKeyPaths (the ordered recolor paths), lastSeen (the header date), app, version, platform, system, official, ip, country, region, firstSignedAt and lastActive (localized date and time with seconds), secret, and calls."),
        LoomFunction("setAcceptance", ["event", "setting", "accepts"], kind: .action, access: .app, summary: "Updates whether this session accepts new secret chats (setting secret) or incoming calls (setting calls), with the account's progress overlay. Replies to on event(status) with success, error, or cancelled."),
        LoomFunction("reload", kind: .action, access: .app, summary: "Refreshes the account's active sessions from the server, for example to reconcile a cancelled or failed settings update."),
        LoomFunction("resolveLocation", ["event", "address"], kind: .action, access: .app, summary: "Looks up this session's displayed location by address and prepares a location preview. Replies to on event(found) with whether a preview is available."),
        LoomFunction("showLocation", kind: .action, access: .app, summary: "Presents the preview from the last successful resolveLocation call, consuming it."),
        LoomFunction("rename", ["source"], kind: .action, access: .app, summary: "Opens Rename Device, using the element with this id as the modal's animation source."),
        LoomFunction("terminate", ["event"], kind: .action, access: .app, summary: "Revokes the session with the account's progress overlay. Ask first with ui.confirm. Replies to on event(status) with success, freshReset, error, or cancelled."),
        LoomFunction("cancel", kind: .action, access: .app, summary: "Cancels this modal's pending session update, termination and location lookup and discards any unused location preview."),
        LoomFunction("close", ["noMorph"], parameterTypes: ["bool"], kind: .action, access: .app, summary: "Closes the session modal. Pass true to skip the morph animation."),
    ])
}

extension LoomTelegramLibraries {
    public static let sessions = LoomLibrary(name: "sessions", summary: "The account's active sessions list (Settings > Active Sessions). Available only to app-shipped screens.", sensitive: .sessions, functions: [
        LoomFunction("list", kind: .source, access: .app, summary: "Source: watches the account's active sessions and this device's custom name. Emits loaded, current (nil or a session record for this device, its title the renamed device when set), incomplete (sessions waiting for the 2-step password, newest first), others (the remaining sessions, newest first), hasOthers (more than one session exists), ttlDays (the auto-terminate period in days). A session record has id (the session hash as a string), icon (an Image name), title, app (app, version, platform and system on one line), location (ip and country), date (empty for this device, else the list date of its last activity) and current."),
        LoomFunction("preview", ["id"], kind: .action, access: .app, summary: "Opens the session details modal for the session with that id, morphing from the element with the same id."),
        LoomFunction("rename", ["source"], kind: .action, access: .app, summary: "Opens Rename Device, morphing from the element with this id."),
        LoomFunction("terminateOthers", ["event"], kind: .action, access: .app, summary: "Terminates every session except this one with the account's progress overlay. Ask first with ui.confirm. Replies to on event(status) with success, freshReset or error."),
        LoomFunction("setTtl", ["event", "days"], kind: .action, access: .app, summary: "Sets the inactivity period, in days, after which sessions end automatically, with the account's progress overlay. On failure reloads the sessions and replies to on event(status) with error; success otherwise."),
        LoomFunction("loadMore", kind: .action, access: .app, summary: "Reloads the active sessions from the server; call it from on loadMore(id)."),
    ])
}

extension LoomTelegramLibraries {
    public static let affiliate = LoomLibrary(name: "affiliate", summary: "The affiliate programs available to the peer whose program browser was opened, and its existing referral links.", functions: [
        LoomFunction("programs", kind: .source, access: .app, summary: "Publishes connected and suggested affiliate programs in server order. Suggested programs are grouped by the available sort keys (date, revenue and profitability). Rows contain id (the stable list key), peerId (a packed decimal string), title, avatar (an Image name), commission (permille), bonus (whole percent), months (2147483647 for lifetime), and linkURL (the matching referral URL, or nil). The connected list respects Hidden Chats visibility."),
        LoomFunction("loadMore", ["sort"], kind: .action, access: .app, summary: "Loads the next suggested affiliate programs page for the given sort key: date, revenue or profitability."),
        LoomFunction("openApp", ["peerId"], kind: .action, access: .app, summary: "Opens the Telegram profile of the Mini App bot for a program in the current browser."),
        LoomFunction("openProgram", ["sort", "rowId"], kind: .action, access: .app, summary: "Opens the join preview for the suggested affiliate program under the given sort key and row id, using that row as the animation source."),
        LoomFunction("openLink", ["linkId", "rowId"], kind: .action, access: .app, summary: "Opens the existing referral link preview for the given connected program id, using the clicked row id as the animation source."),
        LoomFunction("copyLink", ["linkId", "event"], kind: .action, access: .app, summary: "Copies the connected program's referral URL to the Mac clipboard. Calls the named event without arguments after copying."),
        LoomFunction("leave", ["linkId"], kind: .action, access: .app, summary: "Leaves the connected affiliate program and removes its referral link from the current list. Ask for confirmation first."),
    ])
}

extension LoomTelegramLibraries {
    public static let groupMessageModeration = LoomLibrary(name: "groupMessageModeration", summary: "The group message and reaction moderation modal. Its capabilities only operate on the messages and peers supplied when it was opened.", functions: [
        LoomFunction("options", kind: .source, access: .app, summary: "Source: selected message count, optional reaction author ID, group title, target IDs, resolved peer titles and channel permissions. Rights carry IDs, title keys and dependencies. Default bans are nil when unavailable."),
        LoomFunction("community", kind: .source, access: .app, summary: "Source: linked community ban permission, created and joined chat IDs, and resolved creator chats keyed by ID with titles and optional member counts."),
        LoomFunction("authorize", ["event", "title", "text", "button"], kind: .action, access: .app, summary: "Checks Lockdown Mode for destructive group moderation. Presents its drag confirmation when required and replies to event with allowed, cancelled or blocked."),
        LoomFunction("apply", ["event", "selection"], kind: .action, access: .app, summary: "Applies the confirmed selection of message or reaction deletion, author history and reaction cleanup, spam reporting, bans or partial restrictions, and an optional community ban. Rechecks Lockdown Mode before any mutation and replies to event with applied, cancelled or blocked."),
    ])
}

extension LoomTelegramLibraries {
    public static let businessLinks = LoomLibrary(name: "businessLinks", summary: "Telegram Business links to chat of the current account: short links that open a chat with the account and suggest a first message. App-shipped screens only.", functions: [
        LoomFunction("list", kind: .source, access: .app, summary: "Source: a record ready (false until the first load), limit (how many links the account may have, from the app configuration business_chat_links_limit, 5 by default) and items, one record per link in server order: link (the URL, also its id), name (the private name, \"\" when none), text (the suggested message as plain text, \"\" when none), spans (that message as Text spans: custom emoji, spoilers and underline from its entities; other styles are dropped, as the legacy row drew the message in plain grey 13 pt), clicks (how many times it was opened). Refreshes the list from the server when it starts and follows local renames, edits and deletions."),
        LoomFunction("me", kind: .source, access: .app, summary: "Source: live account data for building simple chat links. Returns ready (whether the account user is available), prefix and displayPrefix (e.g. https://t.me/ and t.me/), phone (number without +, empty when unavailable) and username (empty when absent)."),
        LoomFunction("create", ["event"], kind: .action, access: .app, summary: "Creates an empty business chat link with cancellable modal progress. Calls the event with (url, status). Status is created once the link is in the list, limit when the server rejects the link count, cancelled when progress is dismissed, or failed on another error. The URL is empty unless created."),
        LoomFunction("open", ["link"], kind: .action, access: .app, summary: "Opens the link's message editor chat. Saving the message there stores it on the server and shows the Preset message saved notice; its Edit Name button renames the link as businessLinks.rename does. Works while this screen is closed."),
        LoomFunction("rename", ["link"], kind: .action, access: .app, summary: "Shows the Link Name modal (business.linkname) prefilled with the link's name; Done stores the new name (an empty one removes it) on the server."),
        LoomFunction("remove", ["link"], kind: .action, access: .app, summary: "Deletes the link on the server and removes it from businessLinks.list at once. Ask first with ui.confirm."),
        LoomFunction("share", ["url"], kind: .action, access: .app, summary: "Opens the share sheet for url (a link to chat or one of the simple links from businessLinks.me)."),
        LoomFunction("copy", ["link"], kind: .action, access: .user, summary: "Copies the link URL to the clipboard."),
    ])
}

extension LoomTelegramLibraries {
    public static let passkeys = LoomLibrary(name: "passkeys", summary: "Lists and manages the sign-in passkeys for the account that opened this modal.", sensitive: .security, functions: [
        LoomFunction("initial", kind: .source, access: .app, summary: "Source: the passkeys supplied when the modal opened. Each record has id (credential id), name (device name), date (full localized creation date), and emojiId (the custom emoji file id, or nil)."),
        LoomFunction("limit", access: .app, summary: "Returns the maximum number of passkeys the server currently allows this account to create, or nil if the configuration supplies no number."),
        LoomFunction("create", ["attempt"], kind: .source, access: .app, summary: "Source: pass zero to stay idle or cancel. Increase attempt to fetch registration options, ask macOS to create the credential, then register it with Telegram. Publishes the attempt, status (created, cancelled, or failed), and the new passkey row on success. Closing the screen cancels any unfinished step."),
        LoomFunction("delete", ["request"], kind: .source, access: .app, summary: "Source: pass nil to stay idle or cancel. After confirmation, pass a record with the credential id and a new attempt number to revoke the passkey with cancellable progress. Publishes the same request with status deleted, cancelled, or failed."),
    ])
}

extension LoomTelegramLibraries {
    public static let suggestedPost = LoomLibrary(name: "suggestedPost", summary: "Balances, formatting and native actions for the suggested channel post terms editor.", functions: [
        LoomFunction("details", kind: .source, access: .app, summary: "Source: the destination chat title as peer and the account's live stars, starsNanos and ton balances as integers (whole Stars, fractional billionths of a Star and nanotons respectively). Each field is nil while unavailable."),
        LoomFunction("starsLabel", ["stars", "nanos", "withUnit"], access: .public, summary: "Formats the Stars offer from whole Stars and fractional billionths. Set withUnit to include the localized currency name used in the offer button."),
        LoomFunction("usdEstimate", ["amount"], access: .public, summary: "Formats an approximate dollar amount as a tilde followed by up to two decimal digits, with trailing zeros omitted."),
        LoomFunction("dateLabel", ["seconds"], access: .public, summary: "Formats the scheduled publication timestamp using Telegram's localized month, day and time pattern for suggested posts."),
        LoomFunction("pickDate", ["event", "title", "done", "reset"], kind: .action, access: .user, summary: "Opens the suggested post publication picker at the current time. Replies to event with the chosen timestamp or nil when the user picks the reset action. Pass an empty reset title to hide that action."),
        LoomFunction("topUp", ["currency", "amount", "shortfall"], kind: .action, access: .app, summary: "Opens the Stars purchase flow for the total offer amount or the TON deposit flow for the missing nanotons in this editor."),
    ])
}

extension LoomTelegramLibraries {
    public static let checkout = LoomLibrary(name: "checkout", summary: "The fiat payment form for the invoice passed to this checkout. Credentials stay with the payment service.", sensitive: .money, functions: [
        LoomFunction("form", kind: .source, access: .app, summary: "Loads the checkout form and watches edits made in child pickers. The record has status (loading, ready or failed), currency, prices (label and amount in minor units), tip (max and suggested amounts), merchant, terms (url and recurring), requestedFields (address, name, email and phone flags), info (named address components, name, email and phone), shippingOptionIds (nil when no options were provided), the selected shipping option (title and prices), and the selected method (title and version)."),
        LoomFunction("editInfo", ["field"], kind: .action, access: .app, summary: "Opens the invoice's shipping and contact form focused on address, name, email or phone. Updates checkout.form with the validated details when saved."),
        LoomFunction("pickShipping", kind: .action, access: .app, summary: "Opens the shipping options available for the currently validated address. Updates checkout.form when an option is selected."),
        LoomFunction("pickMethod", ["event"], kind: .action, access: .app, summary: "Opens the checkout's saved-card, new-card or payment-provider picker. Updates checkout.form when a method is selected. After receiving a new provider token, replies to event with the method version, canSaveCredentials and passwordMissing."),
        LoomFunction("saveMethod", ["version"], kind: .action, access: .app, summary: "Marks the newly selected provider token to be saved on successful payment, if it still matches version. Call after the customer opts in."),
        LoomFunction("prepare", ["event"], kind: .action, access: .app, summary: "Prepares credentials for the current method, reusing a valid saved-card password token when available. Replies to event with ready, password and the card title, liability and the merchant and provider names, or unavailable."),
        LoomFunction("password", ["event", "title", "description"], kind: .action, access: .app, summary: "Opens the existing two-step password prompt for the selected saved card, using the given title and description. Replies as checkout.prepare does after successful authorization, or retry on dismissal."),
        LoomFunction("submit", ["event", "tip", "acceptLiability"], kind: .action, access: .app, summary: "Submits the prepared checkout with the given tip in minor units, after any required provider notice was accepted. Replies to event with paid, verify and the provider URL, retry, or failed with the payment error code and any literal server message."),
        LoomFunction("verify", ["event", "url"], kind: .action, access: .app, summary: "Opens the payment provider's verification page for the submitted checkout. Replies to event with paid when it succeeds or retry when the customer dismisses it."),
        LoomFunction("linkRuns", ["text"], summary: "Splits text at links detected by Telegram. Each run has its text and optional resolved link."),
        LoomFunction("markdownRuns", ["text"], summary: "Parses rich Markdown into runs with literal text, optional weight and optional link."),
        LoomFunction("tipLabelWidths", ["labels"], summary: "Measures the suggested-tip labels in the checkout's native medium text font, in points."),
    ])
}

extension LoomTelegramLibraries {
    public static let paymentCard = LoomLibrary(name: "paymentCard", summary: "Card entry for the current checkout. Available only to the bundled app screen.", sensitive: .money, functions: [
        LoomFunction("formData", kind: .source, access: .app, summary: "Source: billing countries as records with ISO id and display title, and the current Gregorian month and two-digit year as month and year. The calendar updates on day and time zone changes."),
        LoomFunction("pickCountry", ["event", "title", "selected", "countries"], kind: .action, access: .app, summary: "Presents the searchable billing country selector over the card form. Countries have id and title fields. Choosing a country replies to event with its ISO id."),
        LoomFunction("tokenize", ["event", "id", "card"], kind: .action, access: .app, summary: "Exchanges a validated card for a provider token with the checkout's Stripe or SmartGlocal configuration and native progress. Card contains number as unspaced digits, month and year as two-digit strings, cvc, and optional name, country and zip. Replies to event with the request id, a title/data token record or nil, a displayable error string or nil, and whether the progress request was cancelled."),
        LoomFunction("cancel", kind: .action, access: .app, summary: "Disposes the outstanding card tokenization request and its progress presentation."),
    ])
}

extension LoomTelegramLibraries {
    public static let newPoll = LoomLibrary(name: "newPoll", summary: "Creating a new poll or quiz, or adding an option to an open poll in a Telegram chat. Per-screen capabilities bound to the target chat and draft media uploads.", functions: [
        LoomFunction("preset", kind: .source, access: .app, summary: "The target peer's isChannel flag and the optional isQuiz constraint supplied when the poll opened (nil allows either mode)."),
        LoomFunction("attachments", kind: .source, access: .app, summary: "Media by draft slot (description, solution or option id). Each record contains the media type (sticker, video, file, other or nil), hasFilePreview, hasThumbnail, the image or registered sticker resource name, uploading and progress (0...1)."),
        LoomFunction("filterText", ["kind", "text", "entities"], access: .public, summary: "Normalizes text typed or pasted into a poll or checklist field and adjusts rich-text entity UTF-16 ranges to match. kind is \"question\" (collapses runs of three or more newlines to two and strips leading newlines), \"singleLine\" (removes all line breaks), or \"task\" (strips leading and trailing line breaks). Returns a record [\"text\": filtered, \"entities\": adjusted]."),
        LoomFunction("formatDeadline", ["seconds", "pattern"], optional: 1, access: .public, summary: "Formats a poll deadline in Unix seconds using the supplied date pattern. The default is the localized NewPoll.DateFormat pattern."),
        LoomFunction("pickMedia", ["slot", "kind", "anchor"], kind: .action, access: .app, summary: "Starts attaching media to slot (\"description\", \"solution\" or an option id). kind is \"photoVideo\" (media file panel and upload), \"file\" (any file panel and upload), \"sticker\" (sticker picker popover anchored under element id anchor), or \"location\" (location modal and map thumbnail). Updates newPoll.attachments as preparation and upload progress."),
        LoomFunction("removeMedia", ["slot"], kind: .action, access: .app, summary: "Cancels any preparation or upload in progress for slot and removes its attached media from newPoll.attachments."),
        LoomFunction("pickEmoji", ["event", "field", "anchor"], kind: .action, access: .app, summary: "Opens the Telegram emoji picker popover anchored under element id anchor for text field id field. When an emoji or custom emoji is chosen, remembers any custom emoji file metadata for non-premium sending checks and replies on <event>(field, text, fileId), where fileId is the custom emoji id as a string or nil for standard emoji."),
        LoomFunction("pickCountries", ["event", "selected"], kind: .action, access: .app, summary: "Opens Telegram's country multi-selector pre-populated with selected (a list of ISO country id strings). When confirmed, replies on <event>(countries) with a list of [\"id\": code, \"name\": displayName] records."),
        LoomFunction("quizTooltip", ["optionIds", "text"], kind: .action, access: .app, summary: "Scans mounted quiz option rows in order and shows a delayed tooltip at the first fully visible option's radio button."),
        LoomFunction("focusedOption", ["ids"], access: .app, summary: "Returns synchronously the id from ids (a list of option element ids) whose text input currently holds keyboard focus in the screen's window, or \"\" when none is focused."),
        LoomFunction("send", ["event", "draft"], kind: .action, access: .app, summary: "Sends a new poll or quiz built from draft (question, questionEntities, description, descriptionEntities, options, mode, isAnonymous, explanation, explanationEntities, allowAddingOptions, allowRevoting, shuffleOptions, limitDuration, deadlineTimeout, deadlineDate, hideResults, restrictToSubscribers, limitByCountry, countries) together with the media stored in this session. Sanitizes non-premium custom emoji, runs any configured pre-send AI rewrite with glow on the question card (calling send again while rewriting cancels the rewrite and sends immediately), delivers the poll to the chat, and replies on <event>() once sent."),
        LoomFunction("addOption", ["option"], kind: .action, access: .app, summary: "Builds a TelegramMediaPollOption from option (id, text, entities) and any media attached to option.id, sanitizing non-premium custom emoji, and appends it to the open poll message that opened this modal."),
        LoomFunction("cancelRewrite", kind: .action, access: .app, summary: "Cancels any in-flight pre-send AI rewrite and dismisses its glow effect. Call before showing the discard confirmation or closing."),
    ])
}

extension LoomTelegramLibraries {
    public static let storageMedia = LoomLibrary(name: "storageMedia", summary: "The Media, Files, Music and Voice tabs of Storage Usage. Each embedded tab works with its own list of messages that have cached media on this device.", functions: [
        LoomFunction("items", kind: .source, access: .app, summary: "Publishes ready, editing and items for the tab. Items have id (message key), kind (gif, photo, video, voice, videoMessage, music or file), name (music title or file name when present), date, size (localized cached size), art (thumbnail image name), audio, instantVideo, playable (a grid tile with a play badge), spoiler and picked. They are sorted by cached size, largest first."),
        LoomFunction("select", ["id", "operation"], kind: .action, access: .app, summary: "With select, enters selection mode and selects the message. With toggle, reverses its selection while selection mode is active."),
        LoomFunction("dragSelection", ["columns", "tile", "selected"], kind: .action, access: .app, summary: "Sets the selection of the media tile currently under the drag pointer to selected, using the grid's column count and tile size."),
        LoomFunction("preview", ["id"], kind: .action, access: .app, summary: "Opens a media or graphic file in the gallery, or opens a document in Quick Look, with a transition from the item when visible."),
        LoomFunction("startAudio", ["id"], kind: .action, access: .app, summary: "Starts the selected music, voice or video message in the inline audio player when it is not already active."),
        LoomFunction("showInChat", ["id"], kind: .action, access: .app, summary: "Opens the source message in its chat or forum topic through the app's chat navigation."),
        LoomFunction("clear", ["id"], kind: .action, access: .app, summary: "Removes the message's local cached media after the screen confirms. Replies to on cleared(size) with the formatted size when a positive size was recorded."),
    ])
}

extension LoomTelegramLibraries {
    public static let boost = LoomLibrary(name: "boost", summary: "The channel or group whose boost progress is shown in this modal.", functions: [
        LoomFunction("status", kind: .source, access: .app, summary: "Returns level, count (total boosts), floor (current level threshold), next (next threshold or nil at the maximum), boosted (whether the account boosted this chat), and slots in account order. Each slot has its numeric id and a peerId string or nil if free. Updates after applying a boost."),
        LoomFunction("levelLabelWidth", ["title"], access: .app, summary: "Measures a localized 13-point medium level label so the progress meter can switch to white when the fill reaches the whole label."),
        LoomFunction("counterWidth", ["count"], access: .app, summary: "Measures the boost count badge including the lightning icon and horizontal padding so it can follow the fill without running off the ends."),
        LoomFunction("apply", ["slot"], kind: .action, access: .app, summary: "Applies the given free boost slot to this peer and refreshes the status. Runs on applied(success) when the request ends."),
        LoomFunction("reassign", kind: .action, access: .app, summary: "Opens the boost reassignment modal with slots the account currently uses on other chats."),
        LoomFunction("giveaway", kind: .action, access: .app, summary: "Opens the giveaway setup for the selected group or channel."),
        LoomFunction("openPeer", kind: .action, access: .app, summary: "Opens the selected group or channel as an additional chat, using the existing Lockdown navigation check. Close the boost modal before calling this."),
        LoomFunction("premium", kind: .action, access: .app, summary: "Opens Telegram Premium through the channel boost entry point for the selected peer."),
        LoomFunction("copyLink", kind: .action, access: .app, summary: "Copies the selected chat's complete boost link to the clipboard."),
        LoomFunction("celebrate", kind: .action, access: .app, summary: "Plays the boost confetti over the window after a successful boost."),
    ])
}

extension LoomTelegramLibraries {
    public static let share = LoomLibrary(name: "share", summary: "Peer, folder, community, forum topic and AI-target picker for sharing links, messages, contacts, stories and selecting chats. Per-screen capabilities bound to the ShareObject that opened the modal.", functions: [
        LoomFunction("folders", kind: .source, access: .app, summary: "Source: chat folder tabs shown below the search bar when the share object enables folders. Returns a record with ready (true once loaded), folders (list of records with id as integer and title as display string, including the AI Agents tab when AI targets exist), and defaultId (integer id of the initial folder)."),
        LoomFunction("defaults", kind: .source, access: .app, summary: "Source: resolves the share object's defaultSelectedIds into initial recipient tokens. Returns a record with ready (true once loaded) and selected (list of records with id as peer id string, title as compact display name, and countsTowardLimit as boolean)."),
        LoomFunction("items", ["query", "focused", "folderId", "destinationKind", "destinationPeerId", "destinationMonoforum", "multiple"], kind: .source, access: .app, summary: "Source: watches the visible rows for the current search query, focus state, active folder id, destination drill-down (\"\" at root, \"community\" for a community's child chats, or \"forum\" for a forum or monoforum's topics), and selection mode. Returns a record with ready, rows (each having id, kind as peer/secret/ai/separator/topic, peerId, threadId, aiId, avatar, topicMedia, title, tokenTitle, status, statusColor, badge, mark, markWidth, leftMark, trust, photoBadge, paidBadge, paidWidth, monoforum, selectable, separator, isCommunity, isForum, isMonoforum, premiumRequired, and countsTowardLimit), and communityChildren (map from community peer id string to list of child peer id strings)."),
        LoomFunction("copyLink", kind: .action, access: .app, summary: "Copies the share object's link to the clipboard when hasLink is enabled."),
        LoomFunction("premiumRequired", ["peerId"], kind: .action, access: .app, summary: "Shows the Telegram Premium required notice with its Learn More action for a peer that restricts incoming messages to Premium users and records the analytics blocker."),
        LoomFunction("limitReached", kind: .action, access: .app, summary: "Invokes the share object's selection limit reached handler (showing the Premium limit or configured alert)."),
        LoomFunction("sendToAI", ["event", "targetId", "comment"], kind: .action, access: .app, summary: "Delivers the share object's content and trimmed comment text to the AI target with integer targetId, then runs `on <event>()`."),
        LoomFunction("selectRecipient", ["event", "peerId", "threadId", "comment", "entities", "activation"], kind: .action, access: .app, summary: "Performs single-recipient delivery to peerId (and optional topic threadId string, empty when none) with rich comment text, entities and analytics activation name (rowAction, returnKey, sendButton, sendMenu). Replies `on <event>(status)` with \"done\", \"incomplete\", or \"failed\"."),
        LoomFunction("submit", ["event", "peerIds", "threadIds", "comment", "entities", "mode", "scheduleDate", "activation"], kind: .action, access: .app, summary: "Validates slow-mode limits and paid-message Stars fees (prompting confirmation and Stars top-up if needed), then delivers to peerIds (list of peer id strings) using threadIds (map of peer id string to topic thread id string), comment text, rich entities, delivery mode (normal, silent, schedule), optional scheduleDate Unix timestamp (0 when none), and analytics activation name. Replies `on <event>(result)` with a record containing status (done, blocked, cancelled, incomplete, error) and, when blocked, failedIds, target (token or comment), targetId and reason."),
        LoomFunction("pickScheduleDate", ["event"], kind: .action, access: .app, summary: "Opens Telegram's schedule message date picker and replies `on <event>(timestamp)` with the chosen Unix timestamp in seconds."),
        LoomFunction("showEmoji", ["event", "anchorId"], kind: .action, access: .app, summary: "Opens the emoji and custom-emoji picker popover anchored to element id anchorId. When the user picks an emoji, replies `on <event>(text, fileId)` where fileId is the custom emoji id string or empty for standard emoji."),
        LoomFunction("tooltip", ["anchorId", "text", "tokenId"], optional: 1, kind: .action, access: .app, summary: "Shows an anchored tooltip. For a token field, tokenId is the failed recipient's decimal peer ID."),
        LoomFunction("updateMentions", ["event", "comment", "entities", "selectedIds", "anchorId"], kind: .action, access: .app, summary: "Updates the @mention autocomplete popover above element id anchorId for selected group/supergroup peer ids. When a user picks a suggested peer, replies `on <event>(comment, entities)` with the updated comment text and rich entities."),
        LoomFunction("navigated", ["kind"], kind: .action, access: .app, summary: "Records forward picker navigation analytics for kind (forum, community, or back)."),
        LoomFunction("resetPending", kind: .action, access: .app, summary: "Cancels any in-flight recipient or premium-required check when selection, comment or destination changes."),
    ])
}

extension LoomTelegramLibraries {
    public static let storageUsage = LoomLibrary(name: "storageUsage", summary: "The Chats tab of Storage Usage: the chats that hold cached media, their selection for clearing, and clearing one chat. Per-screen capabilities bound to the Storage Usage screen's state.", functions: [
        LoomFunction("chats", kind: .source, access: .app, summary: "Source: a record with ready (true once the stats are known), editing (true while chats are being selected for clearing) and peers, a list of records id (the peer id as a string), title (the peer's display title, or nil for the account's own chat), avatar (an image name; the Saved Messages and Replies icons for those chats), size (the cached size, formatted), bytes (the cached size in bytes) and picked (true when selected), sorted by cached size, largest first."),
        LoomFunction("toggle", ["id"], kind: .action, access: .app, summary: "Selects or deselects the chat with this peer id, with all its cached messages, and starts the selection mode."),
        LoomFunction("open", ["id"], kind: .action, access: .app, summary: "Opens Storage Usage for the chat with this peer id."),
        LoomFunction("clear", ["id"], kind: .action, access: .app, summary: "Clears the cached media of the chat with this peer id (the screen asks first), hides the chat from the list and refreshes the statistics."),
    ])
}

extension LoomTelegramLibraries {
    public static let storageUsageScreen = LoomLibrary(name: "storageUsageScreen", summary: "The Storage Usage screen (Settings > Data and Storage > Storage Usage, or one chat's storage from it): the cache statistics on this device, the cache size limit, the Keep Media periods and the selection of chats and files for clearing. Per-screen capabilities bound to the open screen's state.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record ready (true once the statistics are known), peer (the chat's peer id as a string when the screen shows one chat, else \"\"), avatar (that chat's avatar image name), title (its name), cleared (true right after everything was cleared), hasStats (false when the chat has no cached media any more), total (cached bytes of the global or chat statistics), allTotal (cached bytes of all chats), device (the device's storage size in bytes, 0 when unknown), categories (records id: photos, videos, files, music, stickers, avatars, misc or stories, and bytes, for every category with cached media), limit (the maximum cache size in GB, 2147483647 for no limit), keep (the Keep Media period in seconds of privateChats, groups, channels and stories; 2147483647 is never), exceptions (the number of Keep Media exceptions of each of those), segments (true when the Chats, Media, Files, Music and Voice tabs have content), editing (true while chats and files are being selected for clearing), selecting (editing with at least one chat or file selected), selectedBytes (the cached bytes of the selection; -1 before the statistics are known), hasMessages (cached files are listed) and hasPeers (chats with cached media are listed)."),
        LoomFunction("size", ["bytes"], access: .app, summary: "Formats a byte count as the storage screens write it, in powers of 1000 with one decimal when it isn't whole: \"1.5 MB\", \"2 GB\"."),
        LoomFunction("textWidth", ["text", "maxWidth"], optional: 1, access: .app, summary: "The longest line in the storage usage caption, with **bold** parts in medium. When maxWidth is omitted, the caption is measured without a width constraint."),
        LoomFunction("headerText", ["title", "subtitle", "width", "appearance"], access: .app, summary: "Returns shaped title and subtitle spans, the spoken subtitle and the longest wrapped subtitle width for the global usage header."),
        LoomFunction("setEditing", ["on"], kind: .action, access: .app, summary: "Starts or ends the selection of chats and files for clearing; ending it deselects everything."),
        LoomFunction("clearAll", ["ids", "all"], kind: .action, access: .app, summary: "Clears the cached media of these categories (ids: photos, videos, files, music, stickers, avatars, misc, stories), in the open chat only for one chat's screen, ends the selection and refreshes the statistics. all: every category was selected, so the screen shows the cleared state and the home screen widgets' cache is cleared too. The screen asks first; when the refresh is done the screen gets `on refreshed(cleared)`."),
        LoomFunction("clearSelected", kind: .action, access: .app, summary: "Clears the selected chats and files (a chat's files that were deselected stay), hides them from the lists, ends the selection and refreshes the statistics. The screen asks first."),
        LoomFunction("scrollTop", kind: .action, access: .app, summary: "Scrolls the screen back to its top, animated."),
        LoomFunction("limit", ["gigabytes"], kind: .action, access: .app, summary: "Sets the maximum cache size: 5, 16, 32 or 2147483647 (no limit)."),
        LoomFunction("keepMedia", ["category", "seconds"], kind: .action, access: .app, summary: "Sets the Keep Media period of privateChats, groups, channels or stories: 86400, 604800, 2678400 or 2147483647 (forever)."),
        LoomFunction("exceptions", ["category"], kind: .action, access: .app, summary: "Opens the Keep Media exceptions of privateChats, groups or channels."),
    ])
}

extension LoomTelegramLibraries {
    public static let galleryThumbs = LoomLibrary(name: "galleryThumbs", summary: "The thumbnail strip in the open media gallery.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: the current strip snapshot with ordered items (id, image, protected), the selected thumbnail id or an empty string, a revision that advances on layout, and whether to animate the update."),
        LoomFunction("select", ["id"], kind: .action, access: .app, summary: "Selects a thumbnail by its id in the open gallery. Ignores ids that are no longer in the strip."),
    ])
}

extension LoomTelegramLibraries {
    public static let galleryControls = LoomLibrary(name: "galleryControls", summary: "The bottom overlay of the open media gallery: the author, the date and the buttons for the current item.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: the overlay as a record: phase (\"hidden\" before the gallery has opened, \"in\" while shown, \"out\" while it closes), entry (the current item's kind for the button rules: all, keep, ad, image, video, graphic, file, webVideo, none, photo, mediaRotate or media; noSave when it can't be saved, photoVideo when a profile photo is a video), canShare (sharing is allowed, set when the author loads), hasPeer, avatar (the author's image name), name (the author's title cut to 30 characters), author (the full title for VoiceOver), date (the localized date and time, empty for none), zoomIn and zoomOut (whether the item can zoom further)."),
        LoomFunction("openInfo", kind: .action, access: .app, summary: "Opens the author of the current item. Does nothing before the author has loaded."),
        LoomFunction("openMessage", kind: .action, access: .app, summary: "Closes the gallery and shows the current item's message in its chat."),
        LoomFunction("share", ["anchor"], kind: .action, access: .app, summary: "Shares the current item, or offers to share it or its whole album from a menu under the view with that id."),
        LoomFunction("more", ["anchor"], kind: .action, access: .app, summary: "Shows the gallery's actions menu (save, copy, go to message, delete, ...) under the view with that id."),
        LoomFunction("zoomIn", kind: .action, access: .app, summary: "Zooms the current item in."),
        LoomFunction("zoomOut", kind: .action, access: .app, summary: "Zooms the current item out."),
        LoomFunction("rotate", kind: .action, access: .app, summary: "Rotates the current item 90 degrees to the left."),
        LoomFunction("fastSave", kind: .action, access: .app, summary: "Saves the current item to the downloads folder without asking."),
        LoomFunction("dismiss", kind: .action, access: .app, summary: "Handles a click on the empty overlay: leaves full screen or closes the gallery."),
        LoomFunction("close", kind: .action, access: .app, summary: "Leaves full screen or closes the gallery (the VoiceOver close button)."),
    ])
}

extension LoomTelegramLibraries {
    public static let galleryVideo = LoomLibrary(name: "galleryVideo", summary: "The video player overlay inside the media gallery and its picture-in-picture window: transport controls, scrubber, volume, options menu, scrub preview, buffering indicator and sponsored-ad overlay.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: the video player overlay snapshot record: status (playing, paused or buffering), bufferingWhilePlaying, bufferingSample (debounced status and streamability), timestamp, duration, generationTimestamp, seekId, baseRate, volume (0 to 1), volumeIconWidth, bufferingRanges (list of [lower, upper] fractions), playback (record of duration, begin, offset, speed and seek while playing, or nil), controlsHidden, isControlsLimited, isPip, isPipMode, isFullscreen, videoRate, qualityCount, preferredQuality (nil for auto), qualityIconSizes, rateSize, previewFrame (sequence, width and height or nil), previewFraction, previewDuration, ad (authorId, title, attributed runs, sponsorInfo and additionalInfo or nil), adTextHeights, adDeadline, adPausedAt, adClock, adMinDuration, isPremium and premiumIsBlocked."),
        LoomFunction("playOrPause", kind: .action, access: .app, summary: "Toggles video playback between playing and paused, activates system media controls and dismisses any frame-step or live-scrub overlay."),
        LoomFunction("seek", ["timestamp"], kind: .action, access: .app, summary: "Seeks the video player to timestamp seconds and updates the displayed playback position immediately."),
        LoomFunction("setVolume", ["volume"], kind: .action, access: .app, summary: "Sets playback volume between 0 and 1, persists it to settings and updates the displayed volume immediately."),
        LoomFunction("scrubStart", kind: .action, access: .app, summary: "Starts live scrubbing on the progress bar: pauses playback if currently playing and hides the floating hover thumbnail preview."),
        LoomFunction("scrub", ["fraction", "live"], kind: .action, access: .app, summary: "Requests a preview frame at fraction (0 to 1) of the video duration. When live is true, updates the full-frame overlay preview and keeps playback paused; when false, updates the floating thumbnail preview above the scrubber."),
        LoomFunction("scrubEnd", ["live"], kind: .action, access: .app, summary: "Ends hover or live scrubbing: cancels pending preview frames, hides the floating preview when live is false, and resumes playback if live scrubbing had paused it."),
        LoomFunction("toggleFullscreen", kind: .action, access: .app, summary: "Enters or exits the borderless fullscreen video window."),
        LoomFunction("togglePip", kind: .action, access: .app, summary: "Enters Picture-in-Picture mode from the gallery or expands Picture-in-Picture back into the gallery."),
        LoomFunction("closePip", kind: .action, access: .app, summary: "Closes the Picture-in-Picture video window."),
        LoomFunction("showOptions", ["anchor"], kind: .action, access: .app, summary: "Shows the dark playback-speed slider and video-quality menu anchored to element id anchor while preventing control auto-hide."),
        LoomFunction("showAdMenu", ["anchor", "items", "event"], kind: .action, access: .app, summary: "Shows the dark sponsored-ad menu anchored to element id anchor. items are ui.menu records (title, id, icon, separator, wrap, items for a submenu); a pick runs `on <event>(id)`. While it is open the controls don't auto-hide and the ad countdown pauses: adDeadline moves later by the time the menu was open (legacy FireTimerControl.isPaused)."),
        LoomFunction("invokeAd", kind: .action, access: .app, summary: "Records a click on the active sponsored video ad and opens its target link."),
        LoomFunction("copyAdInfo", ["kind"], kind: .action, access: .app, summary: "Copies the active sponsored ad's sponsor info (kind sponsor) or additional info (kind additional) to the clipboard."),
        LoomFunction("showAdAbout", kind: .action, access: .app, summary: "Opens the About This Ad explanation modal."),
        LoomFunction("reportAd", kind: .action, access: .app, summary: "Starts the sponsored-ad reporting flow for the active ad message."),
        LoomFunction("disableAds", kind: .action, access: .app, summary: "Disables sponsored ad messages for a Telegram Premium account and dismisses the active ad overlay."),
        LoomFunction("showPremiumNoAds", kind: .action, access: .app, summary: "Opens the Telegram Premium onboarding sheet highlighting the No Ads feature."),
        LoomFunction("nextAd", kind: .action, access: .app, summary: "Dismisses the active sponsored ad and schedules the next ad message after the configured delay if another is queued."),
        LoomFunction("movePipWindow", ["dx", "dy", "ended"], kind: .action, access: .app, summary: "Moves the Picture-in-Picture window by pointer delta (dx, dy) during a background drag; ended true ends the drag (the PiP window snaps to a screen edge on mouse up itself)."),
    ])
}

extension LoomTelegramLibraries {
    public static let peerMedia = LoomLibrary(name: "peerMedia", summary: "The shared media page of a peer (S-454): which tabs exist, and the page controllers the host shows for them.", functions: [
        LoomFunction("tabs", kind: .source, access: .app, summary: "Tab ids in profile order, loaded, bot, channel, profile, initial and fallback. The shown mode supplies hasSearchablePage and searching. My Stories publishes myStoriesOnly and storySelecting. For messages, selected is the last observed count (nil outside selection), hasMessageSelection follows the current page, and reporting, canDelete and canForward come from the chat."),
        LoomFunction("select", ["mode"], kind: .action, access: .app, summary: "Tells the page which PeerMediaCollectionMode is shown so it can track the child controller and its search state."),
        LoomFunction("toggleSearch", kind: .action, access: .app, summary: "Opens or closes the shown tab's search, as the legacy search button and Cmd+F did (PeerMediaSearchable.toggleSearch); on the Members tab it opens the member picker and pushes the picked member's profile (searchGroupUsers)."),
        LoomFunction("search", ["query"], kind: .action, access: .app, summary: "Searches the shown tab for query (PeerMediaSearchable.setSearchValue with a focused SearchState)."),
        LoomFunction("toggleSelection", kind: .action, access: .app, summary: "Toggles selection in the My Stories child or the shared media page's ChatInteraction."),
        LoomFunction("forwardSelected", kind: .action, access: .app, summary: "Forwards the selected messages, or shows the forwarding restriction toast when the chat forbids it (MessageActionsPanelView's forward button)."),
        LoomFunction("deleteSelected", kind: .action, access: .app, summary: "Deletes the selected messages through the page's delete flow and its confirmations."),
        LoomFunction("more", kind: .action, access: .app, summary: "Opens the More menu at the bar button, as legacy editButton.contextMenu: the shown page's own menu items (gifts: its external arguments' items), the Stories tab's profile items, or Edit, which starts selecting."),
        LoomFunction("visible", ["shown"], kind: .action, access: .app, summary: "Tells the page it will appear (shown true: applies the screen-capture exclusion for secret and copy-protected chats) or has disappeared (shown false: closes the shown tab's search), as legacy PeerMediaController did."),
    ])
}

extension LoomTelegramLibraries {
    public static let peerCallChrome = LoomLibrary(name: "peerCallChrome", summary: "The state and actions of the one-to-one call document call.peer: name, status or timer with signal bars, status and microphone tooltips, the action buttons, invite and settings, the avatar and the background; the call state machine stays in PeerCallScreen, the video views and the Metal background and blob are hosted natively.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Publishes the call surface dimensions, backing scale, title and native text measurements, status or timerStart with reception, tooltips, participant avatars, and actions with their id, title, interaction and artwork availability. Includes isConference, supportsConferenceCalls, isActive, hideOutside, largeVideo, secretKey, keyRevealed, the peer avatar, Metal availability and backgroundColors."),
        LoomFunction("elapsed", ["timerStart"], kind: .source, access: .app, summary: "Emits whole elapsed seconds immediately and on each call second boundary; timerStart is seconds since 1970, or nil to stop ticking."),
        LoomFunction("participantTextSize", ["text"], access: .app, summary: "Measures the participant label with the call's medium text font and returns its width and height."),
        LoomFunction("captions", kind: .source, access: .app, summary: "Publishes the latest caption text for the private call, with speakers on separate lines."),
        LoomFunction("captionLayout", ["text", "width", "height"], access: .app, summary: "Measures the most recent caption lines within the available bounds and returns their dimensions, visible text and shaped text spans."),
        LoomFunction("action", ["id"], kind: .action, access: .app, summary: "Runs the call action button id (end, redial, accept, mute, screencast, video) exactly as the legacy button: the closure the call state attached to it."),
        LoomFunction("settings", kind: .action, access: .app, summary: "Opens the in-call audio and video settings."),
        LoomFunction("invite", kind: .action, access: .app, summary: "Opens the peer picker to add people, upgrading the call to a conference."),
        LoomFunction("toggleSecretKey", ["fromKey"], optional: 1, kind: .action, access: .app, summary: "Shows or conceals the current call's encryption verification key and its explanation. Pass true when the user presses the key itself."),
    ])
}

extension LoomTelegramLibraries {
    public static let peerCallVideo = LoomLibrary(name: "peerCallVideo", summary: "The videos of the one-to-one call document call.peer: the full-window and picture-in-picture video views (hosted Media, drawn by the call's own renderers) and the dimmed dark backdrop under the full-window one.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record of width, height (the window), duration (seconds the next layout animates with the TGUIKit spring, 0 to jump), corner (topLeft, topRight, bottomLeft or bottomRight: where the small video sits) and videos (the large video first, then the small one). Each video has a stable id, a small flag, and resolution (display width and height after rotation, or null before metrics arrive)."),
        LoomFunction("swap", ["id"], kind: .action, access: .app, summary: "Swaps the small and the large video after a click on the small video id, as the legacy video view's click handler."),
        LoomFunction("snap", ["corner"], kind: .action, access: .app, summary: "Moves the small video to corner (topLeft, topRight, bottomLeft or bottomRight) after a drag and lays the window out with the TGUIKit spring over 0.35 s."),
    ])
}

extension LoomTelegramLibraries {
    public static let suggestPost = LoomLibrary(name: "suggestPost", summary: "Direct messages settings of the channel that opened the screen: whether members can message it and the price of a message in Stars.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: the channel's direct-messages settings as a record: ready (true once loaded), enabled (direct messages are on), stars (the price of one message, 500 when unset), maximumStars (the highest price the app configuration allows) and commission (the channel's share in percent as display text, e.g. \"85\")."),
        LoomFunction("usd", ["stars"], summary: "Formats what the channel earns for stars Stars at its commission as a USD amount without the currency sign (\"0.55\")."),
        LoomFunction("save", ["enabled", "stars"], kind: .action, access: .app, summary: "Saves the channel's direct-messages settings: enabled turns them on or off, stars is the price of one message (0 makes messages free)."),
    ])
}

extension LoomTelegramLibraries {
    public static let affiliateStart = LoomLibrary(name: "affiliateStart", summary: "The affiliate program setup of the bot that opened the screen: the current program, starting or updating it, ending it.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: the setup as a record: ready, commission (the slider position 0-1000 the screen starts from), minCommission and minDuration (an existing program can only be raised: the lowest slider position and months allowed, 0 without a program), duration (months, 2147483647 for lifetime), hasProgram (a program exists) and ending (it is already being ended)."),
        LoomFunction("apply", ["event", "commission", "duration"], kind: .action, access: .app, summary: "Starts or updates the program with commission (the slider position 0-1000, mapped to 1-90 %) and duration (months, 2147483647 for lifetime): shows the legacy confirmation with the commission and duration table, saves the program, shows the started toast and runs `on <event>()`. While a previous program is still ending it shows when a new one can start instead."),
        LoomFunction("apply", ["commission", "duration"], kind: .async, access: .app, summary: "Async form of affiliateStart.apply: shows the confirmation table, saves the program and resolves to true, or resolves to false when cancelled or delayed."),
        LoomFunction("end", kind: .action, access: .app, summary: "Ends the bot's affiliate program and shows the program-ended toast."),
        LoomFunction("viewExisting", kind: .action, access: .app, summary: "Opens the demo list of existing affiliate programs."),
    ])
}

extension LoomTelegramLibraries {
    public static let discussion = LoomLibrary(name: "discussion", summary: "Manages the group that hosts discussion for a broadcast channel.", functions: [
        LoomFunction("available", kind: .source, access: .app, summary: "Lists the packed peer IDs of the groups the channel can link, in server order. IDs are decimal strings."),
        LoomFunction("linked", kind: .source, access: .app, summary: "Watches the linked peer. The record contains id (a packed decimal peer ID, or an empty string), channel (whether the linked peer is a broadcast channel), and canUnlink (whether the account can pin messages in the channel)."),
        LoomFunction("wordPrefix", ["title", "query"], access: .app, summary: "Tests whether the query starts the title or a space-delimited word in it, ignoring case."),
        LoomFunction("confirmLink", ["group"], kind: .action, access: .app, summary: "Opens the discussion-link confirmation for a candidate group ID. On acceptance sends linkAccepted(group) to the screen."),
        LoomFunction("createGroup", ["title"], kind: .action, access: .app, summary: "Opens the group creation screen with the suggested title. Sends groupCreated(group) once the user creates a group."),
        LoomFunction("setLink", ["channel", "group", "makeHistoryVisible"], kind: .action, access: .app, summary: "Sets the channel's discussion group, or unlinks it if group is empty. Upgrades basic groups and, when requested, makes history visible first. Sends linkFinished(result, channel, group), carrying the upgraded group ID when available. Results: applied, unchanged, privateHistory, noPermission, channelLimit, or error."),
        LoomFunction("inactiveChannels", kind: .action, access: .app, summary: "Shows inactive channels the account can leave to free capacity for a group upgrade."),
        LoomFunction("openLinkedChat", ["id"], kind: .action, access: .app, summary: "Pushes the linked chat as a secondary chat screen above these settings."),
    ])
}

extension LoomTelegramLibraries {
    public static let businessTimezones = LoomLibrary(name: "businessTimezones", summary: "The time zone picker for Telegram Business hours, bound to the list and current selection supplied when the picker opens.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a snapshot with ready (true once supplied), timezones (the supplied zones in display order) and selected (the original selection, which may be outside the list). Each zone is a record with id (the server's time zone identifier), title (the display name) and utcOffset (signed seconds from UTC). The picker returns the offset and its localized utc label."),
    ])
}

extension LoomTelegramLibraries {
    public static let messagesPrivacy = LoomLibrary(name: "messagesPrivacy", summary: "Controls who can send the current account private messages and what fee applies.", functions: [
        LoomFunction("initial", kind: .source, access: .app, summary: "Reads the settings supplied by the caller and the account's configuration. Returns selection (mode is everyone, contacts, or paid, with price and nanos), premium, contactsAvailable, paidAvailable, maximum (Stars), commission (parts per thousand), and exceptionCount (users covered by the fee exceptions)."),
        LoomFunction("openExceptions", ["event", "title"], kind: .action, access: .app, summary: "Pushes the fee exception peer list with the given title. Each edit sends event(count, changed), where count includes the members of selected groups and changed compares the current exceptions with those supplied when the screen opened."),
        LoomFunction("editPrice", ["event", "maximum", "commission"], kind: .action, access: .app, summary: "Opens the message fee editor, with maximum in Stars and commission in parts per thousand. If accepted, sends event(price) with the new whole-Star fee. Cancelling sends no reply."),
        LoomFunction("save", ["selection"], kind: .action, access: .app, summary: "Persists changes to the incoming message setting and fee exceptions and notifies the caller. Pass a record with mode (everyone, contacts, or paid), and price and nanos for a paid selection. The fee exceptions come from the peer list opened by this screen."),
        LoomFunction("stars", ["count"], access: .public, summary: "Formats a whole number of Stars with grouped digits and the localized currency label."),
        LoomFunction("usdAmount", ["amount"], access: .public, summary: "Formats the approximate dollar amount used in the message fee screen, with up to two fractional digits and without a currency symbol."),
        LoomFunction("priceInput", ["text", "maximum"], access: .public, summary: "Reads a string of ASCII digits as a whole-Star price. Returns nil for empty or invalid text and maximum plus one if the input overflows."),
    ])
}

extension LoomTelegramLibraries {
    public static let featuredStickers = LoomLibrary(name: "featuredStickers", summary: "Trending sticker sets offered to the current account, as Settings shows them.", functions: [
        LoomFunction("packs", kind: .source, access: .app, summary: "Source: a record with ready, items in server order, and installedIds keyed by collectionKey. Each item has id (decimal string), collectionKey (namespace and ID), title, shortName, count, and thumbnail (a Media source name or an empty string). Refreshes when the trending list or the installed sets change."),
        LoomFunction("open", ["shortName"], kind: .action, access: .app, summary: "Opens the sticker set preview modal for the set with this short name, where the user can add or remove it."),
    ])
}

extension LoomTelegramLibraries {
    public static let archivedStickers = LoomLibrary(name: "archivedStickers", summary: "Archived sticker sets of the current account, as Settings shows them.", functions: [
        LoomFunction("packs", kind: .source, access: .app, summary: "Source: nil while the archive loads, then a record with items in server order and installedIds and removingIds keyed by collectionKey. Each item has id (decimal string), collectionKey (namespace and ID), title, shortName, count, and thumbnail (a Media source name or an empty string). Refreshes after a removal and when installed sets change."),
        LoomFunction("open", ["shortName"], kind: .action, access: .app, summary: "Opens the sticker set preview modal for the set with this short name."),
        LoomFunction("remove", ["id"], kind: .action, access: .app, summary: "Removes the archived set with this id from the account for good and drops it from the list. Ask the user first with ui.confirm."),
    ])
}

extension LoomTelegramLibraries {
    public static let blockedPeers = LoomLibrary(name: "blockedPeers", summary: "The users and chats the current account has blocked, as Privacy and Security lists them.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record with ready, loading (a page is loading), canLoadMore, ids (the blocked peer ids as strings, in server order, without chats hidden by Hidden Chats; pass them to peers.get) and removing (ids being unblocked right now). Updates as pages load and peers are unblocked."),
        LoomFunction("loadMore", kind: .action, access: .app, summary: "Loads the next page of blocked peers when there is one."),
        LoomFunction("open", ["id"], kind: .action, access: .app, summary: "Opens the profile of the blocked peer with this id."),
        LoomFunction("unblock", ["id"], kind: .action, access: .app, summary: "Unblocks the peer with this id; it is listed in removing until the server answers, and an error notice is shown when it fails."),
    ])
}

extension LoomTelegramLibraries {
    public static let installedStickers = LoomLibrary(name: "installedStickers", summary: "The Stickers and Emoji settings of the current account: installed sticker sets, suggestion and playback preferences, the quick reaction.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record with ready, suggest (\"all\", \"installed\" or \"none\": stickers suggested by emoji), loop (loop animated stickers), dynamicOrder (recently used sets first), featuredCount (trending sets offered), featuredUnread (unread trending sets, -1 while loading), hasEmoji (custom emoji sets are installed), quick (the quick reaction as a Media name, empty when none), quickLabel (its emoji for VoiceOver) and packs, the installed sticker sets in order, each with id (decimal string), title, shortName, count and thumbnail (a sticker: Media name or empty). Updates on every change."),
        LoomFunction("setSuggest", ["mode"], kind: .action, access: .app, summary: "Sets which stickers are suggested by emoji: all, installed or none."),
        LoomFunction("setLoop", ["on"], kind: .action, access: .app, summary: "Turns looping of animated stickers on or off."),
        LoomFunction("toggleDynamicOrder", kind: .action, access: .app, summary: "Flips the dynamic pack order preference."),
        LoomFunction("openFeatured", kind: .action, access: .app, summary: "Pushes the Trending Stickers screen."),
        LoomFunction("openArchived", kind: .action, access: .app, summary: "Pushes the Archived Stickers screen with the archived list this screen has prefetched."),
        LoomFunction("openCustomEmoji", kind: .action, access: .app, summary: "Pushes the Custom Emoji screen."),
        LoomFunction("setupQuickReaction", ["anchor"], kind: .action, access: .app, summary: "Shows the quick reaction picker popover under the element with id anchor; a pick becomes the quick reaction (custom emoji need Premium, otherwise the Premium offer is shown)."),
        LoomFunction("openPack", ["shortName"], kind: .action, access: .app, summary: "Opens the sticker set preview modal for the set with this short name."),
        LoomFunction("removePack", ["id"], kind: .action, access: .app, summary: "Archives the installed sticker set with this id. Ask the user first with ui.confirm."),
        LoomFunction("movePack", ["id", "referenceId", "after"], kind: .action, access: .app, summary: "Moves the installed set id next to referenceId (after it when after is true, else before it) and syncs the order."),
    ])
}

extension LoomTelegramLibraries {
    public static let webSessions = LoomLibrary(name: "webSessions", summary: "Websites the current account logged in to with Telegram.", sensitive: .sessions, functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record with ready, loading, count (all sessions the server reports) and items, the connected websites without bots hidden by Hidden Chats or disconnected here. Each item has id (the session hash as a string), title (the bot's name), avatar (an image name for the bot's photo), domain, browser, platform, ip, region and date (when it was last active, formatted). Updates as sessions change."),
        LoomFunction("remove", ["id"], kind: .action, access: .app, summary: "Disconnects the website session with this id behind the progress overlay; it leaves the list on success and an error notice is shown on failure. Ask the user first with ui.confirm."),
        LoomFunction("removeAll", kind: .action, access: .app, summary: "Disconnects every website behind the progress overlay; an error notice is shown on failure. Ask the user first with ui.confirm."),
    ])
}

extension LoomTelegramLibraries {
    public static let generalSettings = LoomLibrary(name: "generalSettings", summary: "The General settings page: app-wide preferences stored on this Mac (spelling, emoji, tabs, menu bar, copy formatting, Force Touch, send key, peer IDs).", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record with ready and the current values: liteMode, spellWhileTyping, spellGrammar, spellAuto, emojiReplacements, predictEmoji, bigEmoji, showAssistant (the assistant tab replaces Contacts), contactsTab, callsTab, statusBar, previewChats, rtf, largePhotos, forceTouch (reply, edit, forward, react or previewMedia), sending (enter or cmdEnter), profileId, plugins (the Plugins row is shown) and loomDeveloper (the Loom Developer row is shown: every build except the App Store one). Updates after every change."),
        LoomFunction("toggle", ["field"], kind: .action, access: .app, summary: "Flips one boolean preference named as in the state record (spellWhileTyping, spellGrammar, spellAuto, emojiReplacements, predictEmoji, bigEmoji, contactsTab, callsTab, statusBar, previewChats, rtf, largePhotos, profileId)."),
        LoomFunction("setForceTouch", ["action"], kind: .action, access: .app, summary: "Sets the Force Touch action: reply, edit, forward, react or previewMedia."),
        LoomFunction("setSending", ["key"], kind: .action, access: .app, summary: "Sets the send key: enter or cmdEnter (reports the change to analytics)."),
        LoomFunction("open", ["page"], kind: .action, access: .app, summary: "Pushes a related settings page: liteMode (Power Saving), shortcuts (Keyboard Shortcuts) or calls (Call Settings); plugins opens the plugin manager and loomDeveloper the Loom Developer window."),
    ])
}

extension LoomTelegramLibraries {
    public static let dataStorage = LoomLibrary(name: "dataStorage", summary: "The Data and Storage settings page of the current account.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record with ready, storage and network (formatted usage, empty under 1 MB or while counting), autoDownload, photo, video and file (records with privateChats, groups and channels flags and a formatted size limit or empty string), resetEnabled (the auto-download settings differ from the defaults), folder (the download folder path), autoplayGifs, autoplayVideos, proxy (disabled, socks5, mtp or web), canSensitive and sensitive (18+ content), exportTitle and exportInfo (the full export row). Also turns 18+ content on when an external age verification finishes."),
        LoomFunction("speech", kind: .source, access: .app, summary: "Watches the on-device speech catalog, download status and voice transcription preference for this account."),
        LoomFunction("refreshSpeech", kind: .action, access: .app, summary: "Refreshes the on-device speech model catalog."),
        LoomFunction("setSpeechAutoDetect", ["on"], parameterTypes: ["bool"], kind: .action, access: .app, summary: "Sets automatic speech language detection."),
        LoomFunction("setSpeechVoice", ["on"], parameterTypes: ["bool"], kind: .action, access: .app, summary: "Sets the account's local voice transcription preference."),
        LoomFunction("setSpeechLanguage", ["language", "on"], parameterTypes: ["string", "bool"], kind: .action, access: .app, summary: "Changes the set of manually selected speech languages."),
        LoomFunction("downloadSpeechModel", ["language"], parameterTypes: ["string"], kind: .action, access: .app, summary: "Requests the speech model covering a language and its dependencies."),
        LoomFunction("deleteSpeechModels", kind: .action, access: .app, summary: "Deletes installed speech models after confirmation."),
        LoomFunction("refreshUsage", kind: .action, access: .app, summary: "Recounts storage and network usage for the state record."),
        LoomFunction("open", ["page"], kind: .action, access: .app, summary: "Opens storage (Storage Usage), network (Network Usage), proxy (the proxy list) or export (the full account export)."),
        LoomFunction("openCategory", ["kind"], kind: .action, access: .app, summary: "Pushes the auto-download settings of photo, video or file; changes there are saved."),
        LoomFunction("setAutoDownload", ["on"], kind: .action, access: .app, summary: "Turns automatic media download on or off."),
        LoomFunction("reset", kind: .action, access: .app, summary: "Restores the default auto-download settings. Ask the user first with ui.confirm."),
        LoomFunction("selectFolder", kind: .action, access: .app, summary: "Asks for a new download folder in an open panel and saves it."),
        LoomFunction("setAutoplayGifs", ["on"], kind: .action, access: .app, summary: "Turns autoplay of GIFs on or off."),
        LoomFunction("setAutoplayVideos", ["on"], kind: .action, access: .app, summary: "Turns autoplay of videos on or off."),
        LoomFunction("setSensitive", ["on"], kind: .action, access: .app, summary: "Shows or hides 18+ content; turning it on asks for age confirmation or verification first, as the server requires."),
    ])
}

extension LoomTelegramLibraries {
    public static let customEmoji = LoomLibrary(name: "customEmoji", summary: "Installed custom emoji packs for the current account and the Mac's animated emoji suggestion preference.", functions: [
        LoomFunction("packs", kind: .source, access: .app, summary: "Watches installed custom emoji packs in their current order. Returns ready (true after the first snapshot) and items, a list of records with id (decimal string), title, shortName (the pack's Telegram link name), count (the stored item count), and thumbnail (a Media source name or an empty string)."),
        LoomFunction("suggestion", kind: .source, access: .app, summary: "Reads whether the Mac is set to suggest animated emoji while composing messages."),
        LoomFunction("setSuggestion", ["on"], kind: .action, access: .app, summary: "Saves whether the Mac should suggest animated emoji while composing messages."),
        LoomFunction("openPack", ["shortName"], kind: .action, access: .app, summary: "Opens the Telegram preview of a custom emoji pack identified by its link name."),
        LoomFunction("removePack", ["id"], kind: .action, access: .app, summary: "Removes the installed custom emoji pack with this decimal-string ID from the current account. Ask for confirmation before calling."),
        LoomFunction("movePack", ["id", "reference", "after"], kind: .action, access: .app, summary: "Moves an installed custom emoji pack identified by decimal-string id before the reference pack, or after it when after is true. Saves the new order and schedules synchronization with Telegram."),
    ])
}

extension LoomTelegramLibraries {
    public static let chatExport = LoomLibrary(name: "chatExport", summary: "The chat history export settings for the chat that opened this screen.", functions: [
        LoomFunction("pickFolder", ["event"], kind: .action, access: .app, summary: "Opens the Mac folder picker for the export destination. On selection, runs on <event>(folder) with a record containing the selected directory path. Cancelling sends no reply."),
        LoomFunction("pickDay", ["event", "row", "current"], kind: .action, access: .app, summary: "Opens the date-only calendar attached to the given date-range row. Pass the current selection's Unix timestamp in seconds, or nil to open at today. Replies to event with a record containing start (the selected local day's start), next (the next local day's start) and title (the localized medium date). Both timestamps are in Unix seconds."),
        LoomFunction("start", ["media", "megabytes", "path", "from", "until", "encrypted"], kind: .action, access: .app, summary: "Starts exporting the chat that opened the screen. media is the list of selected export media row IDs, megabytes is the file size limit (-1 for unlimited), path is the destination directory, from and until are optional Unix timestamps in seconds (inclusive and exclusive, respectively), and encrypted enables password protection."),
    ])
}

extension LoomTelegramLibraries {
    public static let webbotShareMessage = LoomLibrary(name: "webbotShareMessage", summary: "Previews a message prepared by a Telegram Mini App and lets the user choose which chats to send it to.", functions: [
        LoomFunction("preview", kind: .source, access: .app, summary: "Provides the preview data as a record with bot, the display name of the Mini App's bot. The message itself is rendered by the screen's native media host."),
        LoomFunction("pickChats", ["event"], kind: .action, access: .app, summary: "Opens the chat picker for the prepared message. Replies to event with true when the send is fully accepted and false when it fails, is partially accepted, cannot be verified, or is cancelled."),
        LoomFunction("cancel", kind: .action, access: .app, summary: "Cancels the prepared-message preview and closes its chat picker if it is still open."),
    ])
}

extension LoomTelegramLibraries {
    public static let businessIntro = LoomLibrary(name: "businessIntro", summary: "Edits the title, message, and greeting sticker shown before a customer starts a chat with a Telegram Business account.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: ready (true when the intro has been read), intro (nil when unset, otherwise title, text, and an optional custom sticker key), random (the optional random greeting sticker key), and the account's titleLimit and messageLimit."),
        LoomFunction("thumbnail", ["sticker"], kind: .source, access: .app, summary: "Source: the selected sticker's animated row image name and its width and height in points once a frame is available, or nil while it loads or no custom sticker is selected."),
        LoomFunction("openStickers", ["anchor", "event"], kind: .action, access: .app, summary: "Opens the business greeting sticker picker at the identified element and sends the chosen sticker key to the named event."),
        LoomFunction("save", ["title", "message", "sticker"], kind: .action, access: .app, summary: "Saves the start page for the current account. An empty sticker key uses a random greeting sticker. Empty title, message, and sticker remove the custom start page."),
    ])
}

extension LoomTelegramLibraries {
    public static let encryptedExport = LoomLibrary(name: "encryptedExport", summary: "The finished encrypted export that opened this screen, including its password and its local browser viewer.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Reports ready when the export is available, copied when the password has been copied, and viewerName and dataFolderName for the two files or folders the user must keep together. Updates when the password is copied."),
        LoomFunction("copyPassword", kind: .action, access: .app, sensitive: .secrets, summary: "Copies this export's password to the clipboard and marks it concealed for clipboard managers."),
        LoomFunction("openInBrowser", kind: .action, access: .app, summary: "Opens this export's local HTML viewer in the system's default web browser."),
        LoomFunction("showInFinder", kind: .action, access: .app, summary: "Reveals and selects this export's local HTML viewer in Finder."),
        LoomFunction("confirmClose", ["event", "title", "text", "copyTitle", "closeTitle"], kind: .action, access: .app, summary: "Displays the warning before dismissing the export with its password uncopied. Sends the named event with copy for Copy Password, close for Close Anyway, or cancel if the warning was dismissed."),
    ])
}

extension LoomTelegramLibraries {
    public static let communityRequests = LoomLibrary(name: "communityRequests", summary: "Reviews requests to add suggested chats to the current community.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Publishes approvalRequired (whether adding chats requires admin approval) and requests (nil during the first load, then a list in server order). Each request has id (the suggested chat's packed peer ID as a decimal string), title and requester (nil when unavailable), avatar (an image name), members (nil when unknown), and visible (whether the chat can be opened directly)."),
        LoomFunction("update", ["id", "approve"], kind: .action, access: .app, summary: "Approves the pending request for chat id when approve is true, or declines it when false. The live list reflects the change."),
        LoomFunction("updateAll", ["approve"], kind: .action, access: .app, summary: "Approves all pending requests for the community when approve is true, or declines them when false, including requests beyond the loaded page. The screen asks for confirmation before calling this action."),
        LoomFunction("loadMore", kind: .action, access: .app, summary: "Requests the next page of pending suggestions when the list reaches the bottom."),
        LoomFunction("previewPrivate", ["id", "event"], kind: .action, access: .app, summary: "Opens the existing invite-only chat preview for the pending request with chat id. If the user chooses to message the requester, sends event with the requester's packed peer ID as a decimal string."),
    ])
}

extension LoomTelegramLibraries {
    public static let auctionList = LoomLibrary(name: "auctionList", summary: "The list of gift auctions the current account is bidding in, opened from the chat list's active auctions bar.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record with ready, timeDifference (seconds to add to the device clock to get server time) and items, the auctions the account is bidding in, each with id, title (the gift's title), sticker (the gift's sticker image name), round, totalRounds, amountText (this account's bid with localized digit grouping), place, outbid (true when the place is past the round's gift count) and date (the Unix time the next round starts). Published once; the document reads the clock with time.now(100) and drops an auction from the list when its date has passed."),
        LoomFunction("countdown", ["seconds"], summary: "Formats the time until the next round with zero-padded minutes and seconds, adding hours or localized days when needed."),
        LoomFunction("open", ["id"], kind: .action, access: .app, summary: "Opens the bid sheet of the auction with this gift id for the account's bid recipient, with a progress modal while the auction loads, or shows \"Auction doesn't exist\"."),
    ])
}

extension LoomTelegramLibraries {
    public static let auctionBid = LoomLibrary(name: "auctionBid", summary: "The Stars bid sheet for one gift auction, including its custom bid editor.", sensitive: .money, functions: [
        LoomFunction("state", ["custom"], kind: .source, access: .app, summary: "Watches this auction's round, start and next drop dates (Unix times: start, giftStart, nextDrop), timeDifference (seconds to add to the device clock to get server time), minimum bid, balance, current bid, purchased gifts and leading bidders. The document counts down with time.now. A custom editor shares this feed with its parent sheet."),
        LoomFunction("estimate", ["amount"], access: .app, summary: "Returns the current account's projected bidder record for a bid of this many Stars, using the auction's server ranking and time as the tie breaker. Returns nil while no ranking is available."),
        LoomFunction("countdown", ["seconds"], summary: "Formats the auction countdown with zero-padded minutes and seconds, adding hours or localized days when needed."),
        LoomFunction("groupedAmount", ["amount"], summary: "Formats the integer bid with the system locale’s digit grouping."),
        LoomFunction("balanceHaptic", kind: .action, access: .user, summary: "Gives the level-change haptic when the bid slider reaches the available Stars balance."),
        LoomFunction("openCustom", ["amount", "maximum", "dropSize", "event"], kind: .action, access: .app, summary: "Opens the custom bid editor over this auction, prefilled with amount and a Max action for maximum. A successful bid replies on the named event."),
        LoomFunction("submit", ["amount", "custom", "event"], kind: .action, access: .app, summary: "Submits the Stars invoice for this gift, recipient, and bid amount. Replies on event with a localization key and optional literal server error, both nil on success. Custom bids keep the existing cancellable progress overlay."),
        LoomFunction("topUp", ["amount"], kind: .action, access: .app, summary: "Opens the Stars purchase sheet for a bid of the specified amount."),
        LoomFunction("openAcquired", kind: .action, access: .app, summary: "Loads this account's gifts won in the current auction, then opens the acquired gifts sheet."),
        LoomFunction("placedNotice", ["title", "text"], kind: .action, access: .app, summary: "Shows the auction's timed bid-placed notice with its legacy title and rollover explanation."),
        LoomFunction("color", ["amount"], summary: "Returns the hex color of the bid slider and badge for a bid of this many Stars, stepping through the Stars price tiers."),
        LoomFunction("badgeLayout", ["text"], summary: "Measures the bid badge for the amount label: width (points, the star, the label and horizontal padding, at least 100), inset (the x of the star and label inside the badge), the label's size and offsets, and the shaped label spans."),
    ])
}

extension LoomTelegramLibraries {
    public static let giveaway = LoomLibrary(name: "giveaway", summary: "Build and launch a Telegram Premium, Stars or prepaid giveaway for the chat that opened the form.", sensitive: .money, functions: [
        LoomFunction("setup", kind: .source, access: .app, summary: "Publishes the sponsoring chat (id, title, avatar), group flag, maximum chat count, boosts per Premium gift, default end date, maximum duration, prepaid prize (kind, months, stars, quantity, boosts, icon, badge and its size), and whether the App Store purchase route is enabled."),
        LoomFunction("premiumOptions", kind: .source, access: .app, summary: "Publishes the monthly reference amount and purchasable Premium options (months, users, amount, currency, and StoreKit display totals when present)."),
        LoomFunction("starOptions", kind: .source, access: .app, summary: "Publishes the purchasable Stars packages (id, Stars, price, currency, yearly boosts, default and extended flags) and their winner choices (users, Stars per user and default flag)."),
        LoomFunction("pickRecipients", ["event", "recipients"], kind: .action, access: .app, summary: "Selects members of the sponsoring chat for direct Premium gifts, with the given recipients preselected. Replies to event with the chosen records (id, title), or an empty list for Choose Randomly. Dismissing the picker leaves the selection unchanged."),
        LoomFunction("pickChannel", ["event", "excluded"], kind: .action, access: .app, summary: "Selects one additional chat to include in the giveaway, omitting the supplied peer IDs. Replies to event with id, title, avatar, private and group so the form can confirm private chats before adding them."),
        LoomFunction("pickCountries", ["event", "ids"], kind: .action, access: .app, summary: "Shows the multi-country picker, preselecting the supplied ISO country codes. Replies to event with the chosen codes."),
        LoomFunction("fullDate", ["seconds"], access: .user, summary: "Formats the end date using Telegram's localized full timestamp, with the month name, year and time as shown in the giveaway form."),
        LoomFunction("prizeSubscriptions", ["quantity", "withPrize"], access: .user, summary: "Formats the localized Premium subscription phrase in the additional-prize summary, omitting the quantity already displayed by its surrounding sentence."),
        LoomFunction("purchase", ["event", "draft"], kind: .action, access: .app, summary: "Starts a prepaid launch or buys the selected invoice or StoreKit product. Draft contains mode, quantity, months, Stars option ID and winner count, recipients, additional chats, country codes, new-subscribers and show-winners flags, optional prize description and end timestamp. Replies to event with paid, cancelled, failed, invoiceMissing or a StoreKit error code."),
        LoomFunction("celebrate", kind: .action, access: .app, summary: "Plays the giveaway success confetti over the presenting Telegram window."),
    ])
}

extension LoomTelegramLibraries {
    public static let assistantSidebar = LoomLibrary(name: "assistantSidebar", summary: "The assistant sidebar for this account, including its conversations, projects, custom agents, groups, automations, background tasks and hooks.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Publishes the current conversation id, conversations, project names, search matches, agents, tasks, automations, hooks and group support for this account."),
        LoomFunction("search", ["query"], kind: .action, access: .app, summary: "Updates the sidebar's search results using the assistant's local conversation index. An empty query clears the results."),
        LoomFunction("animating", kind: .source, access: .app, summary: "Source: a record keyed by the avatar key of every sidebar row whose animated emoji avatar is playing, each with the value true."),
        LoomFunction("playAvatar", ["avatar"], kind: .action, access: .app, summary: "Starts the one-time animated emoji avatar of the sidebar row with this avatar key unless it is already playing."),
        LoomFunction("saveLayout", ["collapsed", "order"], kind: .action, access: .app, summary: "Saves collapsed section and project keys and the ordered section names as the user's assistant sidebar preferences."),
        LoomFunction("symbol", ["name", "size", "maxWidth", "color"], access: .public, summary: "Returns the image name and native width and height of a sidebar SF Symbol at the given point size and theme color, shrinking oversized glyphs to maxWidth when positive. A missing symbol has zero width and height."),
        LoomFunction("dragSection", ["section", "dy", "ended", "visible"], kind: .action, access: .app, summary: "Measures the dragged header, pointer displacement, visible header positions and list end. Sends the measurements to sectionDrag while moving, then the section key and last measurements to sectionDrop."),
        LoomFunction("request", ["operation", "item", "value"], optional: 2, kind: .action, access: .app, summary: "Performs a sidebar operation on the supplied item id or project name. Operations are newChat, temporary, openChat, openAgent, shortcuts, askName, addProject, removeProject, rename, renameGroup, move, pin, chatList, agentChatList, profile, agentProfile, newGroup, editAgent, agentRemovalInfo, deleteAgent, deleteChat, deleteGroup, deleteRecents, showTask, stopTask, retryTask, removeTask, clearTasks, showAutomation, pauseAutomation, removeAutomation, showHook, pauseHook and removeHook. For shortcuts, pass the id of its anchor element or omit it to use the sidebar Shortcuts row. Confirm deletions first. askName replies to nameEntered, addProject to projectAdded, agentRemovalInfo to removalInfo, and request errors to sidebarError."),
    ])
}

extension LoomTelegramLibraries {
    public static let assistantTab = LoomLibrary(name: "assistantTab", summary: "The Telegram AI Assistant tab's visibility in the sidebar and the floating assistant switch above its tab bar.", functions: [
        LoomFunction("presentation", ["enabled"], kind: .source, access: .app, summary: "When enabled, publishes floatingAvailable and floatingShown as the floating assistant becomes available or changes visibility, and bottomInset in points for the containing tab bar."),
        LoomFunction("onStage", ["enabled"], kind: .source, access: .app, summary: "When enabled, publishes true when the AI Assistant tab appears and false when it leaves the sidebar."),
        LoomFunction("setTabShown", ["shown"], kind: .action, access: .app, summary: "Marks whether opening an assistant conversation should remember it as the chat selected by the AI Assistant tab."),
        LoomFunction("setFloatingShown", ["shown"], kind: .action, access: .app, summary: "Updates the user's persisted floating assistant preference when the floating assistant is available."),
    ])
}

extension LoomTelegramLibraries {
    public static let aiFloating = LoomLibrary(name: "aiFloating", summary: "The floating assistant bubble's live face, ring and badges.", functions: [
        LoomFunction("bubble", kind: .source, access: .app, summary: "Source: a record with duck (the animated duck replaces the glass bubble), deform (the bubble is being stretched while it moves), face (-1 duck, 0 sparkles, 1 chat avatar, 2 reply, 3 busy indicator), eager (the reply face pulses), snap (the next face change is instant), busyHold (the busy indicator stays shown after its face leaves), ring (the activity ring is mounted, and leaves with a 0.25 s exit fade), live (the ring is red for a live transcript), unread and selected (badge counts)."),
    ])
}

extension LoomTelegramLibraries {
    public static let storyLink = LoomLibrary(name: "storyLink", summary: "The story editor's link sticker form: validates the address, loads the webpage preview and hands the finished link back to the editor that opened the modal.", functions: [
        LoomFunction("url", ["address"], summary: "The normalized link for a typed address (https:// is added when no scheme is given; only http, https and tonsite with a host and no credentials or whitespace are accepted), or \"\" when the address is not a valid link."),
        LoomFunction("preview", ["url"], kind: .source, access: .app, summary: "Source: the webpage preview for a normalized url, or null while url is \"\". The link being edited publishes its saved preview at once; any other url waits 0.45 s, then asks Telegram for the webpage (8 s limit) and publishes a record with url, found (false when there is no preview), site, headline, summary, hasImage, visible, below, large (the preview's own options) and revision, then again with hasImage true once the thumbnail arrives."),
        LoomFunction("image", ["address", "title", "visible", "below", "large", "revision"], access: .app, summary: "The rendered preview card for the address, label and options, as a record with name (an image name for Image), width, height (points) and label (site, headline and summary for VoiceOver), or null when the address has no loaded preview or the preview is hidden. Revision is the preview's revision, so a new thumbnail renders again."),
        LoomFunction("done", ["address", "title", "visible", "below", "large"], kind: .action, access: .app, summary: "Hands the link (address, label and the loaded preview with these options) back to the story editor that opened the modal. Does nothing when the address is not a valid link."),
    ])
}

extension LoomTelegramLibraries {
    public static let starWithdraw = LoomLibrary(name: "starWithdraw", summary: "The Stars revenue withdrawal amount sheet opened from a channel's or bot's Stars monetization screen.", sensitive: .money, functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Publishes ready, openingBalance and the nullable live availableBalance as whole Stars, plus nullable configuredMinimum and configuredMaximum from the server's withdrawal settings."),
        LoomFunction("withdraw", ["amount"], kind: .action, access: .app, summary: "Starts the withdrawal of amount Stars: the screen that opened the sheet checks the account's eligibility with a progress indicator and continues with the password or an error. Runs once per sheet; a non-positive amount is ignored."),
    ])
}

extension LoomTelegramLibraries {
    public static let boostReassign = LoomLibrary(name: "boostReassign", summary: "Reassigns existing Premium boost slots to the channel that opened this modal.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Publishes the destination channel title and avatar, the configured number of boosts per Premium gift, ready (true), and the account's visible assigned slots in their original order. Each slot has a row id, integer slot, source peerId, avatar, title, cooldownUntil (Unix seconds, zero when absent), and localized expirationDate."),
        LoomFunction("apply", ["event", "slots"], kind: .action, access: .app, summary: "Moves the given integer boost slots to the destination channel supplied when the modal was opened. Replies on event with true after Telegram accepts the reassignment, or false if it cannot apply the slots."),
        LoomFunction("celebrate", kind: .action, access: .app, summary: "Plays the boost reassignment confetti over the account window after a successful reassignment."),
    ])
}

extension LoomTelegramLibraries {
    public static let aiAgentProfile = LoomLibrary(name: "aiAgentProfile", summary: "Profile of a custom AI assistant agent: its identity, routines, settings, groups and deletion. Every function reads or modifies the user's local assistant agents, so only app-shipped screens may use them.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: the custom agent profile as a record: ready, id, name, role, avatar (an agentAvatar: image name), animation (an agentAvatarAnim: media key while an animated emoji sticker is playing, or \"\"), instructionsPreview (first 140 trimmed characters with newlines replaced by spaces, or \"\"), speed (\"auto\", \"fast\", or \"deep\"), access (human-readable access summary), chatList (shown in the Telegram chat list), loaded (true once the first profile fetch completes), routines (records with key, title, desc, symbol, iconWidth, paused, isHook), groups (records with id, name, avatar, memberCount, isLead, onlyMember), and loadError (non-empty once if the initial profile fetch fails)."),
        LoomFunction("message", kind: .action, access: .app, summary: "Closes the profile and opens the direct chat with this custom agent."),
        LoomFunction("edit", kind: .action, access: .app, summary: "Pushes the agent identity editor (avatar, name and instructions) onto the profile navigation stack."),
        LoomFunction("openRoutine", ["key"], kind: .action, access: .app, summary: "Pushes the routine editor for the routine identified by key onto the profile navigation stack."),
        LoomFunction("toggleRoutine", ["event", "key"], kind: .action, access: .app, summary: "Pauses or resumes the routine identified by key, updating the list optimistically and refreshing from the assistant. On failure, calls `on <event>(error)` with the error text."),
        LoomFunction("removeRoutine", ["event", "key"], kind: .action, access: .app, summary: "Removes the routine identified by key; ask first with ui.confirm. Updates the list optimistically and refreshes from the assistant. On failure, calls `on <event>(error)` with the error text."),
        LoomFunction("addRoutine", kind: .action, access: .app, summary: "Closes the profile and opens the agent's chat prefilled with a routine creation draft."),
        LoomFunction("editInstructions", kind: .action, access: .app, summary: "Pushes the agent instructions editor onto the profile navigation stack."),
        LoomFunction("setSpeed", ["event", "speed"], kind: .action, access: .app, summary: "Saves a new response speed (\"auto\", \"fast\", or \"deep\") for the custom agent. On failure, calls `on <event>(error)` with the error text."),
        LoomFunction("openAccess", kind: .action, access: .app, summary: "Pushes the agent's access permissions screen onto the profile navigation stack and updates the access summary when changed."),
        LoomFunction("toggleChatList", kind: .action, access: .app, summary: "Toggles whether this agent's conversation is shown in the Telegram chat list."),
        LoomFunction("openGroup", ["id"], kind: .action, access: .app, summary: "Opens the profile of the agent group with this numeric id."),
        LoomFunction("delete", ["event"], kind: .action, access: .app, summary: "Permanently deletes this custom agent and closes the profile; ask first with ui.confirm. On failure, calls `on <event>(error)` with the error text."),
    ])
}

extension LoomTelegramLibraries {
    public static let editTheme = LoomLibrary(name: "editTheme", summary: "Edits the title, public link and optional palette file of an existing Telegram cloud theme. Each editor previews its own draft.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Returns ready (the form can be populated), title and slug (the opening values), prefix (the fixed URL before the editable slug), hasFile (the cloud theme already has a palette file), revision (changes with the draft preview), dark (the draft uses a dark palette) and path (the selected palette file or an empty string)."),
        LoomFunction("checkSlug", ["slug"], kind: .source, access: .app, summary: "Checks a proposed theme link against Telegram. Returns its slug and a status of taken, invalid or an empty string. A nil slug cancels the check."),
        LoomFunction("choosePalette", ["event"], kind: .action, access: .app, summary: "Opens the palette file picker and loads the selected colors and wallpaper into the draft preview. Runs on <event>(status) with applied, cancelled or generic."),
        LoomFunction("save", ["event", "title", "slug"], kind: .action, access: .app, summary: "Saves the theme's title, link slug and draft palette to Telegram. Runs on <event>(status) with saved, taken, invalid, cancelled or generic."),
    ])
}

extension LoomTelegramLibraries {
    public static let groupEmojiPack = LoomLibrary(name: "groupEmojiPack", summary: "Chooses a custom emoji pack that members of a group can use. The picker lists the account's installed emoji packs and can find other packs by name or link.", functions: [
        LoomFunction("installed", kind: .source, access: .app, summary: "Watches the installed emoji packs in display order. Each pack has id, title, shortName, count, and media, the name of its animated thumbnail."),
        LoomFunction("initial", kind: .source, access: .app, summary: "Loads the caller's current pack with its thumbnail, returning a pack record or nil when no pack was supplied."),
        LoomFunction("search", ["query"], kind: .source, access: .app, summary: "Searches Telegram for emoji packs. For a nonempty query returns {query, loading, items}, with the query echoed back and items in search result order. An empty query clears the results."),
        LoomFunction("resolve", ["shortName"], kind: .source, access: .app, summary: "Finds the emoji pack with this short name. Returns {shortName, loading, pack}. If the name is empty or the lookup finds no usable pack, pack is nil."),
        LoomFunction("shortName", ["text", "linkPrefix"], access: .public, summary: "Extracts a pack name from pasted text containing the supplied Telegram link prefix, then trims characters outside alphanumerics, underscore and slash from the ends."),
        LoomFunction("preview", ["id", "remove"], kind: .action, access: .app, summary: "Opens the pack preview for this ID, with Set or Remove as its primary action. When the user accepts, sends previewApplied(pack, remove) with the pack record and the requested operation."),
    ])
}

extension LoomTelegramLibraries {
    public static let groupStickerSet = LoomLibrary(name: "groupStickerSet", summary: "Chooses the sticker set that members of a group can use. The picker lists the account's installed sticker sets and can find another set by name or link.", functions: [
        LoomFunction("installed", kind: .source, access: .app, summary: "Watches the installed sticker sets in display order. Each set has id, title, shortName, count, media (the name of its animated thumbnail) and selectable (false for a set without a loaded first sticker)."),
        LoomFunction("initial", kind: .source, access: .app, summary: "Watches the group's current sticker set. Returns {ready, pack}, with pack nil when the group has no set; ready turns true with the first answer."),
        LoomFunction("resolve", ["shortName"], kind: .source, access: .app, summary: "Finds the sticker set with this short name. Returns {shortName, loading, pack}. If the name is empty or no such set exists, pack is nil."),
        LoomFunction("mentionLinks", ["text"], access: .public, summary: "Returns the text with every @username turned into a markdown link whose URL is the username."),
        LoomFunction("save", ["event", "id"], kind: .action, access: .app, summary: "Sets the group's sticker set to the set with this ID (an empty ID removes it) behind the modal progress indicator, then replies on event() whether or not the change succeeded."),
    ])
}

extension LoomTelegramLibraries {
    public static let suggestLanguage = LoomLibrary(name: "suggestLanguage", summary: "The suggestion to switch the app to the language of the user's system, shown once at launch.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record with ready, title (the suggestion header in the suggested language), subtitle (the same header in the app's own language), rows (the English and the suggested language, each with id, code, title in its own language and subtitle in English, in display order), initial (the code chosen when the screen opens) and other (the row that opens the full language list)."),
        LoomFunction("apply", ["code"], kind: .action, access: .app, summary: "Marks the suggestion as seen and downloads and applies the language with this code behind the modal progress indicator."),
        LoomFunction("other", kind: .action, access: .app, summary: "Marks the suggestion as seen and opens the full language list in the main navigation."),
    ])
}

extension LoomTelegramLibraries {
    public static let premiumLimit = LoomLibrary(name: "premiumLimit", summary: "The notice shown when the current account reaches a limit that Telegram Premium raises.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: the limit as a record: ready, blocked (Premium can't be bought here), kind (the limit subsource), locked (the configured purchase restriction used for the description), percent (0 to 1, how full the free limit is), free and premium (formatted limits), badge (an image name with badgeWidth and badgeHeight), acceptWidth, and lottie (the button's animation media name)."),
        LoomFunction("upgrade", kind: .action, access: .app, summary: "Opens the Telegram Premium page for this limit, unless Premium can't be bought here."),
    ])
}

extension LoomTelegramLibraries {
    public static let savedPeers = LoomLibrary(name: "savedPeers", summary: "Search and account actions for the Saved Chats tab. Each tab has its own library and parent media search state.", functions: [
        LoomFunction("query", kind: .source, access: .app, summary: "Streams the text in this tab's media search field. An empty string displays the unfiltered Saved Chats list."),
        LoomFunction("search", ["query"], kind: .source, access: .app, summary: "Finds saved-chat peers by name in the current account's local index and respects Hidden Chats visibility. Returns the query and ordered items with string id, title and avatar name."),
        LoomFunction("menuAllowed", access: .app, summary: "Returns whether the current account can use Saved Chat context menus. Frozen accounts cannot open a menu or pick an item."),
        LoomFunction("trackMenu", ["action"], kind: .action, access: .app, summary: "Records Saved Chat menu analytics. Pass open when the menu appears and delete when the user chooses Delete."),
        LoomFunction("preview", kind: .action, access: .app, summary: "Opens the account's Saved Messages preview through the app's normal chat preview and Lockdown checks, as the Saved Chats context menu does."),
        LoomFunction("openInWindow", kind: .action, access: .app, summary: "Opens the account's Saved Messages in a separate window. This is the context-menu action for the My Notes row."),
        LoomFunction("pin", ["id", "pinned"], kind: .action, access: .app, summary: "Toggles the Saved Chat's pin. The id is its packed peer id as a decimal string and pinned is its current visible state for analytics. Sends pinError(text) with the localized reason on failure."),
        LoomFunction("reorder", ["ids"], kind: .action, access: .app, summary: "Saves the new order of the listed pinned Saved Chats. Pass packed peer ids as decimal strings. Pins outside the displayed list keep their slots."),
        LoomFunction("unhide", ["id"], kind: .action, access: .app, summary: "Returns this saved chat from Hidden Chats to the main list if the active private space contains its packed peer id."),
        LoomFunction("delete", ["id"], kind: .action, access: .app, summary: "After the screen confirms deletion, checks Lockdown authorization, deletes the identified Saved Chat's history, and closes any open windows for that saved thread."),
    ])
}

extension LoomTelegramLibraries {
    public static let quickSwitcher = LoomLibrary(name: "quickSwitcher", summary: "The Cmd+K chat switcher and the account switcher: the chats or accounts listed for the typed query, a forum's topic list, and opening what the user picked.", functions: [
        LoomFunction("peers", ["query"], kind: .source, access: .app, summary: "Publishes ready, accountsLimit (how many accounts the app allows without Premium) and items for the query. In the chat switcher with an empty query: a recently header with the last 3 opened chats (a secret chat shows its partner and has secret true), then a popular header with the top peers; with a query: local and global search results, Saved Messages first when its name starts with the query, then an empty item when nothing matches. In the account switcher: the signed-in accounts (the active one first) whose name contains the query, then an addAccount item while another account can be added. Each peer item has kind peer, id (the packed decimal id of the chat to open), title (the peer name), saved (whether to show Saved Messages), avatar (Image name), secret, forum, separator, mark, markWidth, leftMark, account (the account record id in the account switcher) and premium. Hidden chats are left out. Restarts when the query changes."),
        LoomFunction("topics", ["peer"], kind: .source, access: .app, summary: "With a forum's packed decimal peer id, loads its topic list once behind the app's modal progress and publishes peer, ready and items in chat list order; each item has id (the thread id), title, icon (a Media source for the topic icon, or empty) and avatar (Image name used when icon is empty). With an empty peer publishes an empty, not ready list."),
        LoomFunction("openChat", ["id", "query"], kind: .action, access: .user, summary: "Opens the chat with this packed decimal peer id in the main window; when the query is a t.me link to a post of that chat, scrolls to that message."),
        LoomFunction("openTopic", ["peer", "thread"], kind: .action, access: .user, summary: "Opens the topic with this thread id of the forum with this packed decimal peer id in the main window."),
        LoomFunction("switchAccount", ["account"], kind: .action, access: .user, summary: "Makes the account with this record id (from a peers item) the active account."),
        LoomFunction("addAccount", kind: .action, access: .user, sensitive: .signIn, summary: "Starts signing in another account."),
        LoomFunction("accountsLimit", ["count"], kind: .action, access: .user, summary: "Shows the Premium sheet that explains the limit of count accounts."),
    ])
}

extension LoomTelegramLibraries {
    public static let altTab = LoomLibrary(name: "altTab", summary: "The Ctrl+Tab chat switcher: the recently opened chats it was opened with, the Ctrl+Tab steps and the Control key release that drive it, and opening the picked chat.", functions: [
        LoomFunction("peers", kind: .source, access: .app, summary: "Publishes ready and items, the up to 8 recently opened chats in order (a secret chat shows its partner). Each item has index, id (packed decimal peer id), title (the short name), saved (true for the account's own chat) and avatar (Image name)."),
        LoomFunction("input", kind: .source, access: .app, summary: "Publishes seq, delta and released whenever the presenter moves the selection (Ctrl+Tab delta 1, Ctrl+Shift+Tab delta -1) or the Control key is released (released true). seq grows with every event and starts at 0 before the first one."),
        LoomFunction("open", ["id"], kind: .action, access: .user, summary: "Opens the chat with this packed decimal peer id in the main window."),
        LoomFunction("announce", ["title"], kind: .action, access: .user, summary: "Has VoiceOver, when it is running, announce the title of the chat that is now selected."),
    ])
}

extension LoomTelegramLibraries {
    public static let groupsInCommon = LoomLibrary(name: "groupsInCommon", summary: "Group chats the signed-in account shares with the person whose profile opened this screen.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Publishes peers in server order with Lockdown Mode visibility enforced. Peers carry packed decimal ids and display titles. hasMore is nil while loading and a Boolean once the page is ready. theme is nil for default colors or contains the profile's text, background, and border as sRGB component lists. Updates when pages, visibility, or profile colors change."),
        LoomFunction("loadMore", kind: .action, access: .app, summary: "Requests the next page of common groups when the list scrolls near the end. The current page stays visible while the request runs."),
        LoomFunction("open", ["id"], kind: .action, access: .app, summary: "Opens the group with this packed decimal peer id as a chat above the current screen, preserving the screen's analytics context and applying the account's Lockdown Mode rules."),
    ])
}

extension LoomTelegramLibraries {
    public static let recentCalls = LoomLibrary(name: "recentCalls", summary: "The Calls tab: the account's recent calls.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Returns ready (true once the call list arrived) and calls, newest first with hidden chats omitted: records with id, messageIds (the exact messages shown in the group), title (the peer's name plus \" (n)\" when n calls are grouped), avatar, outgoing (the direction of the first message in the group), durationSeconds (the duration of a single answered phone call when available, otherwise zero), failed (an incoming missed or busy call), date (the list date of the last call), conference, ended (a conference call that already finished), peerName (the short name for the delete option) and the peer's status marks (mark, markWidth, leftMark, trust). Updates when calls arrive or are deleted, or chat visibility changes."),
        LoomFunction("call", ["id", "event"], optional: 1, kind: .action, access: .app, summary: "Calls the peer of the call with this id again, or joins its conference call with a progress indicator. When joining fails, runs `on <event>(code)` with flood, generic, doesNotExist or failed."),
        LoomFunction("cancelCall", kind: .action, access: .app, summary: "Cancels the pending call request when the Calls tab is hidden."),
        LoomFunction("confirmDelete", ["messageIds", "title", "text", "ok", "cancel", "option"], parameterTypes: ["[string]", "string", "string", "string", "string", "string"], kind: .action, access: .app, summary: "Asks to delete the exact messages selected from the call history, with a checkbox initially selected to delete for both sides."),
        LoomFunction("newCall", kind: .action, access: .app, summary: "Opens the new group call picker: pick contacts to call, or create a call link."),
    ])
}

extension LoomTelegramLibraries {
    public static let callRating = LoomLibrary(name: "callRating", summary: "Rating the quality of the call that just ended.", functions: [
        LoomFunction("wait", ["event", "stars"], kind: .action, access: .app, summary: "Replies on event with stars after the short pause legacy keeps so the picked stars show before the modal closes."),
        LoomFunction("submit", ["stars"], kind: .action, access: .app, summary: "Rates the call with 1 to 5 stars: below 4 opens the call feedback form, otherwise sends the rating without a comment."),
    ])
}

extension LoomTelegramLibraries {
    public static let paymentsReceipt = LoomLibrary(name: "paymentsReceipt", summary: "Reads the receipt for a bot invoice paid from a Telegram message and opens links from the invoice preview.", functions: [
        LoomFunction("state", ["active"], kind: .source, access: .app, summary: "Publishes the opened invoice preview immediately as spans and an optional photo with image, width and height. While active, fetches the receipt once, then updates the preview with the merchant name and provides the receipt's currency, price lines (label and minor-unit amount), optional minor-unit tip, and ordered payment and contact details (id, titleKey and value). Receipt is nil while unavailable. Pass false to cancel the fetch and keep the last value."),
        LoomFunction("openLink", ["url"], kind: .action, access: .user, summary: "Opens a detected invoice preview link with Telegram's link executor, including in-app routing and the app's Link Lockdown settings. Ignores targets absent from the preview."),
    ])
}

extension LoomTelegramLibraries {
    public static let shareCloudFolder = LoomLibrary(name: "shareCloudFolder", summary: "Edits the invitation link and the chats shared through it for the folder that opened this modal.", functions: [
        LoomFunction("peers", kind: .source, access: .app, summary: "Watches the chats in the folder and its invitation link. Publishes {ready, peers}. Each peer has id (decimal packed id), title, avatar (Image name), eligible (whether it can be shared), included (whether it is still in the folder) and kind (bot, user, channel or group). Eligible chats come first. Hidden chats are omitted."),
        LoomFunction("copy", kind: .action, access: .app, summary: "Copies the complete invitation URL that opened the modal to the Mac clipboard."),
        LoomFunction("share", kind: .action, access: .app, summary: "Opens Telegram’s share picker for the invitation URL that opened the modal."),
        LoomFunction("rename", ["event", "text"], kind: .action, access: .app, summary: "Opens the Name Link text prompt with the draft name and a 32-character limit. Submitting replies to event(name); cancelling leaves the draft unchanged."),
        LoomFunction("save", ["event", "title", "selected"], kind: .action, access: .app, summary: "Saves the draft title and selected chat ids to this invitation, preserving hidden chats already on the link. Replies to event(status) with saved, failed or cancelled. Pass saved to ui.done after success to update the presenter."),
        LoomFunction("delete", ["event"], kind: .action, access: .app, summary: "Revokes and deletes this invitation after the screen has confirmed the choice. Replies to event(status) with deleted, failed or cancelled. Pass deleted to ui.done after success to update the presenter."),
    ])
}

extension LoomTelegramLibraries {
    public static let locationPreview = LoomLibrary(name: "locationPreview", summary: "Shows a place on a map and describes how far it is from the user's location.", functions: [
        LoomFunction("distance", ["venue", "userLocation"], access: .app, summary: "Returns a localized distance between two records with latitude and longitude in degrees. Returns an empty string if either coordinate is missing or invalid."),
    ])
}

extension LoomTelegramLibraries {
    public static let channelParticipant = LoomLibrary(name: "channelParticipant", summary: "Edits the tag shown next to one member’s name in a group. Each instance is bound to the chat and member that opened it.", functions: [
        LoomFunction("ready", kind: .source, access: .app, summary: "Publishes true when the selected chat is available as a Telegram channel or supergroup."),
        LoomFunction("saveTag", ["event", "tag"], kind: .action, access: .app, summary: "Saves the tag of the member that opened the editor with the standard modal progress overlay. An empty string removes the tag. Replies to event with success, error, or cancelled."),
    ])
}

extension LoomTelegramLibraries {
    public static let sendAudio = LoomLibrary(name: "sendAudio", summary: "Per-modal library for browsing, searching and previewing audio before attaching it to a chat.", functions: [
        LoomFunction("browse", kind: .source, access: .app, summary: "Publishes the account's saved music and visible audio shared across chats, as saved and shared lists, and loaded once both first pages arrive. Each track carries an id, title, subtitle, resource identifier and optional artwork image name."),
        LoomFunction("search", ["query"], kind: .source, access: .app, summary: "Searches visible audio across the account's chats and, for a query of at least three characters, the configured music bot. Returns the query and tracks, with tracks null until the first results arrive."),
        LoomFunction("playback", kind: .source, access: .app, summary: "Observes the shared audio player. Publishes the current resource identifier and playing flag while a track is active, and null when there is no active track."),
        LoomFunction("loadMore", ["searching"], kind: .action, access: .app, summary: "Requests the next pages of chat and bot matches while searching, or of saved music and shared audio while browsing."),
        LoomFunction("preview", ["id"], kind: .action, access: .app, summary: "Plays a displayed track in the shared audio player, or toggles play and pause when that resource is already selected."),
        LoomFunction("pickFiles", kind: .action, access: .app, summary: "Opens the audio file picker with multiple selection. Calls on filesSelected(paths) with the selected local paths. Cancelling leaves the modal open."),
    ])
}

extension LoomTelegramLibraries {
    public static let restricted = LoomLibrary(name: "restricted", summary: "Reads the member, chat defaults and existing permission exception for the Exception modal. Edits stay local until the modal returns a result to its caller.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Watches the chat and member selected when this screen opened. The record has available (true when both peers and the chat's default restrictions are known). When available it also contains member (title, avatar, optional formatted presence, isBot and statusColor), rights and mediaRights (lists of id, kind, mask, enabled and media records), defaults (the chat's banned flags), initialFlags, initialUntil and hasException (the current exception, if any), submitUnedited (whether to apply without any edits), reference (Unix seconds when the modal opened), attribution (author and formatted date when both are known, otherwise nil), and isGroup (group or supergroup)."),
        LoomFunction("isBanned", ["flags", "mask"], access: .public, summary: "Checks whether the Telegram banned-rights bitmask flags includes every bit in mask."),
        LoomFunction("toggle", ["flags", "mask", "allowed"], access: .public, summary: "Returns the updated banned-rights bitmask. Removes the selected right and its dependencies when allowed is true, or bans them when it is false."),
        LoomFunction("normalize", ["flags", "defaults"], access: .public, summary: "Returns completed (the edited banned-rights mask with GIF, sticker, game and inline flags synchronized and the read restriction removed) and effective (completed plus the chat's default banned rights)."),
        LoomFunction("interval", ["seconds"], access: .public, summary: "Returns the unit and integer count for a restriction duration. Units are seconds, minutes, hours, days, weeks, months and years."),
    ])
}

extension LoomTelegramLibraries {
    public static let appearance = LoomLibrary(name: "appearance", summary: "Settings > Appearance (S-066): the theme preview, theme strip, accent swatches, chat mode, name colour, text size, font, auto-night and dock icon, applied to the app's theme settings.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Streams the loading or ready appearance model. Includes the presentation and active palette parents, cloud references, accent and background colours, chat preview revision, local palettes, saved cloud themes, accent colours and message gradients, thumbnail availability, the name colour image and width, font family and size, content filter, auto-night preferences, and dock icon filenames and download status."),
        LoomFunction("pickTheme", ["id"], kind: .action, access: .app, summary: "Applies the chosen theme. When Auto Night is active, asks before disabling it and applying the chosen theme."),
        LoomFunction("toggleDark", ["disableAutoNight"], kind: .action, access: .app, summary: "Switches between the default day and night themes; disableAutoNight also turns auto-night off (after the confirmation)."),
        LoomFunction("bubbles", ["on"], kind: .action, access: .app, summary: "Sets the bubbles chat mode."),
        LoomFunction("fontSize", ["size"], kind: .action, access: .app, summary: "Sets the chat text size in points."),
        LoomFunction("fontFamily", ["id"], kind: .action, access: .app, summary: "Sets the app font family (a `fonts` record id)."),
        LoomFunction("monochrome", ["on"], kind: .action, access: .app, summary: "Turns the monochrome content filter on or off."),
        LoomFunction("accent", ["id"], kind: .action, access: .app, summary: "Applies an accent record id (a cloud accent applies its theme); \"custom\" opens the custom colour picker."),
        LoomFunction("chatBackground", ["rowId"], kind: .action, access: .app, summary: "Opens the chat wallpaper picker, morphing from the row."),
        LoomFunction("autoNight", kind: .action, access: .app, summary: "Pushes the Auto-Night settings."),
        LoomFunction("nameColor", kind: .action, access: .app, summary: "Pushes the name colour picker."),
        LoomFunction("editTheme", ["id"], kind: .action, access: .app, summary: "Opens the theme editor for the cloud theme of a theme or accent id."),
        LoomFunction("shareTheme", ["id"], kind: .action, access: .app, summary: "Shares the addtheme link of the cloud theme of a theme or accent id."),
        LoomFunction("removeTheme", ["id"], kind: .action, access: .app, summary: "Deletes the cloud theme of a theme or accent id (after the confirmation), resetting to the default theme when it is the current one."),
        LoomFunction("dockIcon", ["id"], kind: .action, access: .app, summary: "Sets the dock icon; a premium icon without Premium opens the Premium boarding."),
        LoomFunction("newTheme", kind: .action, access: .app, summary: "Opens New Theme for the current palette."),
        LoomFunction("exportTheme", kind: .action, access: .app, summary: "Exports the current palette to a file."),
        LoomFunction("shareCurrent", kind: .action, access: .app, summary: "Shares the current cloud theme's addtheme link."),
        LoomFunction("reset", kind: .action, access: .app, summary: "Resets the theme to the default day or night theme with its default accent and wallpaper."),
    ])
}

extension LoomTelegramLibraries {
    public static let customAccentColor = LoomLibrary(name: "customAccentColor", summary: "Custom accent colour modal (S-268): picks the accent or, in bubbles mode, the outgoing message colours over a live chat preview re-tinted on every change, and hands the result to the appearance screen.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: ready, bubbled (the preview draws the chat wallpaper), messages (the Messages segment exists: bubbles mode with transparent font drawing), selected (0 accent, 1 messages), revision (a key that changes with every re-tint, for `appearance.preview:<revision>:<i>` chat rows), backdrop (chat background hex when not bubbled), colors (the picker's swatches as hex strings), index (the selected swatch) and color (the selected swatch as hex, for the `ColorPicker`)."),
        LoomFunction("select", ["index"], kind: .action, access: .app, summary: "Switches the colour picker to the accent (0, one colour) or the outgoing bubble colours (1, up to four)."),
        LoomFunction("pick", ["color"], kind: .action, access: .app, summary: "Sets the selected swatch to this hex colour (a `ColorPicker` change or a full #RRGGBB typed in the strip's hex field) and re-tints the preview."),
        LoomFunction("swatch", ["index"], kind: .action, access: .app, summary: "Selects the swatch at this index of the outgoing bubble colours."),
        LoomFunction("add", kind: .action, access: .app, summary: "Inserts a copy of the selected swatch after it and selects the copy (up to four colours)."),
        LoomFunction("remove", kind: .action, access: .app, summary: "Removes the selected swatch (the last remaining one stays) and re-tints the preview."),
        LoomFunction("save", kind: .action, access: .app, summary: "Hands the picked accent and outgoing bubble colours to the appearance screen, which applies them to the theme."),
    ])
}

extension LoomTelegramLibraries {
    public static let peerRows = LoomLibrary(name: "peerRows", summary: "The info card of the profile that is open (phone, username, bio, birthday, notes, location): one block hosted in the profile's table.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: the card as a record: rows (id, index, label, labelColor, labelHeight, spans of the value with colours and link ids, textWidth, textHeight, height, labelY, textY, border, button (copy, gift or empty) with its frame and label, qr with its frame, selectable, plain), separator (colour), icon (empty or white on a coloured profile) and width. Updates when the profile, its card colours or the theme change."),
        LoomFunction("link", ["id"], kind: .action, access: .app, summary: "Opens the link with this id from a row's spans the way the profile does: a username copies or opens its Fragment page, a mention or link opens it, a hashtag searches."),
        LoomFunction("button", ["index", "kind", "card"], optional: 1, kind: .action, access: .app, summary: "Runs a row's trailing button: copy copies the value (a phone number on +888 opens its Fragment page), gift sends a birthday gift, qr opens the QR code of the username. card is the row's card key when several cards share one document (the profile page); nil in a card's own document."),
    ])
}

extension LoomTelegramLibraries {
    public static let peerEdit = LoomLibrary(name: "peerEdit", summary: "An embedded block of editable cards in a contact, bot, group or channel profile.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Supplies the edit session, cards and initial field values, the field to shake on a refused save, and the profile card colours and radius."),
        LoomFunction("input", ["id", "text", "entities"], kind: .action, access: .app, summary: "Updates the profile's editing draft for this field. Plain name and description fields supply an empty entity list."),
        LoomFunction("tap", ["index", "card"], kind: .action, access: .app, summary: "Runs the edit row at this index of the card with this key (the profile page's card key): opens its screen, toggles its switch or runs its action. Index -1 is the card's VoiceOver press."),
        LoomFunction("link", ["id", "card"], kind: .action, access: .app, summary: "Opens the link with this id from a footer's spans of the card with this key."),
    ])
}

extension LoomTelegramLibraries {
    public static let peerActions = LoomLibrary(name: "peerActions", summary: "The action buttons under the name of the profile that is open (Message, Mute, Call, Video, Gift, Share, Block, more): one row hosted in the profile header, which keeps its frame in step with the collapse.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: the row as a record: buttons (id, index, title, label, icon, x, w, h, circleX, iconX, iconY, iconW, iconH, textX, textY, textW, textH, ink, tint (empty for the plain glass), menu (empty, or the more menu's items: title, icon (a lottie name), destructive, separator, id)). Updates when the profile, its colours or the theme change."),
        LoomFunction("tap", ["index"], kind: .action, access: .app, summary: "Runs the button at this index the way the profile does: Message opens the chat, Call and Video start a call, Mute toggles notifications, Gift, Share, Block and the rest open their flows."),
        LoomFunction("menuOpened", ["index"], kind: .action, access: .app, summary: "Records that the more menu of the button at this index opened (analytics, click or right click)."),
        LoomFunction("pick", ["id"], kind: .action, access: .app, summary: "Runs the more menu item with this id."),
    ])
}

extension LoomTelegramLibraries {
    public static let peerIdentity = LoomLibrary(name: "peerIdentity", summary: "The name and status line of the profile that is open, drawn in the profile header, which moves and shrinks them with the collapse.", functions: [
        LoomFunction("perform", ["action"], kind: .action, access: .app, summary: "Opens the profile status unlock prompt, topic list, or verification or Premium details from the current header."),
    ])
}

extension LoomTelegramLibraries {
    public static let groupMembers = LoomLibrary(name: "groupMembers", summary: "The members tab of the group whose profile is open. Actions only affect members of that group.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Watches group membership, presence, activity, stories and editing. Returns basic group participants or ordered channel members with roles, ranks, presence and action permissions, pending removals, profile colors, channel member count and membership visibility."),
        LoomFunction("perform", ["id", "action"], kind: .action, access: .app, summary: "Acts on the member with this packed peer id string. The action can open their profile or story, show their tag, edit their tag, open promotion or restrictions, or remove them. Checks current membership and permissions."),
        LoomFunction("loadMore", kind: .action, access: .app, summary: "Requests the next page of supergroup members from Telegram when available."),
    ])
}

extension LoomTelegramLibraries {
    public static let giftLink = LoomLibrary(name: "giftLink", summary: "The Premium gift code screen (a t.me/giftcode link): who sent it to whom, for how long, why, when, and applying it.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: the gift code as a record: ready, link (the t.me/giftcode URL), hasFrom, hasTo, toMe (the account is the recipient), canUse (unused and addressed to nobody or to the account), isGiveaway, hasMessage (the giveaway message is known), months, date and usedDate (the app's full date, usedDate nil while unused), from and to (nil or [id, title, avatar]). Updates when the peers load."),
        LoomFunction("columnWidth", ["titles", "viewportWidth", "appearanceRevision"], optional: 2, access: .public, summary: "Measures the widest title in the app font and adds 10 pt on each side. When viewportWidth is supplied, wraps the measurement at viewportWidth / 1.5 - 40. Use appearanceRevision to refresh after a font change."),
        LoomFunction("tableRow", ["id", "title", "value", "style", "viewportWidth", "columnWidth", "appearanceRevision"], access: .app, summary: "Shapes the left label and right value within the native table constraints and returns host spans, both bounds and the total row height."),
        LoomFunction("copy", kind: .action, access: .user, summary: "Copies the gift link to the clipboard."),
        LoomFunction("share", kind: .action, access: .user, summary: "Opens the share sheet for the gift link."),
        LoomFunction("openPeer", ["event", "peerId"], kind: .action, access: .user, summary: "Opens the info page of the sender or recipient, then replies `on <event>()`."),
        LoomFunction("openMessage", ["event"], kind: .action, access: .user, summary: "Opens the giveaway message in its chat (after the lockdown confirmation); replies `on <event>()` before navigating."),
        LoomFunction("apply", kind: .action, access: .app, summary: "Activates the gift code for the account and plays the confetti."),
    ])
}

extension LoomTelegramLibraries {
    public static let marketplace = LoomLibrary(name: "marketplace", summary: "Browse collectible gifts listed for resale or pick a gift to use in crafting, using the collection and recipient supplied by the caller.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Watches the listings, available filter attributes and their counts, owned crafting gifts, and account balances for this marketplace. Returns ready, title, count, hasListingState (whether the listing source has sent its first state), loading, canLoadMore, sorting, attribute and currency selections, attributes, balances, and rows of styled gift records."),
        LoomFunction("openBalance", ["currency"], kind: .action, access: .app, summary: "Opens the account balance for stars or ton from the marketplace header."),
        LoomFunction("balanceMenu", ["event", "stars", "grams"], kind: .action, access: .app, summary: "Shows the Stars and Grams balances at the active header control and replies with the selected currency."),
        LoomFunction("loadMore", kind: .action, access: .app, summary: "Requests the next page of resale listings for the current query."),
        LoomFunction("setSorting", ["sorting"], kind: .action, access: .app, summary: "Sorts resale listings by date, price, or collectible number. Pass date, value, or number."),
        LoomFunction("setAttributes", ["ids"], kind: .action, access: .app, summary: "Replaces the selected model, backdrop, and symbol filters with their opaque ids from state. An empty list removes all attribute filters."),
        LoomFunction("setCurrencies", ["ids"], kind: .action, access: .app, summary: "Replaces the active resale currencies with the supplied list of stars, ton, and fragment ids allowed for this recipient."),
        LoomFunction("attributeMenu", ["event", "items"], kind: .action, access: .app, summary: "Shows the filter menu at the active chip with model and symbol thumbnails and backdrop swatches. Uses the document's menu labels and checked states, and replies to event with the picked item id."),
        LoomFunction("openListing", ["event", "id"], kind: .action, access: .app, summary: "Opens the collectible preview from the clicked listing tile for the original marketplace recipient. After a purchase, replies to event with the purchased gift's opaque id."),
        LoomFunction("pickGift", ["event", "id"], kind: .action, access: .app, summary: "Validates the owned or newly purchased gift against the caller's crafting rules and replies to event with accepted and id. The screen can finish with that id to deliver the gift to the caller. A marketplace opened without a picker accepts purchases."),
        LoomFunction("reloadOwnedGifts", kind: .action, access: .app, summary: "Refreshes the owned gifts after a purchased gift could not be put in the selected crafting slot."),
        LoomFunction("textWidth", ["text", "size", "weight", "limit"], optional: 1, access: .public, summary: "Measures one line in points with the marketplace's system font, optionally truncated to the supplied width."),
        LoomFunction("remainingTime", ["seconds"], access: .public, summary: "Formats the waiting time before an owned gift can be used in crafting as a localized whole number of seconds, minutes, hours, days, weeks, or months."),
    ])
}

extension LoomTelegramLibraries {
    public static let starMonetization = LoomLibrary(name: "starMonetization", summary: "The Stars revenue, balance and transaction history of the account, channel or bot bound to this screen.", functions: [
        LoomFunction("dashboard", kind: .source, access: .app, summary: "Observes Stars revenue and the all, incoming and outgoing transaction pages. Publishes the loaded flag, available and current balances with approximate USD values, the withdrawal flag and deadline, the account clock offset, ads eligibility and URL, and revenue chart data. Each transaction page has rows, canLoadMore and loading."),
        LoomFunction("loadMore", ["mode"], kind: .action, access: .app, summary: "Requests the next transaction page for the all, incoming or outgoing filter."),
        LoomFunction("transaction", ["id"], kind: .action, access: .app, summary: "Opens details for the transaction row with the supplied id from dashboard."),
        LoomFunction("withdraw", ["event"], kind: .action, access: .app, sensitive: .money, summary: "Opens the Stars amount prompt and checks withdrawal availability when an amount is submitted. Replies to event with the amount and a status: password, restricted or unavailable. Closing the prompt sends no reply."),
        LoomFunction("withdrawPassword", ["amount", "title", "description", "event"], kind: .action, access: .app, sensitive: .money, summary: "Opens the existing Two-Step Verification prompt and requests the one-time Fragment withdrawal URL for the amount in Stars. Replies to event with the URL when the password is accepted."),
    ])
}

extension LoomTelegramLibraries {
    public static let modalAlert = LoomLibrary(name: "modalAlert", summary: "Per-screen data and link handling for the app's modal alert and confirmation dialog.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "The live alert model, including native media keys, theme colors, layout, info and option spans, footer fields, and primary and confirmation button titles with measured text widths."),
        LoomFunction("openLink", ["target"], kind: .action, access: .app, summary: "Opens a link tapped inside the alert's body or option text through the app's global link executor, resolving indexed tokens from the alert's parsed markdown or attributed string."),
    ])
}

extension LoomTelegramLibraries {
    public static let progressModal = LoomLibrary(name: "progressModal", summary: "State and actions for the app's transient progress, success and text overlay modals (showModalProgress, showModalSuccess, showModalText), bound to the presented notice. App-shipped screens only.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: emits the notice's live layout and theme record and updates on theme or parent-size changes. Fields: mode (\"progress\", \"success\", \"text\"), isDark, width, height, radius, icon, iconWidth, iconHeight, hasTitle, title, titleColor, titleWeight, titleMaxWidth, textSpans, textMaxWidth, hasButton, button, buttonColor, buttonWidth, hasCallback, glassTint, glassAppearance, glassShadow, glassBorder, borderColor, borderWidth, shadowColor, shadowOpacity."),
        LoomFunction("cancel", kind: .action, access: .app, summary: "Cancels an in-flight showModalProgress operation when the user dismisses the progress overlay early (Escape or outside click), disposing the wrapped signal."),
        LoomFunction("invoke", ["value"], kind: .action, access: .app, summary: "Runs a showModalText caller's callback with value (a markdown link target, \"action\" for the trailing button, or \"\" for tapping the toast body)."),
        LoomFunction("openLink", ["target"], kind: .action, access: .app, summary: "Opens an attributed link inside a showModalSuccess caption through the caller's TextViewLayout link interaction."),
    ])
}

extension LoomTelegramLibraries {
    public static let wallpaperPreview = LoomLibrary(name: "wallpaperPreview", summary: "Chat wallpaper preview modal: previews a solid, gradient, pattern, or photo wallpaper behind sample chat bubbles, edits colours, rotation, pattern, intensity, blur, and peer-wide application, and shares or applies the wallpaper.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record describing the wallpaper preview state: ready, wallpaperKind (\"color\", \"gradient\", \"pattern\", \"photo\", or \"builtin\"), colors (list of opaque \"#rrggbb\" strings), selectedColor (index), selectedHex (\"#RRGGBB\"), rotation (degrees 0..315), patternImage (the loaded pattern or photo image name for Wallpaper(pattern:), or \"\"), patternIntensity (0..100, the opacity of a pattern over colours), invert (true in a dark preview presentation), previewKey, showBlur, showColor, showPattern, showRotate, isBlurred, hasPattern, isMultiColor, canShare, forBothPeerName (compact display title in a 1-on-1 chat, otherwise nil), forBoth, requiresPremiumForBoth, closeAllOnApply, fetching, fetchProgress (0..1), pillTint, pillTintAlpha, pillTintSelected, pillTintSelectedAlpha, forBothTintSelected, forBothTintSelectedAlpha, patterns (list of records id, isNone, selected, thumb, and the original one-based number for each non-empty pattern), intensity (0..100), and themeRev."),
        LoomFunction("toggleBlur", kind: .action, access: .app, summary: "Toggles Gaussian blur on the current photo or non-pattern file wallpaper."),
        LoomFunction("toggleForBoth", kind: .action, access: .app, summary: "Toggles applying the chat wallpaper for both participants in a 1-on-1 chat."),
        LoomFunction("selectColor", ["index"], kind: .action, access: .app, summary: "Selects the colour swatch at index in the colour editor."),
        LoomFunction("addColor", kind: .action, access: .app, summary: "Duplicates the currently selected colour swatch (up to 4 colours) and selects the added swatch."),
        LoomFunction("removeColor", kind: .action, access: .app, summary: "Removes the currently selected colour swatch when more than one colour is present."),
        LoomFunction("setColor", ["hex"], kind: .action, access: .app, summary: "Sets the currently selected colour swatch to the \"#RRGGBB\" colour hex and updates the preview wallpaper."),
        LoomFunction("rotate", kind: .action, access: .app, summary: "Steps a 2-colour gradient's rotation angle by 45 degrees (wrapping 360 to default) or resets rotation on a 3-4 colour gradient."),
        LoomFunction("openPattern", kind: .action, access: .app, summary: "Applies the first available pattern wallpaper when opening the pattern drawer from a solid or gradient wallpaper."),
        LoomFunction("selectPattern", ["id"], kind: .action, access: .app, summary: "Applies the pattern wallpaper with this id using the current colours and intensity, or removes the pattern when id is \"none\" or empty."),
        LoomFunction("setIntensity", ["value"], kind: .action, access: .app, summary: "Sets the pattern intensity (0 to 100) on the current pattern wallpaper."),
        LoomFunction("share", kind: .action, access: .app, summary: "Opens the share sheet with the current wallpaper's Telegram bg/ link."),
        LoomFunction("apply", kind: .action, access: .app, summary: "Crops and caches the wallpaper if needed, saves it globally or for the chat/message, and invokes the completion callback."),
        LoomFunction("openPremium", kind: .action, access: .app, summary: "Opens the Telegram Premium features modal when applying a chat wallpaper for both users requires Premium."),
    ])
}

extension LoomTelegramLibraries {
    public static let affiliateLink = LoomLibrary(name: "affiliateLink", summary: "The referral link for the affiliate program opened by this screen.", functions: [
        LoomFunction("recipients", kind: .source, access: .app, summary: "Loads the account, channel or group the displayed link belongs to and the eligible recipients of commission. Returns {initial, choices}. initial is nil if the original recipient is unavailable, or a record with its decimal-string peer id, title and avatar image name. choices is the list of eligible peer ids."),
        LoomFunction("recipientMenu", ["event", "selected"], kind: .action, access: .app, summary: "Opens the eligible recipient menu at the invoking control using each peer's avatar and account type. selected is the current recipient's decimal-string peer id. Picking a recipient runs on event(id); dismissing the menu runs nothing."),
        LoomFunction("connect", ["event", "id"], kind: .action, access: .app, summary: "Connects the bot whose program opened this screen to the eligible recipient with this decimal-string peer id. Runs on event(recipient, link) on success, with a recipient record like recipients.initial and a link record with url and participants. Failure replies with nil for both."),
        LoomFunction("copyLink", ["url"], kind: .action, access: .app, summary: "Copies the full referral link to the Mac clipboard. Use the original URL rather than the shortened display text."),
        LoomFunction("displayLink", ["url"], access: .public, summary: "Keeps the first 16,384 UTF-16 code units of a referral link for display. The original URL is still used when copying."),
        LoomFunction("replacePlaceholder", ["template", "placeholder", "value"], access: .public, summary: "Substitutes one referral placeholder using Foundation's Unicode matching, which preserves composed characters at the match boundaries."),
    ])
}

extension LoomTelegramLibraries {
    public static let similarBots = LoomLibrary(name: "similarBots", summary: "The Similar Bots tab on a bot's profile, with recommended bots and the Premium offer to expand recommendations.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: ready (true after the first snapshot), bots (nil when recommendations are unavailable, otherwise ordered rows with id, avatar, title, status, mark, markWidth, leftMark and trust), isPremium (the viewer's subscription), plain (the theme uses a flat list), palette (nil without a profile palette, otherwise background, text, status and separator colors), and promo (localized text spans with the Premium link and the configured recommendation limit)."),
        LoomFunction("openChat", ["id"], kind: .action, access: .app, summary: "Opens the recommended bot chat by its packed peer ID string, using the similar-peers navigation and recording the recommendation selection with the originating profile's analytics context."),
        LoomFunction("showPremium", kind: .action, access: .app, summary: "Records selection of the Similar Bots Premium offer and opens Premium onboarding at the recommendations benefit."),
    ])
}

extension LoomTelegramLibraries {
    public static let starGiftNftValue = LoomLibrary(name: "starGiftNftValue", summary: "Sale history and marketplace listings for the collectible gift that opened the value modal.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Reads the selected gift's valuation. Returns ready, title, number, valueIsAverage, isLastSaleOnFragment, value, initialSalePrice, lastSalePrice, averagePrice and floorPrice (all in minor units of currency), initialSaleDate and lastSaleDate (localized full dates), initialSaleStars (whole Stars), listedCount, fragmentListedCount, fragmentListedUrl, baseSticker and modelSticker (registered sticker names). Missing sales, prices, listings and model are nil."),
        LoomFunction("labelWidth", ["labels"], access: .public, summary: "Measures the widest of the supplied sale-table labels using the app's 13-point body text font."),
        LoomFunction("listingSpans", ["text", "url", "sticker"], access: .public, summary: "Builds linked text spans for a localized marketplace listing, replacing its first clown emoji placeholder with the supplied inline gift sticker."),
        LoomFunction("openMarketplace", kind: .action, access: .app, summary: "Opens Telegram marketplace listings for the base gift supplied when the value modal was opened."),
    ])
}

extension LoomTelegramLibraries {
    public static let awaitingReset = LoomLibrary(name: "awaitingReset", summary: "The sign-in step shown while a password-protected account waits for its reset.", sensitive: .account, functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record with ready (false until the sign-in flow supplies the step), protectedUntil (Unix seconds when the reset becomes possible, 0 when it already is) and number (the account's phone number formatted for display)."),
        LoomFunction("info", ["text"], access: .app, summary: "Turns the localized explanation into text spans: parts between double asterisks become 15 pt medium, the rest 13.5 pt regular, all in the secondary colour."),
        LoomFunction("reset", kind: .action, access: .app, summary: "Asks the sign-in flow to reset the account; it confirms first and shows progress."),
    ])
}

extension LoomTelegramLibraries {
    public static let frozenAccount = LoomLibrary(name: "frozenAccount", summary: "The notice shown to the current account when Telegram restricts it to read-only mode pending an appeal.", functions: [
        LoomFunction("deadline", kind: .source, access: .app, summary: "Provides the Unix timestamp in seconds when Telegram will delete the frozen account if its appeal is unsuccessful. Returns zero when the server supplies no deadline."),
        LoomFunction("formatDeadline", ["timestamp"], access: .app, summary: "Formats a deadline with Telegram's localized full date and the system's time format."),
        LoomFunction("openAppeal", kind: .action, access: .app, summary: "Opens the account's configured appeal link in Telegram, with the usual chat navigation checks. Uses the SpamBot link when the server supplies no URL."),
    ])
}

extension LoomTelegramLibraries {
    public static let similarChannels = LoomLibrary(name: "similarChannels", summary: "Recommendations for the channel that opened this screen, with the subscriber counts and Telegram Premium upsell used in the Similar Channels tab.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Watches the ordered recommendations and the account's Premium status. Returns available (whether there is a recommendation payload), channels (records with a packed decimal peer id, title, localized subscriber status, avatar image name, right mark and its width, left verification mark and VoiceOver trust label), isPremium, limit (the number of recommendations Premium unlocks), hasProfileTheme, and plain (whether list and row backgrounds share the same color)."),
        LoomFunction("open", ["peerId"], kind: .action, access: .app, summary: "Opens the chat for a recommended channel's packed decimal peer ID and records the recommendation selection with the source channel's analytics context."),
        LoomFunction("premium", kind: .action, access: .user, summary: "Opens Telegram Premium from the Similar Channels upsell and records the recommendation selection."),
    ])
}

extension LoomTelegramLibraries {
    public static let inactiveChannels = LoomLibrary(name: "inactiveChannels", summary: "Helps an account that reached its membership limit leave inactive groups and channels or see the higher Telegram Premium limit.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Emits a record with isPremium, premiumIsBlocked, freeLimit, premiumLimit, and channels. Channels is nil while loading, then a list in server order, filtered to visible chats. Each record has a string id, title, compactTitle for the leave confirmation, avatar image name, and activity with a unit (week, month or year) and integer count."),
        LoomFunction("upgrade", kind: .action, access: .app, summary: "Opens Telegram Premium for the increased group and channel membership limit, keeping the inactive channels modal behind it."),
        LoomFunction("leave", ["ids", "title", "text", "button"], kind: .action, access: .app, summary: "Requests to leave the selected visible groups and channels by their string ids. After the screen closes, uses the supplied title, text and button for the Lockdown destructive-action prompt when required. If authorized, shows progress while leaving the chats without reporting spam."),
    ])
}

extension LoomTelegramLibraries {
    public static let createChannel = LoomLibrary(name: "createChannel", summary: "Creates a broadcast channel, optionally with a required public username and a channel photo.", functions: [
        LoomFunction("options", kind: .source, access: .app, summary: "Watches whether a public username is required and which public chats the account can revoke to free a slot. Returns ready, requiresUsername, prefix, and channels sorted newest first, with id, avatar, title and public link status for each channel."),
        LoomFunction("validateUsername", ["username"], kind: .source, access: .app, summary: "Checks whether a proposed public channel username is valid and available. Returns nil for fewer than five UTF-16 units, otherwise emits the username and its checking, format or availability status."),
        LoomFunction("revoke", ["event", "peerId"], kind: .action, access: .app, summary: "Removes the public username of a chat from the displayed list after confirmation. Replies on event(success), where success is true if the chat was made private."),
        LoomFunction("pickPhoto", ["event"], kind: .action, access: .app, summary: "Opens the photo picker and circular crop editor. Replies on event(image) with an opaque image name if a photo was chosen. Cancelling keeps the previous photo and sends no reply."),
        LoomFunction("removePhoto", kind: .action, access: .app, summary: "Discards the chosen channel photo and its temporary file."),
        LoomFunction("create", ["event", "name", "about", "username", "photo"], kind: .action, access: .app, summary: "Creates the channel with a cancellable progress overlay, assigns its public username if supplied, and starts uploading the chosen photo. Replies on event(peerId, error, limit), with a decimal peer ID on success, a server message on failure (nil for a generic error, an empty string for cancellation), or limit true when the account needs to leave inactive channels."),
        LoomFunction("inactiveChannels", kind: .action, access: .app, summary: "Shows the inactive channels the account can leave to make room for creating a channel."),
    ])
}

extension LoomTelegramLibraries {
    public static let channelVisibility = LoomLibrary(name: "channelVisibility", summary: "The Channel Type / Group Type screen of a channel or group the account administers: public or private, the public link, the permanent invite link, collectible usernames, who can send messages, join approval and saving restrictions.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record with ready, kind (\"channel\" for a channel or supergroup, \"group\" for a basic group, \"none\" until the peer loads), isGroup (the header and texts speak of a group), broadcast (a channel, not a group), supergroup, addressName (the public username or nil), prefix (the link prefix shown before the username field), isNew (opened right after creating the chat), link (the permanent invite link as [\"url\", \"label\", \"joined\"] or nil), joined (up to three avatar names of people who joined by it), canOpenLink, revoke (nil while loading, otherwise the public chats to revoke for a free slot, newest first, with id, avatar, title and status), limit ([\"show\", \"free\", \"premium\", \"ratio\"]: show is true for a free account at the public link limit), usernames (id, username, active, editable), discussion (a discussion group of a channel), joinToSend, requestToJoin and copyProtected (the current flags)."),
        LoomFunction("check", ["name"], kind: .source, access: .app, summary: "Source: checks name as a public username of this chat. nil for nil, an empty name or the current username; otherwise a record name, status (\"checking\", \"invalid\", \"available\", \"purchaseAvailable\", \"taken\"), format (underscoreStart, underscoreEnd, digitStart, invalidCharacters or tooShort for a format error, otherwise empty) and color. Restarts on every new name."),
        LoomFunction("step", ["name"], kind: .action, access: .app, summary: "Records a step of the peer_info.visibility analytics flow by its raw name, e.g. select_public or toggle_restrict_forwarding."),
        LoomFunction("copy", ["url"], kind: .action, access: .app, summary: "Copies the invite link to the clipboard."),
        LoomFunction("share", ["url"], kind: .action, access: .app, summary: "Opens the share sheet for the invite link."),
        LoomFunction("revokeLink", kind: .action, access: .app, summary: "Revokes the permanent invite link with a progress overlay; the server makes a new one. Ask first with ui.confirm."),
        LoomFunction("manageLinks", kind: .action, access: .app, summary: "Pushes the Invite Links screen of this chat."),
        LoomFunction("openLink", ["row"], kind: .action, access: .app, summary: "Opens the permanent link's details (who joined) as a modal growing from the element with id row. Does nothing without an invite link manager."),
        LoomFunction("revokePeer", ["event", "peerId"], kind: .action, access: .app, summary: "After the user confirmed, removes the public username of the listed chat with this decimal peer id to free a slot. Replies on event(success)."),
        LoomFunction("setActive", ["name", "active"], kind: .action, access: .app, summary: "Shows (active true) or hides the collectible username name on the chat's profile. Ask first with ui.confirm."),
        LoomFunction("reorder", ["names"], kind: .action, access: .app, summary: "Saves the order of the chat's usernames: names is every username in the new order."),
        LoomFunction("fragment", ["name"], kind: .action, access: .app, summary: "Opens fragment.com/username/<name>, where a username that is for sale can be bought."),
        LoomFunction("premium", kind: .action, access: .app, summary: "Shows Telegram Premium from the public link limit."),
        LoomFunction("save", ["event", "selected", "username", "forwarding", "joinToSend", "approve"], kind: .action, access: .app, summary: "Saves the screen: selected (\"public\", \"private\" or nil for unchanged), username (the edited username or nil), forwarding (nil, or whether saving content is allowed), joinToSend (nil, \"everyone\" or \"members\") and approve (nil or join requests on). Asks before removing a public username, upgrades a basic group to a supergroup for a public link, then hands the (upgraded) peer id to whoever opened the screen. On failure shows the error or the inactive channels screen and replies on event()."),
    ])
}

extension LoomTelegramLibraries {
    public static let channelIntro = LoomLibrary(name: "channelIntro", summary: "The introduction shown before creating the first channel.", functions: [
        LoomFunction("next", kind: .action, access: .app, summary: "Continues to the New Channel screen. The introduction stays open under it and leaves the navigation stack once that screen is pushed."),
    ])
}

extension LoomTelegramLibraries {
    public static let newTodo = LoomLibrary(name: "newTodo", summary: "Creates or edits a checklist in the chat that opened the editor, or appends tasks to that chat's checklist message.", functions: [
        LoomFunction("initialData", kind: .source, access: .app, summary: "Source: checklist editor data. Publishes ready, mode (create, edit, or append), title and titleEntities, tasks with id, text, entities, enabled and taskId, the permission flags othersCanComplete and othersCanAdd, the limits titleLimit, taskTextLimit and taskLimit, whether emoji picking is available (premium), and the initial field id to focus, if any."),
        LoomFunction("rewrite", ["event", "draft"], kind: .action, access: .app, summary: "Starts the configured AI rewrite for a checklist draft with no message entities. Replies on event with a replacement record of title and task texts, or nil when the draft should be sent as entered. The original draft is not changed by this action."),
        LoomFunction("cancelRewrite", kind: .action, access: .app, summary: "Cancels this editor's pending AI rewrite and dismisses its title field glow."),
        LoomFunction("pasteTasks", ["text", "limit", "length"], access: .public, summary: "Splits pasted plain text into checklist task texts as the legacy editor did: the text is split at every line break, only the first limit lines are kept (blank ones count), each line is trimmed of whitespace and cut to length characters, and blank results are dropped. Returns a list of strings."),
        LoomFunction("save", ["event", "draft", "replacement"], kind: .action, access: .app, summary: "Sends a new checklist, edits the bound message, or appends the enabled tasks to it. Draft contains title, titleEntities, tasks and the permission flags from initialData. A non-nil replacement from rewrite applies to new checklists. Replies on event after handing the change to the chat or account."),
    ])
}

extension LoomTelegramLibraries {
    public static let groupCallInviteLink = LoomLibrary(name: "groupCallInviteLink", summary: "Actions for the conference call invite that opened this screen. The caller supplies the call reference and the screen supplies its current link.", functions: [
        LoomFunction("copy", ["link"], kind: .action, access: .user, summary: "Copies the current call invite URL to the Mac clipboard."),
        LoomFunction("share", ["link"], kind: .action, access: .app, summary: "Opens Telegram's recipient picker with the current call invite URL and no preselected recipients."),
        LoomFunction("join", kind: .action, access: .app, summary: "Looks up the latest information for the call with cancellable progress after the invite closes, opens or joins the call, and reports lookup or join failures."),
        LoomFunction("revoke", ["event", "link"], kind: .action, access: .app, summary: "Revokes the current invite URL if the account created the call, with cancellable progress. Replies to the named event with status (revoked, failed, or cancelled) and the replacement listener URL, or nil on failure or cancellation."),
    ])
}

extension LoomTelegramLibraries {
    public static let statsSections = LoomLibrary(name: "statsSections", summary: "Native child controllers available to the statistics container.", functions: [
        LoomFunction("available", kind: .source, access: .app, summary: "Returns the identifiers of the child controllers created for this screen: statistics, boosts, monetization, or stars."),
    ])

    public static let groupsStats = LoomLibrary(name: "groupsStats", summary: "Statistics for the Telegram group that opened the screen, including overview totals, chart availability, and rankings for members, administrators, and inviters.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Streams the group's statistics and requests on-demand charts. Dates contains the formatted start and end, or nil while loading. Overview contains each metric's current and previous counts and their compact display strings. Charts are keyed by graph id. Posters, admins, and inviters are in server order with packed decimal peer ids, Postbox title availability, and raw counts."),
        LoomFunction("openProfile", ["peerId"], kind: .action, access: .app, summary: "Opens the profile of a ranked member using their packed decimal peer id and the group statistics analytics context."),
    ])
}

extension LoomTelegramLibraries {
    public static let pollResults = LoomLibrary(name: "pollResults", summary: "The vote breakdown and voter lists for the public poll or quiz that opened this modal.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Watches the poll's voter pages and the chat's copy protection. Returns ready, question (rich text spans), canCopy and options in poll order. Each option has a base64 id, first (first choice on the original ballot), text spans, percent, votes from the message, the latest count when known, loaded, loading, canLoadMore and voters with id, name, avatar, date and profile marks for PeerRow."),
        LoomFunction("loadMore", ["optionId"], kind: .action, access: .app, summary: "Loads the next page of voters for the option with this base64 id when a page is available. The state source reports progress and the updated list."),
        LoomFunction("copy", ["field"], kind: .action, access: .app, summary: "Copies the whole question (field is question) or answer label (field is an option's base64 id), including custom emoji. Checks the chat's current copy permission before writing to the clipboard."),
    ])
}

extension LoomTelegramLibraries {
    public static let autoDownload = LoomLibrary(name: "autoDownload", summary: "Auto-download settings of one media type (photos, videos, files, voice, video messages or GIFs) opened from Data and Storage.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record with ready, privateChats, groupChats and channels (whether this media type downloads automatically there), fileSize (the optional size limit in bytes), sizeLimits (the selectable limits in bytes, in slider order), isVideo and preload (whether preloading larger videos is on). Refreshes after every change."),
        LoomFunction("toggle", ["field"], kind: .action, access: .app, summary: "Flips auto-download of this media type for privateChats, groupChats or channels and saves it."),
        LoomFunction("setSize", ["index"], kind: .action, access: .app, summary: "Sets the size limit of this media type to the step at index (0 is 1 MB, 7 is 2 GB) and saves it."),
        LoomFunction("setPreload", ["on"], kind: .action, access: .app, summary: "Turns preloading the first seconds of larger videos on or off for the account."),
    ])
}

extension LoomTelegramLibraries {
    public static let networkUsage = LoomLibrary(name: "networkUsage", summary: "Network usage statistics for the current Telegram account on this device.", functions: [
        LoomFunction("stats", kind: .source, access: .app, summary: "Source: returns ready, since (the formatted last Wi-Fi reset date, empty if never reset), and items. Each item has an id (messages, photos, videos, audio or files) and incoming and outgoing Wi-Fi byte counts. Refreshes after a reset."),
        LoomFunction("reset", kind: .action, access: .app, summary: "Resets both Wi-Fi and cellular traffic counters for this account and refreshes the statistics. Ask the user first with ui.confirm."),
    ])
}

extension LoomTelegramLibraries {
    public static let terms = LoomLibrary(name: "terms", summary: "The Terms of Service update the server asks the signed-in account to accept.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record with spans (the terms text as Text spans: bold, italic, and links for text URLs and @mentions), age (the minimum age the user must confirm before accepting, 0 when none) and active (false once the server no longer asks for these terms, for example after they were accepted on another device)."),
        LoomFunction("accept", ["event", "bot"], optional: 1, kind: .action, access: .app, summary: "Accepts the terms with a progress overlay and runs `on <event>()` when the server confirms. When bot is a non-empty @username, also opens that bot's chat (after the Lockdown Mode check for chats), as the terms text offered."),
        LoomFunction("deleteAccount", kind: .action, access: .app, sensitive: .account, summary: "Deletes the account for declining the terms (reason GDPR) with a progress overlay, then logs out. Irreversible: ask twice with ui.confirm first. Shows an error notice when the deletion fails."),
        LoomFunction("openLink", ["url"], kind: .action, access: .user, summary: "Opens a link from the terms text in the browser."),
    ])
}

extension LoomTelegramLibraries {
    public static let translate = LoomLibrary(name: "translate", summary: "Message translation and AI text editor modal bound to the active message or composer draft. App-shipped screens only.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record describing the translate or AI editor modal: ready, isInputMode, dismissOnly, hasSend, hasTranslateEntireChat, isRich, mode (\"translate\", \"style\" or \"fix\"), copyRestrictionKind (chat, group, channel or empty), canCopy, fromCode, fromLanguageKey, fromSpans, fromRichKey, fromRevealed, fromCanReveal, toCode, toLanguageKey, toneId, isDefaultTone, savedTone (optional record with an optional server title), tones (list of [\"id\", \"title\"]), styles (list of [\"id\", \"title\", \"fileId\", \"isCustom\", \"isAuthor\", \"slug\", \"authorUsername\"]; title is null for built-in labels), styleId, selectedAuthor, customPrompt, emojify, limitExceeded, isTranslating, hasTranslated, translatedSpans, translatedRichKey, loadingSpans, hasAlwaysUse, alwaysUse, canToggleAlwaysUse."),
        LoomFunction("languageMenu", ["selected"], access: .public, summary: "Returns ui.menu item records for all supported translation languages with country flag emoji, title, id (language code) and checked flag, placing the selected language first."),
        LoomFunction("setMode", ["mode"], kind: .action, access: .app, summary: "Switches the AI editor tab to \"translate\", \"style\" or \"fix\" and requests a fresh result."),
        LoomFunction("setFrom", ["code"], kind: .action, access: .app, summary: "Changes the source language code and re-requests the translation."),
        LoomFunction("setTo", ["code"], kind: .action, access: .app, summary: "Changes the target language code (remembering it for input mode) and re-requests the translation."),
        LoomFunction("setTone", ["toneId"], kind: .action, access: .app, summary: "Changes the translation tone (\"neutral\" or a tone id), notifies the caller and re-requests the translation."),
        LoomFunction("setStyle", ["styleId"], kind: .action, access: .app, summary: "Selects a rewrite style id (or \"prompt\" for a custom prompt) and requests the rewrite."),
        LoomFunction("toggleEmojify", kind: .action, access: .app, summary: "Toggles adding emoji to the AI editor result and re-requests."),
        LoomFunction("setCustomPrompt", ["prompt"], kind: .action, access: .app, summary: "Updates the single-use custom prompt text and schedules a debounced rewrite request."),
        LoomFunction("revealFrom", kind: .action, access: .app, summary: "Expands the collapsed source text or rich message."),
        LoomFunction("copyTranslation", kind: .action, access: .app, summary: "Copies the formatted translated text to the clipboard."),
        LoomFunction("translateEntireChat", kind: .action, access: .app, summary: "Triggers translating the entire chat for the current message."),
        LoomFunction("toggleAlwaysUse", kind: .action, access: .app, summary: "Toggles always applying the current AI editor settings in this chat; sends on alwaysUseFailed() if saving to the server fails."),
        LoomFunction("apply", ["send"], kind: .action, access: .app, summary: "Applies the AI editor result back to the composer (or sends immediately when send is true)."),
        LoomFunction("openAboutCocoon", kind: .action, access: .app, summary: "Opens the About Cocoon information modal."),
        LoomFunction("openPremium", kind: .action, access: .app, summary: "Opens Telegram Premium onboarding for AI compose limits."),
        LoomFunction("createStyle", kind: .action, access: .app, summary: "Opens the modal to create a new custom AI style and refreshes the style strip when saved."),
        LoomFunction("editStyle", ["styleId"], kind: .action, access: .app, summary: "Opens the editor modal for the custom AI style with this id and refreshes the style strip when saved."),
        LoomFunction("shareStyle", ["styleId"], kind: .action, access: .app, summary: "Opens the share dialog for the custom AI style's t.me/addstyle link."),
        LoomFunction("deleteStyle", ["styleId", "forAll"], kind: .action, access: .app, summary: "Deletes (when forAll is true) or unsaves the custom AI style with this id, removes it locally and re-requests. Confirm first with ui.confirmOption or ui.confirm."),
        LoomFunction("showStyleTooltip", ["anchorId", "text"], kind: .action, access: .app, summary: "Shows a tooltip with text pointing at the element with anchorId after a brief settle delay."),
        LoomFunction("showLimitNotice", kind: .action, access: .app, summary: "Shows the daily AI compose limit notice with title and description after a brief delay."),
    ])
}

extension LoomTelegramLibraries {
    public static let storySearch = LoomLibrary(name: "storySearch", summary: "The hashtag or venue story results opened by this screen.", functions: [
        LoomFunction("results", kind: .source, access: .app, summary: "Publishes ready, loading, hasCache, hasMore, totalCount, accountPeerId and ordered items. Each item supplies its story id, peerId, author, local date, thumbnail availability, optional duration and spoken duration, streamability, live photo status, optional views, abbreviatedViews for counts of at least 1000, and privacyBase (everyone 0, contacts 1, close friends 2, selected contacts 3)."),
        LoomFunction("venueDetails", kind: .source, access: .app, summary: "For a venue search, resolves the city and street and measures the distance from the user's current location. Publishes a record with optional city, street and formatted distance. A failed lookup leaves the corresponding fields empty."),
        LoomFunction("loadMore", kind: .action, access: .app, summary: "Requests the next page for this search or retries a failed page. The story list context coalesces requests while a page is loading."),
        LoomFunction("open", ["id"], kind: .action, access: .app, summary: "Opens the story viewer at the result with this id, using the existing search list for navigation between stories."),
    ])
}

extension LoomTelegramLibraries {
    public static let createBot = LoomLibrary(name: "createBot", summary: "Creates a Telegram bot managed by the bot that opened this form.", functions: [
        LoomFunction("managerAvatar", kind: .source, access: .app, summary: "Resolves the managing bot named when the form opened. Emits its peer avatar image name, or an empty string until it is resolved."),
        LoomFunction("username", ["text", "premium"], kind: .source, access: .app, summary: "Validates the editable username text, including the bot ending appended when needed, then checks availability on Telegram. Premium is the current account's subscription status. Emits text and premium echoed from the request, available (true only after Telegram confirms), the footer issue with its ending or limit data, and an error flag."),
        LoomFunction("create", ["name", "usernameText"], kind: .action, access: .app, summary: "Creates the bot with the given name and editable username text, applying the same suffix rules as the username check and using the managing bot and entry point supplied by the caller. Sends created(peerId, nil) on success, using a packed decimal peer ID, or created(nil, error) on failure or cancellation. The error's kind is failed, cancelled, or limitExceeded. Failed can include a username issue, with no issue for an unknown error. LimitExceeded includes premium, standardLimit and premiumLimit."),
        LoomFunction("successNotice", ["title", "text"], kind: .action, access: .app, summary: "Shows the timed, titled completion notice after a bot was created successfully."),
        LoomFunction("openPremiumLimits", kind: .action, access: .app, summary: "Shows the Telegram Premium offer attributed to the higher limits entry point, when a free account reaches its bot creation limit."),
        LoomFunction("suffix", ["text"], access: .public, summary: "Returns the ending that creation appends to the typed username text (bot), shown greyed right after the text while typing, or an empty string when the text already ends with one of the allowed endings."),
    ])
}

extension LoomTelegramLibraries {
    public static let RequestJoinMemberList = LoomLibrary(name: "RequestJoinMemberList", summary: "Lists and moderates pending requests to join the group or channel that opened this screen.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: the unfiltered join requests for the caller's chat, as a record with ready (first snapshot received), hasChat, channel (broadcast channel), loaded (first request page finished), count (server total), and requests (records with packed string id, avatar image name, title, optional about, and formatted request date)."),
        LoomFunction("search", ["query"], kind: .source, access: .app, summary: "Source: server search for pending requests in this chat. An empty query returns nil. A query returns a record with query, ready (first search page finished), count, and requests in the same format as state(). Changing the query cancels the previous search."),
        LoomFunction("review", ["id", "approve"], kind: .action, access: .app, summary: "Approves or dismisses one pending request in the caller's chat. Pass the requester's packed decimal peer id and true to approve or false to dismiss."),
        LoomFunction("reviewAll", ["approve"], kind: .action, access: .app, summary: "Approves all pending join requests in the caller's chat if approve is true, or dismisses all if false. Applies across all pages and search filters."),
        LoomFunction("loadMore", ["query"], kind: .action, access: .app, summary: "Loads another page of unfiltered requests for an empty query, or another page of the current search when query matches it."),
        LoomFunction("openInviteLinks", kind: .action, access: .app, summary: "Opens the chat's invite link management screen through the caller, keeping Join Requests in the navigation stack."),
        LoomFunction("noticeText", ["text"], access: .public, summary: "Removes double asterisk emphasis markers from the join approval message before it is shown as a plain toast."),
    ])
}

extension LoomTelegramLibraries {
    public static let StarAuctionPreview = LoomLibrary(name: "StarAuctionPreview", summary: "Live details and actions for the gift auction preview that was opened.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Publishes the optional gift title, the auction dates as text (start, end) and as Unix times (startDate, endDate, auctionStart: when early bidding opens), timeDifference (seconds to add to the device clock to get server time), schedule, quantities, current round, final availability and price, acquired and variant counts, and the footer gift image. The document works out upcoming, ended and the time left with time.now."),
        LoomFunction("countdown", ["seconds"], access: .app, summary: "Formats the time until bidding starts or the auction ends as days, hours and minutes."),
        LoomFunction("spans", ["markdown", "color", "gift", "chevron"], access: .app, summary: "Styles auction text with Markdown links, an optional inline gift and the first chevron image."),
        LoomFunction("tableLayout", ["width", "rows"], kind: .pure, access: .app, summary: "Measures the auction details table at the given screen width in points. Each row has a label, a value, and a star flag. Returns the width of the left column, the row heights, and the device's separator thickness."),
        LoomFunction("openAbout", kind: .action, access: .app, summary: "Opens the rules and bidding information for this gift auction."),
        LoomFunction("openLearn", kind: .action, access: .app, summary: "Opens Telegram's guide to Star Gifts."),
        LoomFunction("share", kind: .action, access: .app, summary: "Opens the share sheet with the link to this gift auction."),
        LoomFunction("copyLink", kind: .action, access: .app, summary: "Copies the link to this gift auction to the clipboard."),
        LoomFunction("openAcquired", kind: .action, access: .app, summary: "Loads and displays the gifts the current account acquired in this auction."),
        LoomFunction("openVariants", kind: .action, access: .app, summary: "Opens the model builder to preview this gift's collectible variants."),
    ])
}

extension LoomTelegramLibraries {
    public static let channelReactions = LoomLibrary(name: "channelReactions", summary: "Edits the allowed emoji reactions, paid reactions and maximum reactions per post for the channel that opened this screen.", functions: [
        LoomFunction("available", kind: .source, access: .app, summary: "The opening reaction catalog in server order. Each entry has an animation fileId as a decimal string and a reaction: an emoji record, a customId record, or the string stars."),
        LoomFunction("boostLevel", kind: .source, access: .app, summary: "Reads the channel's current boost level, or nil while it is unknown."),
        LoomFunction("pick", ["event", "anchor", "selected"], kind: .action, access: .app, summary: "Opens the channel reaction picker at the named element and checks the selected emoji file IDs (decimal strings). Each pick runs on <event>(fileId, emoji) and leaves the picker open."),
        LoomFunction("syncPicker", ["selected"], kind: .action, access: .app, summary: "Updates the open picker's checked items after the reaction editor changes. Pass the selected emoji file IDs as decimal strings."),
        LoomFunction("closePicker", kind: .action, access: .app, summary: "Dismisses the reaction picker if it is open."),
        LoomFunction("toggle", ["field", "text", "entities", "fileId", "emoji", "prepend"], kind: .action, access: .app, summary: "Removes the first custom emoji with this decimal-string file ID from the reaction editor with the field ID, or inserts the emoji at the caret (at the start when prepend is true), as a typed edit that runs the field's input event. Without the live field it edits text and entities and runs input(field, text, entities) itself."),
        LoomFunction("openPackBot", kind: .action, access: .app, summary: "Opens the Stickers bot inside Telegram so the user can create their own emoji pack."),
        LoomFunction("save", ["event", "enabled", "selected", "maximum", "paid"], kind: .action, access: .app, summary: "Updates this channel's reaction settings with the selected decimal-string emoji file IDs, optional maximum per post and optional paid-reaction flag. Disabling sends an empty allowed set. Shows cancellable progress and replies on <event>(status) with saved, boostRequired, failed or cancelled."),
        LoomFunction("showBoostInfo", kind: .action, access: .app, summary: "Shows this channel's boost requirements for custom reactions using the loaded channel boost status and the user's boosts."),
    ])
}

extension LoomTelegramLibraries {
    public static let editAccountInfo = LoomLibrary(name: "editAccountInfo", summary: "The signed-in user's Edit Profile screen, with live profile data, name and bio editing, birthday settings, and profile photo and video uploads.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Publishes the saved first and last name, bio and its availability and length limits, birthday and its privacy audience, username, formatted phone number, name color swatch, personal channel title, business settings availability, and avatar upload progress."),
        LoomFunction("save", ["firstName", "lastName", "about"], kind: .action, access: .app, summary: "Saves changed profile fields. Pass nil for unchanged fields and an empty string to clear a field. Reports saveFinished(status), with status saved, failed, or cancelled."),
        LoomFunction("open", ["section"], kind: .action, access: .app, summary: "Opens the requested Edit Profile destination: username, phone, name_color, personal_channel, birthday_privacy, chat_automation, business_hours, business_location, or logout."),
        LoomFunction("birthdayPicker", kind: .action, access: .app, summary: "Opens the birthday calendar. A selection runs birthdayPicked(timestamp) with the selected date in Unix seconds."),
        LoomFunction("setBirthday", ["date"], kind: .action, access: .app, summary: "Saves a birthday from the calendar's Unix timestamp or removes the birthday if date is nil. Reports birthdayFinished(status), with status saved, removed, flood, failed, or cancelled."),
        LoomFunction("bioLimit", ["kind", "length"], kind: .action, access: .app, summary: "Shows the Premium bio length limit using the attempted bio length. Edit Profile uses kind about when an over-limit draft is submitted."),
        LoomFunction("pickPhoto", ["kind"], kind: .action, access: .app, summary: "Starts choosing an avatar from a local photo or video (file), or composing an avatar from a sticker or emoji (customize)."),
        LoomFunction("cancelPhoto", kind: .action, access: .app, summary: "Cancels the active profile avatar upload."),
        LoomFunction("setActive", ["active"], kind: .action, access: .app, summary: "Cancels profile and birthday requests and pending avatar selection when Edit Profile is covered, and accepts new requests when it returns."),
        LoomFunction("cancelPending", kind: .action, access: .app, summary: "Cancels requests and pending avatar selection when Edit Profile leaves the navigation stack."),
    ])
}

extension LoomTelegramLibraries {
    public static let walletCollectible = LoomLibrary(name: "walletCollectible", summary: "TON wallet collectible details modal: live collectible state, gift attributes, paging, transfers, listing links, card customization and profile visibility.", functions: [
        LoomFunction("state", ["width"], parameterTypes: ["number"], optional: 1, kind: .source, access: .app, summary: "Publishes the collectible, listing, wallet and card state, attributes, gift traits, collectible serial number and artwork colors."),
        LoomFunction("headerText", ["titleRuns", "description", "width", "themeRevision"], access: .app, summary: "Shapes title runs and an optional description and returns their native spans and the measured title height."),
        LoomFunction("actionMetrics", ["buttons", "width", "gift", "darkInk", "themeRevision"], access: .app, summary: "Measures the native icons and shapes the localized action titles at the supplied button width."),
        LoomFunction("caption", ["text", "gift", "listed", "width", "themeRevision"], access: .app, summary: "Shapes the localized collectible caption and returns its text, native spans, spoken label and height."),
        LoomFunction("table", ["rows", "scale", "themeRevision"], access: .app, summary: "Measures localized collectible detail rows at the modal's fixed table width."),
        LoomFunction("previous", kind: .action, access: .app, summary: "Pages to the previous collectible in the wallet list when available and refreshes its gift traits and artwork."),
        LoomFunction("next", kind: .action, access: .app, summary: "Pages to the next collectible in the wallet list when available, refreshes its gift traits and artwork, and loads more pages near the end."),
        LoomFunction("transfer", ["event"], kind: .action, access: .app, summary: "Starts transferring the current collectible according to the wallet phase (recipient modal, signing-access restore or secret-phrase import). Replies on <event>(address) with the sent collectible address once the transfer succeeds."),
        LoomFunction("openTopUp", ["walletAddress"], kind: .action, access: .app, summary: "Opens the wallet Receive modal for walletAddress after the user confirms topping up Grams, while the modal is active and the wallet address matches."),
        LoomFunction("openOwnListing", kind: .action, access: .app, summary: "Opens Telegram's gift listing manager for the current collectible's own listing. Call after closing the modal with ui.done."),
        LoomFunction("openTrait", ["key"], kind: .action, access: .app, summary: "Opens the gift attribute variants browser for trait key (model, backdrop or symbol) of the current gift."),
        LoomFunction("openValue", kind: .action, access: .app, summary: "Opens the gift valuation breakdown screen for the current unique gift."),
        LoomFunction("toggleProfile", ["event"], kind: .action, access: .app, summary: "Toggles whether the current gift is displayed on the user's Telegram profile. Replies on <event>(outcome) with shown, hidden or error."),
        LoomFunction("performCardAction", ["color", "event"], kind: .action, access: .app, summary: "Applies or removes the gift's wallet card colour (color true) or adds/removes the gift sticker on the wallet card (color false), morphing from the gift artwork when possible. Replies on <event>() so the modal can close with ui.done."),
        LoomFunction("restrictColor", ["anchor", "event"], kind: .action, access: .app, summary: "Shows the rich tooltip listing collections eligible for wallet card backgrounds, anchored to the element with id anchor (or the modal when empty). Clicking a collection link in the tooltip replies on <event>() and opens that collection in the gift store."),
        LoomFunction("copy", ["text"], kind: .action, access: .user, summary: "Copies a collectible address or gift link to the clipboard through the wallet environment."),
        LoomFunction("shareLink", ["url"], kind: .action, access: .app, summary: "Opens Telegram's share picker for the gift link url."),
    ])
}

extension LoomTelegramLibraries {
    public static let businessMessage = LoomLibrary(name: "businessMessage", summary: "Edits the current account’s automatic greeting or away message, using the kind supplied when the screen opens.", functions: [
        LoomFunction("data", kind: .source, access: .app, summary: "Publishes saved settings and the live shortcut preview. saved holds enabled, shortcutId, recipientMode (all or selected), include and exclude (lists of packed peer and category IDs as strings), schedule (always, outside or custom), start and end (Unix seconds or nil), offline and period (inactivity in days). shortcut is nil when absent, or a record with id (nil until synced), avatar, title, preview spans and message count."),
        LoomFunction("recipients", ["ids"], kind: .source, access: .app, summary: "Resolves packed peer and category IDs as strings into visible recipient rows with id, avatar, title, isContact (a boolean for chats, nil for categories) and badge details. Categories come before chats. Hidden chats stay in the settings and do not appear in the rows."),
        LoomFunction("now", access: .app, summary: "Returns the current Unix timestamp in whole seconds for initializing or adjusting custom away schedules."),
        LoomFunction("dateLabel", ["timestamp"], access: .app, summary: "Formats Unix seconds as the away schedule’s localized date and time, including the relative labels for today and tomorrow."),
        LoomFunction("openEditor", ["shortcutId"], kind: .action, access: .app, summary: "Opens the automatic message editor chat for the screen’s message type and shortcut ID. Pass nil to start a new message."),
        LoomFunction("deleteShortcut", ["shortcutId"], kind: .action, access: .app, summary: "Immediately deletes the saved quick-reply shortcut with this ID. The screen manages the draft’s enabled state and saves it independently."),
        LoomFunction("pickRecipients", ["event", "mode", "ids"], kind: .action, access: .app, summary: "Opens the business chat picker with the current packed IDs selected. Mode all picks exclusions and offers Existing Chats, while selected picks inclusions and offers New Chats. Calls on event(mode, ids) with both the picked IDs and any hidden selections preserved from the original list."),
        LoomFunction("save", ["draft", "shortcutId"], kind: .action, access: .app, summary: "Writes the screen’s automatic message settings. draft has the fields of data().saved. When enabled, saves the supplied shortcut ID with the draft’s active recipient list and away schedule or greeting inactivity period. When disabled, removes the configuration."),
    ])
}

extension LoomTelegramLibraries {
    public static let premiumStatus = LoomLibrary(name: "premiumStatus", summary: "Provides the emoji status and quick reaction pickers. Each picker reads its own account catalogs and returns a choice to the control that opened it.", functions: [
        LoomFunction("catalog", kind: .source, access: .app, summary: "Streams the picker catalog with its ready flag, current Premium and expiry state, ordered emoji sections, installed pack tabs and search categories. Emoji records use decimal file IDs and carry their media name, label, selection, lock and reaction type."),
        LoomFunction("search", ["query", "category"], kind: .source, access: .app, summary: "Searches the current emoji catalog. Use typed text or a category ID. Emits a record with loading and matching items. An empty query and category return no search results."),
        LoomFunction("duration", ["seconds"], access: .public, summary: "Formats a duration in seconds using Telegram’s localized, single-unit duration format for status expiry and timer menus."),
        LoomFunction("choose", ["event", "file", "timeout", "element"], kind: .action, access: .app, summary: "Prepares the selected emoji, its collectible when present, the optional status duration and the tile’s animation origin. Replies on event(token) with the session’s one-use result token or nil for an invalid choice. Pass the token to ui.done to deliver the choice."),
        LoomFunction("setQuick", ["file"], kind: .action, access: .app, summary: "Sets this emoji as the account’s quick reaction from the context menu without dismissing the picker."),
        LoomFunction("copy", ["file"], kind: .action, access: .app, summary: "Copies a reaction as standard emoji text or a rich custom emoji to the system clipboard."),
        LoomFunction("clearRecent", kind: .action, access: .app, summary: "Clears the current account’s recent reactions. The catalog source reports the resulting list."),
        LoomFunction("install", ["pack"], kind: .action, access: .app, summary: "Installs the featured emoji pack with this ID. The catalog source reports installation and moves the pack among the installed packs."),
        LoomFunction("removePack", ["pack"], kind: .action, access: .app, summary: "Removes the emoji pack with this ID from the current account’s installed packs. The catalog refreshes when the removal is applied."),
        LoomFunction("movePack", ["from", "to"], kind: .action, access: .app, summary: "Moves the installed emoji pack with ID from to the previous position of the installed pack with ID to and synchronizes the new order."),
        LoomFunction("openPremium", ["reason"], kind: .action, access: .app, summary: "Opens the Premium page for the picker’s emoji pack unlock when reason is \"pack\"."),
        LoomFunction("applyFocus", ["file"], kind: .action, access: .app, summary: "In Debug builds on macOS 13 and later, saves the chosen emoji for the system Focus Filter."),
    ])
}

extension LoomTelegramLibraries {
    public static let audioVolume = LoomLibrary(name: "audioVolume", summary: "The playback volume of the inline audio player above the chat, for the volume popover its speaker button opens.", functions: [
        LoomFunction("apply", ["volume"], kind: .action, access: .app, summary: "Saves volume (0 is muted, 1 is full) as the app's audio playback volume preference and applies the saved value to the player that opened the popover, if it is still playing."),
    ])
}

extension LoomTelegramLibraries {
    public static let groupCallScreen = LoomLibrary(name: "groupCallScreen", summary: "Live state and controls for an active Telegram group call, voice chat, conference call or live stream window. Bound to the call session that opened the window.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: emits a live record describing the active call window (ready, title, statusText, statusCount, speakingNames, isRecording, isStream, isConference, isScheduled, scheduleLate, scheduleTimerText, schedulePulse, scheduleDateText, subscribedToScheduled, noStream, noStreamTimedOut, noStreamErrorText, mode, networkState, isMuted, canUnmute, cantUnmute, raisedHand, canManageCall, isCreator, hasVideo, hasScreencast, isVideoEnabled, videoLimit, presentingPeerName, hasMessagesSetting, commentsEnabled, messageInputOpen, messageLimit, hasActiveVideos, hasMainVideo, videoLimitPlaceholder, videoLimitAvatar, videoAreaHeight, isFullScreen, windowIsFullscreen, windowPinned, hideParticipants, controlsHidden, controlsTooltip, showConferenceKey, encryptionKeyEmoji, blobState, blobActive, myAudioLevel, canInvite, hasVerticalPeers, videoMode, tooltipSpeaker, videoTiles, members, messages, captionText)."),
        LoomFunction("captionLayout", ["text", "width", "height"], access: .app, summary: "Measures visible transcript lines within the available bounds and returns their dimensions, visible text and shaped text spans."),
        LoomFunction("leave", ["terminate"], kind: .action, access: .app, summary: "Leaves the group call; when terminate is true and the user can manage the call, ends the call for all participants."),
        LoomFunction("openSettings", ["anchor"], kind: .action, access: .app, summary: "Opens the group call settings modal using the originating call control as its transition source."),
        LoomFunction("toggleSpeaker", kind: .action, access: .app, summary: "Toggles the local participant's microphone mute state and updates any open screen capture picker."),
        LoomFunction("raiseHand", kind: .action, access: .app, summary: "Sends a request to speak in a muted voice chat so admins can allow the user to unmute."),
        LoomFunction("playRaiseHandAnimation", kind: .action, access: .app, summary: "Plays the raise-hand animation on the center speak button."),
        LoomFunction("startVoiceChat", kind: .action, access: .app, summary: "Starts a scheduled voice chat immediately (for call managers)."),
        LoomFunction("toggleReminder", ["subscribe"], kind: .action, access: .app, summary: "Subscribes or unsubscribes from the start notification of a scheduled voice chat."),
        LoomFunction("toggleWindowFullScreen", kind: .action, access: .app, summary: "Resets window level to normal and toggles macOS fullscreen for a live stream window."),
        LoomFunction("zoomWindow", kind: .action, access: .user, summary: "Zooms or restores the group call window when the title bar is double-clicked."),
        LoomFunction("setWindowPinned", ["pinned"], kind: .action, access: .user, summary: "Pins the group call window floating above other windows when pinned is true, or returns it to the normal window level."),
        LoomFunction("togglePeersHidden", kind: .action, access: .user, summary: "Shows or hides the right-hand participants panel in fullscreen video mode."),
        LoomFunction("stopRecording", kind: .action, access: .app, summary: "Stops an active call recording on the server. Confirm with groupCallScreen.confirm first."),
        LoomFunction("shareVideo", ["takeFirst"], kind: .action, access: .app, summary: "Shares camera video in the call; opens the device picker unless takeFirst is true, which picks the default camera directly."),
        LoomFunction("cancelShareVideo", kind: .action, access: .app, summary: "Stops sharing local camera video in the call."),
        LoomFunction("hasScreencastPicker", kind: .pure, access: .app, summary: "Returns whether this call already has a reusable screen capture picker."),
        LoomFunction("hideSharePicker", kind: .action, access: .app, summary: "Hides the active capture picker before confirming a new screen share."),
        LoomFunction("shareScreencast", ["takeFirst"], kind: .action, access: .app, summary: "Shares a screen or window in the call; opens the capture picker unless takeFirst is true, which picks the default screen directly."),
        LoomFunction("cancelShareScreencast", kind: .action, access: .app, summary: "Stops sharing the local screen in the call."),
        LoomFunction("inviteMembers", kind: .action, access: .app, summary: "Opens the peer picker to invite members into the voice chat or conference call."),
        LoomFunction("shareInviteLinks", kind: .action, access: .app, summary: "Opens the share invite link modal for the active conference call."),
        LoomFunction("invitePeer", ["peerId"], kind: .action, access: .app, summary: "Directly invites the peer with the given decimal peer id string to join the call."),
        LoomFunction("openPeerMenu", ["peerId"], kind: .action, access: .app, summary: "Opens the dark participant context menu for the peer with the given decimal peer id string (profile, volume, mute, pin video, remove, discard invite)."),
        LoomFunction("focusVideo", ["endpointId"], kind: .action, access: .user, summary: "Focuses the video endpoint with the given id, toggles focus off if already focused, or clears focus and permanent pin when empty."),
        LoomFunction("pinVideo", ["endpointId"], kind: .action, access: .user, summary: "Permanently pins the given video endpoint as the main video tile."),
        LoomFunction("unpinVideo", kind: .action, access: .user, summary: "Removes the permanent pin on the active video tile and excludes it from auto-pinning."),
        LoomFunction("dismissTooltip", ["kind"], kind: .action, access: .user, summary: "Dismisses the controls hint tooltip for camera or micro for the rest of the call."),
        LoomFunction("setShowConferenceKey", ["show"], kind: .action, access: .user, summary: "Expands or collapses the end-to-end encryption emoji verification overlay for conference calls."),
        LoomFunction("setMessageInputOpen", ["open"], kind: .action, access: .app, summary: "Opens or closes the in-call message and reaction composer overlay."),
        LoomFunction("openMessageEmoji", kind: .action, access: .app, summary: "Opens the emoji picker beside the message field and inserts the selected emoji at the caret."),
        LoomFunction("openMessageLink", ["messageId", "token"], kind: .action, access: .app, summary: "Opens the link represented by an opaque token in the given visible group call message using Telegram's link executor."),
        LoomFunction("sendMessage", ["text", "entities"], kind: .action, access: .app, summary: "Sends a formatted text message with rich text entities to the group call and closes the composer."),
        LoomFunction("loadMore", kind: .action, access: .app, summary: "Requests the next page of group call participants when scrolled near the bottom."),
        LoomFunction("confirm", ["event", "header", "text", "ok"], kind: .action, access: .user, summary: "Shows a dark confirmation alert over the call window and invokes on <event>() when confirmed."),
        LoomFunction("confirmOption", ["event", "header", "text", "ok", "option"], kind: .action, access: .user, summary: "Shows a dark confirmation alert with a checkbox option over the call window and invokes on <event>(checked) when confirmed."),
    ])
}

extension LoomTelegramLibraries {
    public static let businessChatbot = LoomLibrary(name: "businessChatbot", summary: "Configures the Telegram Business bot that can manage the account's chats, profile, gifts and stories.", functions: [
        LoomFunction("settings", kind: .source, access: .app, summary: "Loads the connected bot and settings once. The record contains ready, bot (nil or id, title, username, link, avatar and business support), access (all or selected), include and exclude (peer and category ID strings), rights (permission IDs), and saved (the comparable value from configuration)."),
        LoomFunction("findBots", ["query"], kind: .source, access: .app, summary: "Searches for bots matching the entered username or link. An empty query returns nil. Otherwise emits a loading record followed by a list of matching bot records in bots."),
        LoomFunction("chats", ["ids"], kind: .source, access: .app, summary: "Resolves category rows and visible chat IDs from the selected IDs. Returns categories (records with id, title and avatar), peers (chat ID strings) and contacts (the subset of chat IDs belonging to contacts)."),
        LoomFunction("configuration", ["bot", "access", "include", "exclude", "rights"], access: .app, summary: "Builds a comparable configuration for saving from a bot ID string, access mode, included and excluded chat or category IDs, and enabled permission IDs. Returns nil to disconnect the bot."),
        LoomFunction("permissionCounter", ["count", "expanded"], access: .app, summary: "Provides the permission group's fraction and disclosure arrow as a themed image record with name, width and height. Pass the fraction as text, such as 2/4, and whether the group is expanded."),
        LoomFunction("pickChats", ["event", "list", "access", "ids"], kind: .action, access: .app, summary: "Opens the business chat picker for the include or exclude list with the current selection and access mode. Replies to event with the selected ID strings, preserving previously selected hidden chats."),
        LoomFunction("save", ["configuration"], kind: .action, access: .app, summary: "Saves the configuration returned by configuration, or disconnects the current bot when passed nil."),
    ])
}

extension LoomTelegramLibraries {
    public static let walletMoveGift = LoomLibrary(name: "walletMoveGift", summary: "Layout for the path shown when moving a gift to the wallet.", functions: [
        LoomFunction("path", ["titles", "width"], access: .app, summary: "Measures the three path labels at the modal width and returns the items and row height."),
    ])
}

extension LoomTelegramLibraries {
    public static let walletGiftDeposit = LoomLibrary(name: "walletGiftDeposit", summary: "The confirmation that moves a collectible gift from the wallet to the account's gifts.", functions: [
        LoomFunction("fee", kind: .source, access: .app, summary: "Emits the formatted numeric Gram amount once when a network fee estimate is available."),
    ])
}

extension LoomTelegramLibraries {
    public static let walletReceive = LoomLibrary(name: "walletReceive", summary: "Receive modal for a TON wallet address: clipboard copy, onramp Gram purchase flow and wallet-styled alerts.", sensitive: .money, functions: [
        LoomFunction("artwork", ["address", "ringText", "qrPayload"], access: .app, summary: "Returns the ring and qr resource names for the supplied ring text and QR payload. An empty payload has no QR image."),
        LoomFunction("copy", ["address"], kind: .action, access: .app, summary: "Copies address to the Mac clipboard using the wallet environment."),
        LoomFunction("buy", ["event", "address"], kind: .action, access: .app, summary: "Starts the onramp purchase session for address with modal progress and prepares its navigation. Replies to on <event>(status) with \"ready\" (call ui.done and walletReceive.openOnramp), \"unavailable\", or \"failed\"."),
        LoomFunction("openOnramp", kind: .action, access: .app, summary: "Runs the onramp navigation prepared by the last successful walletReceive.buy call, consuming it. Call right after ui.done."),
        LoomFunction("alert", ["title", "info"], kind: .action, access: .app, summary: "Shows a wallet-styled alert with title, info and an OK button."),
    ])
}

extension LoomTelegramLibraries {
    public static let walletPeerBalance = LoomLibrary(name: "walletPeerBalance", summary: "A peer's public TON wallet balance card shown over the window from the peer info header.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Returns a record with own (the peer is the signed-in account), showsInfo (another peer while the user has no wallet), walletAvailable (the wallet is enabled by the app configuration), name (the peer's title), hasBalance (the peer's wallet card has a balance), balance (that balance formatted in TON) and address (the card's wallet address)."),
        LoomFunction("openWallet", kind: .action, access: .app, summary: "Opens the signed-in account's own wallet."),
        LoomFunction("info", kind: .action, access: .app, summary: "Opens the wallet explanation modal for a user who has no wallet yet."),
        LoomFunction("send", kind: .action, access: .app, sensitive: .money, summary: "Starts sending money to the peer."),
        LoomFunction("receive", kind: .action, access: .app, summary: "Opens the receive modal with the QR code of the peer's wallet address."),
    ])
}

extension LoomTelegramLibraries {
    public static let authUpdate = LoomLibrary(name: "authUpdate", summary: "The staged Telegram desktop application update shown at the bottom of the login screen.", functions: [
        LoomFunction("status", kind: .source, access: .app, summary: "Reports the installer phase as unavailable, ready, critical, or installing, and ages (whether the banner escalates from the accent to the important and the critical tint over time, false for App Store updates). Also provides the readable text and spinner colors for the accent, important and critical banner tints in the current theme."),
        LoomFunction("install", kind: .action, access: .app, summary: "Invokes the desktop updater to install the staged Telegram update and relaunch the app."),
    ])
}

extension LoomTelegramLibraries {
    public static let changePhoneIntro = LoomLibrary(name: "changePhoneIntro", summary: "Data for the settings page that explains how to change the signed-in account's phone number.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Returns peer (nil before the signed-in account's peer loads, then a record with formattedPhone, which is nil when missing or hidden), showsSticker (the caller's SIM illustration setting), and stickerAvailable (whether the local animation is available, or nil when disabled)."),
    ])
}

extension LoomTelegramLibraries {
    public static let selectPeers = LoomLibrary(name: "selectPeers", summary: "Peer picker for selecting contacts, chats, group or channel members, or filter categories. Per-screen capabilities bound to the picker's behavior, preselection, and confirmation callback.", functions: [
        LoomFunction("initial", kind: .source, access: .app, summary: "Publishes the picker's opening configuration as a record: ready (true once preselected peers have been resolved), selected (ordered list of preselected peer records with peerId and title (the compact display title, possibly empty)), limit (maximum selectable peers, 1 for single-pick mode, 0 or a large integer for multi-pick), okTitle (caller’s confirm button label), behaviorTitle (optional behavior override), preventsConcurrent (true when empty confirmation is disabled and a pending confirmation shows an inviting state), isNewGroup (true for the pushed new-group flow where empty next is allowed and limits are shown), maxGroupMembers (server group member limit when isNewGroup is true, 0 otherwise), and maxSupergroupMembers (server supergroup member limit shown in the header counter, 0 otherwise)."),
        LoomFunction("entries", kind: .source, access: .app, summary: "Streams the picker's rows from the configured behavior for the current search query, filtered for hidden chats. Publishes a record with ready (true once the first list arrives), revision (increments when the query changes), and items in callback and image registration order. Peer items carry peerId, shortTitle, title, avatar, isSavedMessages, native badge and mark resources, markWidth, trustFlags (verified = 1, fake = 2, scam = 4), native presence text and its accent match, enabled, selectLeft, passLeft and actions. When there is no displayable native presence, details contains the peer type, optional savedStatus, addressName and subscribers, hasPresence, ignoreStatus and native color matches. Other kinds are separator (title), actionButton (title, color, icon, iconWidth, iconHeight, closes), requirements (spans), searchEmpty (icon and dimensions), and botRequestEmpty (spans, requirements, button)."),
        LoomFunction("search", ["query"], kind: .action, access: .app, summary: "Updates the live search query fed into the picker's behavior without restarting long-lived subscriptions."),
        LoomFunction("confirm", ["event", "ids"], kind: .action, access: .app, summary: "Persists the selected peers to Postbox and runs the caller's confirmation signal with the ordered decimal peer id strings. Replies to on <event>(accepted, ids) with accepted true when confirmed or false when rejected or cancelled."),
        LoomFunction("proceed", ["ids"], kind: .action, access: .app, summary: "Delivers the ordered decimal peer id strings to the pushed compose flow without popping the screen so the next step can push over it."),
        LoomFunction("action", ["id"], kind: .action, access: .app, summary: "Runs the callback for an actionButton entry (such as invite via link, create group or channel, or a custom top item) identified by its entry id."),
        LoomFunction("peerAction", ["id", "actionId"], kind: .action, access: .app, summary: "Runs a trailing right-action button callback (such as direct video or audio call invite) on the peer row identified by decimal peer id string and numeric actionId string."),
        LoomFunction("menu", ["id"], kind: .action, access: .app, summary: "Resolves and displays the behavior's context menu for the peer row identified by decimal peer id string, if the behavior provides contextMenuItems."),
        LoomFunction("limitReached", kind: .action, access: .app, summary: "Notifies the behavior that the selection limit was reached, playing the beep or showing the behavior's custom limit alert."),
        LoomFunction("groupedCount", ["count"], access: .public, summary: "Formats one integer with the picker’s system-locale decimal formatter."),
    ])
}

extension LoomTelegramLibraries {
    public static let entertainmentSidebar = LoomLibrary(name: "entertainmentSidebar", summary: "Availability and lifecycle of the shared emoji, sticker and GIF picker when it occupies the chat's trailing sidebar.", functions: [
        LoomFunction("canSendMessages", kind: .source, access: .app, summary: "Watches the selected chat and reports whether it can send messages, including permission rules for a selected topic or thread. Emits false when no chat is selected or its peer is missing."),
        LoomFunction("pickerWillAppear", ["animated"], kind: .action, access: .app, summary: "Dismisses the floating picker without animation, attaches the same picker to the sidebar, suppresses its own background and tab edge, and starts preparing its contents."),
        LoomFunction("pickerDidAppear", ["animated"], kind: .action, access: .app, summary: "Lets the mounted picker finish appearing, including preparing hidden tabs and registering its keyboard handlers."),
        LoomFunction("pickerWillDisappear", ["animated"], kind: .action, access: .app, summary: "Lets the picker begin disappearing, suspend its panel data and remove its window keyboard handlers."),
        LoomFunction("pickerDidDisappear", ["animated"], kind: .action, access: .app, summary: "Restores the picker's own background and tab edge for floating use and finishes dismissal, including closing its Premium overlay."),
    ])
}

extension LoomTelegramLibraries {
    public static let dateSelector = LoomLibrary(name: "dateSelector", summary: "The date and time picker that schedules a message or picks a moment: local calendar facts about timestamps, the caller's done title, the future-only day calendar and whether the chat partner is online.", functions: [
        LoomFunction("moment", ["seconds"], access: .app, summary: "Describes a Unix timestamp in the local time zone as a record: start (the Unix seconds at which its local day starts), title (the day as the picker shows it: the relative short date such as Today for the current day, otherwise like Mar 5, 2027 in Telegram's language), today (true when it falls on the current local day), hours, minutes and seconds (its local clock time) and time (the clock time as a short system-locale time such as 3:00 PM)."),
        LoomFunction("now", access: .app, summary: "Returns the current time as Unix seconds with a fractional part."),
        LoomFunction("doneTitle", ["seconds"], access: .app, summary: "Returns the primary button title the caller wants for this Unix timestamp, such as Publish on Mar 5 at 3:00 PM, or nil when the caller gave no title function."),
        LoomFunction("pickDay", ["event", "anchor", "current"], kind: .action, access: .app, summary: "Opens the future-only month calendar in a popover under the element with id anchor, starting at the current Unix timestamp. Does nothing while a popover is already shown. A picked day closes it and runs `on <event>(seconds)` with the picked local day's start in Unix seconds."),
        LoomFunction("sendWhenOnline", kind: .source, access: .app, summary: "Source: true when the chat the message is scheduled for is another user who is online right now, so the message can be sent when they come online; false for every other chat and when the picker doesn't schedule a message. Read once when the picker opens."),
    ])
}

extension LoomTelegramLibraries {
    public static let calendarPicker = LoomLibrary(name: "calendarPicker", summary: "Gregorian date choices for the date picker, including birthday years and future scheduling limits.", functions: [
        LoomFunction("month", ["date"], access: .app, summary: "Returns Gregorian calendar components, localized month and year names, weekday symbols, local day timestamps and full date labels, adjacent month starts, today, date limits and picker options."),
        LoomFunction("changeYear", ["month", "selectedDay", "year"], access: .app, summary: "Returns the calendar dates needed for a year change, including the requested day, the end of the target month, today, any limit and the year options. A nil year requests an undated birthday."),
    ])
}

extension LoomTelegramLibraries {
    public static let calendarModal = LoomLibrary(name: "calendarModal", summary: "Local Gregorian calendar data, chat media previews and confirmed history deletion for the calendar modal.", functions: [
        LoomFunction("month", ["date"], access: .app, summary: "Returns the Gregorian month components, localized names and weekday symbols, local days with accessible date labels, adjacent month starts and date limits."),
        LoomFunction("changeYear", ["month", "selectedDay", "year"], access: .app, summary: "Returns the requested day and month end in the target year, local date bounds and the permitted year range. Dates are in Unix seconds."),
        LoomFunction("dayCount", ["start", "end"], access: .app, summary: "Counts local Gregorian days in an inclusive range of Unix timestamps, including both endpoints even across a daylight saving transition. Returns zero for missing or reversed dates."),
        LoomFunction("previews", ["month"], kind: .source, access: .app, summary: "Publishes image names for the visible month's media previews, keyed by the local day start in Unix seconds. Empty for a date-only calendar."),
        LoomFunction("canSelect", kind: .source, access: .app, summary: "Reports whether the current group or channel allows the calendar's history-clearing selection mode. Direct user chats already enable selection from their initial state."),
        LoomFunction("prepareClear", ["event", "start", "end"], kind: .action, access: .app, summary: "Checks the selected local date bounds and reads the chat's current deletion permissions. Replies to event with nil for an unavailable range or a record with days and scope (default, all or own). An optional peerName or canDeleteForAllMembers flag enables the corresponding deletion option."),
        LoomFunction("clear", ["event", "everyone"], kind: .action, access: .app, summary: "Deletes messages in the last prepared range following confirmation. Pass the confirmation checkbox as everyone. Replies to event with (outcome, count): both or local with the number of days cleared, messages with the number of group messages deleted, empty or cancelled."),
    ])
}

extension LoomTelegramLibraries {
    public static let calendarSearch = LoomLibrary(name: "calendarSearch", summary: "Local Gregorian month data and click counts for the chat search calendar (pick a day to jump to).", functions: [
        LoomFunction("month", ["date"], access: .app, summary: "Returns local Gregorian month and day data with a capitalized localized month and year title, standalone weekday symbols, adjacent month starts and date limits."),
        LoomFunction("monthMenuData", ["month"], access: .app, summary: "Returns the first year, the capitalized standalone month names, chronological month start timestamps for every candidate year (12 per year), the latest month and the displayed month. Dates are in Unix seconds."),
        LoomFunction("clickCount", access: .app, summary: "Returns the AppKit event's click count, or zero when there is no current event."),
    ])
}

extension LoomTelegramLibraries {
    public static let selectGifts = LoomLibrary(name: "selectGifts", summary: "The gifts of a profile for picking which ones to add to or remove from one of its gift collections (Profile > Gifts > collection > Add Gifts).", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record with ready (false until the first page loads), gifts (GiftCard records in the profile's order, each with key, a stable string for the gift, and inCollection, true when the gift is already in the collection; toggle is nil, the screen draws the check), sorting (\"date\" or \"value\"), filter (a record of booleans unlimited, limitedNonUpgradable, limitedUpgradable, unique, displayed, hidden) and limit (how many gifts one collection may hold)."),
        LoomFunction("loadMore", kind: .action, access: .app, summary: "Loads the next page of the profile's gifts."),
        LoomFunction("sort", ["by"], kind: .action, access: .app, summary: "Sorts the profile's gifts by \"value\" or \"date\"."),
        LoomFunction("setFilter", ["filter"], kind: .action, access: .app, summary: "Shows only the gifts matching a filter record with the same boolean fields as state.filter."),
        LoomFunction("apply", ["selected", "unselected"], kind: .action, access: .app, summary: "Hands the picked gifts to the screen that opened the picker: selected is the list of gift keys to add to the collection, unselected the keys to remove from it."),
    ])
}

extension LoomTelegramLibraries {
    public static let peerMediaList = LoomLibrary(name: "peerMediaList", summary: "File, link, music and voice messages in the peer's shared media tab.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Watches the tagged peer or thread history, the parent search and selection, and media download status. Emits keyed rows, the current provider (history, search or external), readiness, loading, a scroll reset counter, and the colors and empty artwork for the current profile."),
        LoomFunction("page", ["provider"], kind: .action, access: .app, summary: "Requests the next history window, search result page or external results, if that provider still owns the list and has more messages."),
        LoomFunction("resetScroll", kind: .action, access: .app, summary: "Returns the shared media list to the top when its search state changes."),
        LoomFunction("fetch", ["id"], kind: .action, access: .app, summary: "Starts the current file or voice row's resource download using the app's media fetch policy."),
        LoomFunction("cancel", ["id", "deleteUnsent"], kind: .action, access: .app, summary: "Cancels the current row's file transfer. When deleteUnsent is true, also removes a matching pending message that has not failed."),
        LoomFunction("preview", ["id"], kind: .action, access: .app, summary: "Opens a local file from the row in the chat gallery or Quick Look using the message's file type and the account's file policy."),
        LoomFunction("startAudio", ["id"], kind: .action, access: .app, summary: "Starts playback from the current music or voice message in the peer or thread. Uses the supplied search playlist for music when external results are active."),
        LoomFunction("openLink", ["id", "url"], kind: .action, access: .app, summary: "Executes a Telegram or email link belonging to the row through the chat's link handlers."),
        LoomFunction("instant", ["id"], kind: .action, access: .app, summary: "Opens the cached Instant View attached to the row when its preview supports Instant View."),
        LoomFunction("copyLink", ["id", "url"], kind: .action, access: .app, summary: "Copies the displayed address of a link that belongs to the current row."),
        LoomFunction("messageAction", ["id", "action"], kind: .action, access: .app, summary: "Runs the named action on the current row: save, finder, select, forward, goto or delete. Rechecks chat permissions before applying an action."),
    ])
}

extension LoomTelegramLibraries {
    public static let peerMediaPolls = LoomLibrary(name: "peerMediaPolls", summary: "Live poll messages from the chat whose shared media tab is open, and actions on those messages.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Watches the current page of poll messages. The record has ready and loading flags, wallpaper (true when using the chat wallpaper), and rows (hosted chat row IDs, newest first). Hosted row controls send pollsVote(id, options, submit), pollsClose(id), and pollsReveal(id). Scrolling near the top sends pollsScrollTop()."),
        LoomFunction("page", ["direction"], kind: .action, access: .app, summary: "Loads the next window of poll messages around the visible rows. Direction is older or newer."),
        LoomFunction("vote", ["id", "options", "submit"], kind: .action, access: .app, summary: "Selects the base64-encoded option IDs for the visible poll row. With submit true, sends the choice to Telegram, or retracts the vote if options is empty. Sends pollsVoteFailed() if the request fails."),
        LoomFunction("close", ["id"], kind: .action, access: .app, summary: "Stops the poll in the given visible row after the poll menu has confirmed the action."),
        LoomFunction("reveal", ["id"], kind: .action, access: .app, summary: "Reveals spoiler media in the given visible poll row."),
    ])
}

extension LoomTelegramLibraries {
    public static let authPhone = LoomLibrary(name: "authPhone", summary: "The first sign-in step: the country code and phone number, or log in by QR code or passkey.", sensitive: .signIn, functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record with ready (false until the sign-in flow supplies the step), locked (true while the code is being requested), error (invalid, flood, banned, generic, or empty), qrEnabled, passkeyAvailable, appName, countryName (nil until a country is picked or detected, \"\" when the typed code matches none), countryMenu (visible choices ordered by name), codeWidth (width in points of the country code text field's text, which the number field follows) and typed (true while the number field holds a number; the phone fields themselves are native text fields with ids phoneCode and phoneNumber)."),
        LoomFunction("selectCountry", ["id"], kind: .action, access: .app, summary: "Applies the selected country and its dialing code to the phone editor."),
        LoomFunction("submit", kind: .action, access: .app, summary: "Asks the sign-in flow to send a code to the country code and number held in the phone fields; it confirms the number first. Does nothing while locked."),
        LoomFunction("qr", kind: .action, access: .app, summary: "Switches the sign-in to the QR code step."),
        LoomFunction("passkey", kind: .action, access: .app, summary: "Starts signing in with a saved passkey (App Store builds)."),
    ])
}

extension LoomTelegramLibraries {
    public static let folderEditor = LoomLibrary(name: "folderEditor", summary: "Per-screen capabilities for creating or editing a Telegram chat folder (Settings > Chat Folders > Folder): title with custom emoji entities, folder icon, included and excluded chats and chat-type categories, Premium folder tag colour, shareable invite links and saving.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Publishes ready, isNew, changed, isPremium, isShared and isAllChats, the stored title with titleEntities, titleSpans, titleRevision and nameAnimation, and the folder icon image. includePeers and excludePeers are resolved visible peers with packed decimal id, title or categoryName. categoryPeers maps each selected category name to its peer. categoryMask and allCategoryMask are Telegram category bit sets. includePeerCount and excludePeerIds cover the full stored selection. defaultLimit and premiumLimit are the account limits. color is the optional raw tag colour, and colors contains the ordered swatch index, hex, fill and ring. inviteLinks is nil while loading, then records with url, title, visible chatCount and revoked. creatingLink and the optional linkSaving URL reflect pending requests."),
        LoomFunction("setTitle", ["text", "entities"], kind: .action, access: .app, summary: "Updates the draft folder's title from plain text and RichInputRow entity records and marks the name as user-edited so automatic category titles do not overwrite it."),
        LoomFunction("toggleNameAnimation", kind: .action, access: .app, summary: "Toggles whether custom emoji in the folder's title play animations or stay static."),
        LoomFunction("pickIcon", ["anchor"], kind: .action, access: .app, summary: "Opens the folder icon picker popover anchored to the element with id anchor and updates the draft folder's emoticon when an icon is selected."),
        LoomFunction("addInclude", kind: .action, access: .app, summary: "Opens the chat and chat-type picker for included chats, pre-selecting the draft folder's current visible inclusions, and updates the draft folder on confirmation."),
        LoomFunction("addExclude", kind: .action, access: .app, summary: "Opens the chat and chat-type picker for excluded chats, pre-selecting the draft folder's current visible exclusions, and updates the draft folder on confirmation."),
        LoomFunction("removeInclude", ["id"], kind: .action, access: .app, summary: "Removes the chat or chat-type category with packed peer id (decimal string) from the draft folder's inclusions."),
        LoomFunction("removeExclude", ["id"], kind: .action, access: .app, summary: "Removes the chat or chat-type category with packed peer id (decimal string) from the draft folder's exclusions."),
        LoomFunction("openPeer", ["id"], kind: .action, access: .app, summary: "Pushes the profile screen for the peer with this packed decimal peer id."),
        LoomFunction("setColor", ["color"], kind: .action, access: .app, summary: "Sets the draft folder's tag colour index (0-6) or clears it when nil is passed."),
        LoomFunction("showFolderTagsPremium", kind: .action, access: .app, summary: "Opens the Telegram Premium feature sheet for folder colour tags."),
        LoomFunction("createInviteLink", ["event"], kind: .action, access: .app, summary: "Saves unsaved draft changes to the server if needed, checks sharing limits and shareable chats, exports a new folder invite link and opens the link editor modal. Replies on <event>(error) with \"generic\", \"someUserTooMany\" or \"\"."),
        LoomFunction("openInviteLink", ["event", "url"], kind: .action, access: .app, summary: "Saves unsaved draft changes to the server if needed while marking url as loading, then opens the shared folder link modal for url. Replies on <event>(error) with \"generic\" on save failure."),
        LoomFunction("copyLink", ["url"], kind: .action, access: .user, summary: "Copies the invite link URL to the Mac clipboard."),
        LoomFunction("deleteLink", ["event", "url"], kind: .action, access: .app, summary: "Optimistically removes the invite link matching url and revokes it on the server. Restores the link and replies on <event>(ok) with false on error; confirm first with ui.confirm."),
        LoomFunction("save", ["event"], kind: .action, access: .app, summary: "Saves the validated draft folder to the server with modal progress when modified, updates local chat list filter preferences, and replies on <event>(status) with \"ok\" or \"error\"."),
    ])
}

extension LoomTelegramLibraries {
    public static let channelWallpapers = LoomLibrary(name: "channelWallpapers", summary: "The wallpaper chooser opened from a channel or group's appearance settings.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Streams the chooser data: ready when boost information is available, loaded when wallpaper choices arrive, boostLevel and requiredLevel for the custom wallpaper badge, badgeWidth, iconWidth, the installed custom tile or nil, the installed theme ID, and the available theme tiles in display order. Tiles contain an ID, emoji, optional sticker and wallpaper image, and the background colors, rotation and pattern geometry."),
        LoomFunction("importFile", ["selected", "event"], kind: .action, access: .app, summary: "Opens a photo picker and the wallpaper crop preview, using the selected tile ID to identify the previous wallpaper. Replies with invalid and nil if the file cannot be used, or applied and a new custom tile after the crop is confirmed. Cancelling either picker leaves the selection unchanged."),
        LoomFunction("cancelImport", kind: .action, access: .app, summary: "Cancels pending photo decoding and discards file picker or crop preview replies when this chooser finishes."),
    ])
}

extension LoomTelegramLibraries {
    public static let passport = LoomLibrary(name: "passport", summary: "Telegram Passport settings and authorization flow for the current account: password unlock, password setup and recovery, verified email and phone entry, residential address and identity document forms with scan uploads.", sensitive: .security, functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: root Passport screen state as a record with ready, mode (\"loading\", \"empty\", \"settings\", \"emailCode\", \"createPassword\", \"password\" or \"request\"), isRequest, hasRecoveryEmail, hasPendingEmail, temporaryPasswordMismatch, hasValues, botName, botAvatar, passwordError, pendingPattern, pendingCodeLength, emailCodeError, botUsername, hasTerms, canAuthorize, firstInvalidId, saved (personalDetails and address document kinds, optional phone and email), and fields (id, primary, choices, value, selected document, scanCount or identifier, missing requirement, server error, filled and isError)."),
        LoomFunction("emailState", kind: .source, access: .app, summary: "Source: Passport email screen state with ready, defaultEmail, savedEmail, pendingEmail and codeLength."),
        LoomFunction("phoneState", kind: .source, access: .app, summary: "Source: Passport phone screen state with ready, defaultPhone, defaultPhoneFormatted, separatorHeight (the hairline between the country row and the number row), countryName (nil until a country is picked or detected, \"\" when the typed code matches none), countryMenu (visible choices ordered by name, as records with id and title), codeWidth (width in points of the country code text field's text) and typed (whether a number has been typed). The country code and number are two native text fields with ids phoneCode and phoneNumber."),
        LoomFunction("addressState", kind: .source, access: .app, summary: "Source: Passport residential address and proof-of-address scan form state with ready, hasMainField, hasRelative, hasTranslation, canDelete, hasSavedDocument, street1, street2, city, region, countryCode, countryName, postcode, errors (record of field id to error text), files and translations (lists of records id, thumb, status, isError, uploading, uploadPercent, progress), canAddFile and canAddTranslation."),
        LoomFunction("identityState", kind: .source, access: .app, summary: "Source: Passport personal details and identity document form state with ready, mrzVersion, hasPrimary, hasRelative, hasBackside, hasSelfie, hasTranslation, documentKind, showNativeName, nativeLanguage, canDelete, hasSavedDocument, firstName, middleName, lastName, firstNameNative, middleNameNative, lastNameNative, gender, birthDay, birthMonth, birthYear, citizenship, citizenshipName, residence, residenceName, identifier, expiryDay, expiryMonth, expiryYear, errors, frontDoc, backDoc, selfieDoc, translations and canAddTranslation."),
        LoomFunction("isValidEmail", ["text"], access: .public, summary: "Returns true when text has the form of a valid email address."),
        LoomFunction("filterLatin", ["text", "includeNumbers"], access: .public, summary: "Trims leading and trailing characters outside ASCII Latin letters (and ASCII digits plus hyphen when includeNumbers is true). Returns a record with text and invalid (true when anything was stripped)."),
        LoomFunction("clampDate", ["day", "month", "year"], access: .public, summary: "Strips non-digits from day, month and year and clamps month (1-12) and day (up to the month's calendar maximum). Returns a record with day, month, year and valid (true when all three form a complete date)."),
        LoomFunction("checkPassword", ["event"], kind: .action, access: .app, summary: "Verifies the cloud password typed in the screen's secret field (secretField passport.password; it never passes through the document) to unlock Telegram Passport or decrypt the requested form. Replies on <event>(result) with \"ok\", \"invalid\", \"secretMismatch\" or \"generic\"."),
        LoomFunction("resetSecretMismatch", kind: .action, access: .app, summary: "Removes the mismatched cloud password (the one just typed, or the stored temporary one) and empties the field so the user can create a new Passport password."),
        LoomFunction("confirmEmailCode", ["event"], kind: .action, access: .app, summary: "Confirms the pending Two-Step Verification recovery email code typed in the screen's secret field (secretField passport.emailCode; it never passes through the document), empties the field on success and unlocks Passport. Replies on <event>(error) with an empty string on success or the error code invalidEmail, invalidCode, expired, flood or generic."),
        LoomFunction("abortVerification", kind: .action, access: .app, summary: "Cancels pending Two-Step Verification recovery email setup and returns to password creation."),
        LoomFunction("openCreatePassword", kind: .action, access: .app, summary: "Pushes the Passport cloud password setup screen."),
        LoomFunction("dismissSecretMismatch", kind: .action, access: .app, summary: "Forgets the mismatched cloud password the user typed, when they cancel the prompt to delete the Passport values."),
        LoomFunction("checkNewPassword", ["event"], kind: .action, access: .app, summary: "Compares the secret new-password and repeat fields (secretField passport.newPassword and passport.repeatPassword) and replies `on <event>(passwordEmpty, repeatEmpty, mismatch)`; mismatch only when both are filled and differ."),
        LoomFunction("createPassword", ["hint", "email"], kind: .action, access: .app, summary: "Creates a Two-Step Verification password (the one in the secret field passport.newPassword) with optional hint and recovery email (empty string to skip), then unlocks Passport or requests email code confirmation."),
        LoomFunction("requestRecoveryCode", ["event"], kind: .action, access: .app, summary: "Requests a Two-Step Verification password recovery email code and pushes the recovery screen on success. Replies on <event>(ok)."),
        LoomFunction("recoverPassword", ["event", "code"], kind: .action, access: .app, summary: "Checks the 6-digit password recovery code, clears Passport data and resets to password creation. Replies on <event>(ok)."),
        LoomFunction("openField", ["id"], kind: .action, access: .app, summary: "Opens the form, document picker or removal confirmation for the tapped saved or requested Passport field id."),
        LoomFunction("authorize", ["event"], kind: .action, access: .app, sensitive: .secrets, summary: "Grants access to the requested Passport fields, invokes the requesting service callback URL and closes the Passport window. Replies on <event>(error) with a message if granting fails."),
        LoomFunction("markEmptyErrors", kind: .action, access: .app, summary: "Marks unfilled requested fields as errored in passport.state()."),
        LoomFunction("deletePassport", ["event"], kind: .action, access: .app, summary: "Deletes all saved Telegram Passport values on the server. Confirm first with ui.confirm. Replies on <event>(ok)."),
        LoomFunction("openPrivacy", kind: .action, access: .app, summary: "Opens the requesting service's privacy policy URL."),
        LoomFunction("didCancel", kind: .action, access: .app, summary: "Runs the requesting service's cancel callback if an authorization window was closed without authorizing."),
        LoomFunction("saveDefaultEmail", ["event", "email"], kind: .action, access: .app, summary: "Saves an already-verified recovery email directly as the Passport email value. Replies on <event>(ok)."),
        LoomFunction("prepareEmail", ["event", "email"], kind: .action, access: .app, summary: "Sends a verification code to email and switches passport.emailState() to code confirmation. Replies on <event>(ok)."),
        LoomFunction("commitEmail", ["event", "code"], kind: .action, access: .app, summary: "Confirms the email verification code and saves the email value. Replies on <event>(ok)."),
        LoomFunction("clearEmailIntermediate", kind: .action, access: .app, summary: "Clears temporary email verification state when the email editor closes."),
        LoomFunction("submitPhone", ["event", "phone"], kind: .action, access: .app, summary: "Saves phone directly if already verified, or starts SMS verification and pushes passport.phone_confirm. Replies on <event>(result) with \"saved\", \"confirm\" or \"error\"."),
        LoomFunction("selectPhoneCountry", ["id"], kind: .action, access: .app, summary: "Applies the country with this id and its dialing code to the phone number fields."),
        LoomFunction("readPhone", ["event"], kind: .action, access: .app, summary: "Replies on <event>(phone) with the country code and number typed in the phone number fields, or an empty string while no number has been typed."),
        LoomFunction("commitPhone", ["event", "code"], kind: .action, access: .app, summary: "Commits the SMS verification code and saves the phone value. Replies on <event>(ok)."),
        LoomFunction("pickCountry", ["event", "title", "selected"], kind: .action, access: .app, summary: "Opens the searchable country selector modal pre-selecting ISO code selected. Replies on <event>(code, name)."),
        LoomFunction("pickGender", ["event", "selected"], kind: .action, access: .app, summary: "Opens the gender selector modal (male/female) pre-selecting selected. Replies on <event>(code)."),
        LoomFunction("setResidence", ["code"], kind: .action, access: .app, summary: "Updates the selected residence country ISO code so native-name requirements refresh in passport.identityState()."),
        LoomFunction("uploadDocuments", ["slot"], kind: .action, access: .app, summary: "Opens the image file picker for slot (\"file\", \"translation\", \"front\", \"back\" or \"selfie\"), starts uploading and runs MRZ recognition on front and reverse identity scans."),
        LoomFunction("removeDocument", ["slot", "id"], kind: .action, access: .app, summary: "Cancels any upload or import in progress and removes the document with id from slot."),
        LoomFunction("openGallery", ["id"], kind: .action, access: .app, summary: "Opens the Passport document gallery zoomed from the thumbnail element id."),
        LoomFunction("saveAddress", ["event", "draft"], kind: .action, access: .app, summary: "Validates unresolved server errors and upload status, saves residential address and/or proof-of-address scans, and replies on <event>(ok, failedIds)."),
        LoomFunction("deleteAddress", ["event", "includePrimary"], kind: .action, access: .app, summary: "Deletes the active address document and, when includePrimary is true, the residential address value. Replies on <event>(ok)."),
        LoomFunction("clearAddressIntermediate", kind: .action, access: .app, summary: "Clears intermediate address state and transient input errors when the address screen closes."),
        LoomFunction("saveIdentity", ["event", "draft"], kind: .action, access: .app, summary: "Validates unresolved server errors and upload status, saves personal details and/or identity document values, and replies on <event>(ok, failedIds)."),
        LoomFunction("deleteIdentity", ["event", "includePrimary"], kind: .action, access: .app, summary: "Deletes the active identity document and/or personal details value. Replies on <event>(ok)."),
        LoomFunction("clearIdentityIntermediate", kind: .action, access: .app, summary: "Cancels pending image imports and clears intermediate identity state when the identity screen closes."),
    ])
}

extension LoomTelegramLibraries {
    public static let storyMedia = LoomLibrary(name: "storyMedia", summary: "The stories tab and story archive (StoryMediaController): the bottom selection and album panels, the profile's album chip strip and the More menu of the standalone page.", functions: [
        LoomFunction("panel", kind: .source, access: .app, summary: "Source: the bottom panel state: selection (selected story ids), archived (the archive list), onStage (the page is in a window), access (the user manages this peer's stories), album (an album other than All is picked), hasItems (the picked list has stories), ink (the profile text colour or text), tint (the profile background colour or nil) and addTint (the profile background colour or accent)."),
        LoomFunction("bar", kind: .source, access: .app, summary: "Source: the navigation bar state: selecting (selection mode is on), archived (the archive list) and hasItems (the picked list has stories)."),
        LoomFunction("showPanel", ["visible"], kind: .action, access: .app, summary: "Slides the bottom panel in or out (0.2 s, as legacy) and moves the grid's bottom inset to 60 or 0."),
        LoomFunction("pinSelected", kind: .action, access: .app, summary: "Pins the selected stories to the top (up to stories_pinned_to_top_count_max, else the limit toast), behind the modal progress; ends selection when nothing stays selected."),
        LoomFunction("archiveSelected", kind: .action, access: .app, summary: "Moves the selected stories to the archive, or back to the profile from the archive, behind the modal progress, then shows the legacy toast."),
        LoomFunction("confirmDeleteSelection", ["ids", "message", "button"], parameterTypes: ["[int]", "string", "string"], kind: .action, access: .app, summary: "Asks to delete the given story ids. On confirmation, deletes those stories behind modal progress and ends selection when nothing stays selected."),
        LoomFunction("addStories", kind: .action, access: .app, summary: "Opens the story picker for the picked album and saves the added and removed stories."),
        LoomFunction("openArchive", kind: .action, access: .app, summary: "Pushes the story archive."),
        LoomFunction("toggleSelection", kind: .action, access: .app, summary: "Starts or ends selection mode."),
        LoomFunction("albums", kind: .source, access: .app, summary: "Source: the profile's album chip strip: chips (in order: [\"id\", \"kind\" (all, album or add), \"title\" (the album title), \"selected\"]), access (the user manages this peer's stories), reorder (albums can be dragged: access and more than one album), shareable (the peer has a username, so albums have links), ink (the profile text colour or text) and fill (the selected chip's fill: ink at 5 %)."),
        LoomFunction("selectAlbum", ["id"], kind: .action, access: .app, summary: "Shows the album with the id (-1 for All) in the grid and scrolls the profile so the grid's top is in view."),
        LoomFunction("newAlbum", kind: .action, access: .app, summary: "Asks for a new album's name (16 characters) and creates it, then picks it; scrolls the profile like selectAlbum."),
        LoomFunction("addToAlbum", ["id"], kind: .action, access: .app, summary: "Opens the story picker for the album with the id and saves the added and removed stories."),
        LoomFunction("shareAlbum", ["id"], kind: .action, access: .app, summary: "Shares the album's t.me link (the peer's username, /a/ and the id)."),
        LoomFunction("renameAlbum", ["id"], kind: .action, access: .app, summary: "Asks for the album's new name and renames it behind the modal progress, then shows the legacy toast."),
        LoomFunction("prepareDelete", ["event", "id"], kind: .action, access: .app, summary: "When no other album change runs and the page is shown, runs on <event>(id, token) so the screen can ask with ui.confirm; otherwise does nothing."),
        LoomFunction("deleteAlbum", ["id", "token"], kind: .action, access: .app, summary: "Deletes the album behind the modal progress when token from prepareDelete is still current (the page did not leave since)."),
        LoomFunction("reorderAlbums", ["from", "to"], kind: .action, access: .app, summary: "Moves the album with the id from to the place of the album with the id to and saves the order, behind the modal progress."),
        LoomFunction("grid", kind: .source, access: .app, summary: "Source: the story grid of the picked list (the profile tab or the standalone page): standalone, transparent (no background: embedded in a profile or tinted by its theme), albums (host the album chip strip as Media(\"storyMedia:albums\")), showArchiveHeader (whether to show the archive note), top and bottom (gaps in pt), empty (\"\", self, archive or album: which empty state shows instead of the grid), selecting, selected (a record of selected story ids), block and left (the grid's width and leading offset), tileWidth and tileHeight (one cell; the column count follows the width as legacy: at least 100 pt per column for the count, then 90 pt), radius (the card corner radius, 0 in plain themes), the colours ink, gray, accent, fill and accentText (the profile theme's, or tokens), and rows. A row is id, width and height (its clip rect), tl, tr, bl and br (its clip corner radii) and items; an item is id, art (the thumbnail image, \"\" for unsupported media), duration and streamable (videos), live (a live photo), views (the seen count, or \"\"), privacy (nil, \"\" for the shadow alone, or the privacy or pinned icon of the user's own stories outside selection), tl, tr, bl and br (its image corner radii), date, spokenDuration and seenCount (VoiceOver)."),
        LoomFunction("openStory", ["id"], kind: .action, access: .app, summary: "Opens the story viewer on the story with the id from the picked list, zooming from its tile and back."),
        LoomFunction("toggleStory", ["id"], kind: .action, access: .app, summary: "Selects or deselects the story with the id; starts selection mode when it is off."),
        LoomFunction("storyMenu", ["id"], kind: .action, access: .app, summary: "For the user's own stories outside selection, runs `on storyMenu(menu)` with the story's menu data at the right click: id, newAlbum (under stories_albums_limit), albums (id, title, contains, image: the album's 18 pt preview for ui.menu), inProfile (shown in the profile, so Archive; otherwise Unarchive) and pinned. Nothing otherwise."),
        LoomFunction("storyAction", ["action", "id", "album"], optional: 1, kind: .action, access: .app, summary: "Runs a story menu pick on the story id: \"new\" asks for a new album's name and adds the story to it, \"album\" adds it to the album or removes it when it is there, \"archive\" archives or unarchives it, \"pin\" pins or unpins it, \"select\" toggles its selection and \"delete\" deletes it after the app's confirmation."),
        LoomFunction("loadMore", kind: .action, access: .app, summary: "Loads the next page of the picked list."),
    ])
}

extension LoomTelegramLibraries {
    public static let entertainmentPanel = LoomLibrary(name: "entertainmentPanel", summary: "The shell of the emoji, sticker and GIF panel (EntertainmentViewController): the panel material, the section tabs (which sections it has, the selected one, and switching between them) and the hosted sections.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Streams tabs (the hosted section ids in order), edge (whether the floating tab edge is visible), backing (the background's sRGB red, green and blue components, or nil if conversion failed), overrideDark (the optional dark setting of a panel-specific presentation) and dark (whether the current panel theme is dark)."),
        LoomFunction("shell", kind: .source, access: .app, summary: "Streams the flags floating, liquidGlass, blurEnabled and liteBlur. floating is false in the chat sidebar. liquidGlass indicates that the platform supports liquid glass and the system has enabled it."),
        LoomFunction("show", ["tab"], kind: .action, access: .app, summary: "Switches the panel to the section with the id tab (emoji, stickers or gifs) once that section is ready; the panel then runs its `on pick(index)` to slide the pager to it."),
        LoomFunction("selected", ["index"], kind: .action, access: .app, summary: "Tells the panel that the pager now shows the section at index (a swipe that switched, or `pick`): it remembers the tab, tells the sections they appear and disappear and the chat whether the emoji section shows."),
        LoomFunction("paging", ["position", "animated"], kind: .action, access: .app, summary: "Tells the panel the sections' fractional paging position (0 is the first tab, 0.5 halfway to the second) on every frame of a swipe and once more with animated true when it settles, so the neighbouring section is told it appears while it shows and disappears when the swipe goes back."),
        LoomFunction("scrollUp", ["tab"], kind: .action, access: .app, summary: "Scrolls the section with the id tab to its top, as picking the already selected tab does."),
        LoomFunction("premium", kind: .source, access: .app, summary: "Streams nil when the premium sticker preview is closed. Otherwise supplies sticker and effect media handles, the panel width when the preview opened, stickerDimensions and effectDimensions (optional records with width and height), and the dark appearance flag."),
        LoomFunction("closePremium", kind: .action, access: .app, summary: "Closes the premium sticker preview."),
        LoomFunction("premiumBoarding", kind: .action, access: .app, summary: "Opens Telegram Premium's introduction at premium stickers and closes the preview, as the preview's unlock button does."),
    ])
}

extension LoomTelegramLibraries {
    public static let stickerPanel = LoomLibrary(name: "stickerPanel", summary: "The stickers panel of the chat input (the stickers and emoji picker's Stickers tab) and the standalone sticker pickers: the saved, recent, group and installed sticker packs with their pack tabs, sticker search with the emoji categories, sending stickers, favourites, recents and pack management.", functions: [
        LoomFunction("packs", ["live", "recentLimit"], kind: .source, access: .app, summary: "While live, streams saved and bounded recent file lists (nil if the ordered list has no entries), the optional group pack, installed packs in Postbox order, savedIds and the two favourite limits. Pack records carry packId, title, items and shortName or group avatar. Group items expose regular and premium files. Files carry string id, native media handle, fitted w and h, premium, label and set. Installed files follow their native page order."),
        LoomFunction("featured", ["live"], kind: .source, access: .app, summary: "In common mode while live, streams the featured pack count, loaded and unread. Loading waits one second after the panel appears."),
        LoomFunction("categories", kind: .source, access: .app, summary: "Streams sticker search groups with their string id, title, identifiers, premium and greeting flags in engine order. Empty in the avatar picker."),
        LoomFunction("chat", kind: .source, access: .app, summary: "Streams the restriction text and optional paidMessageStars amount for the current chat."),
        LoomFunction("released", kind: .source, access: .app, summary: "false while the panel's data is kept; true after the panel was hidden for 5 minutes and its data was released, false again when it should be loaded again (shown, or prepared before the picker opens). The scroll position is restored after reloading."),
        LoomFunction("topSection", ["offset"], kind: .source, access: .app, summary: "The id of the section at the top of the sticker grid; pass the grid's scroll offset so it is read again when the grid scrolls. After scrollTo it stays on that section until the grid scrolls. Each scroll by the user while the panel is shown also reports the choosing-sticker activity to the chat."),
        LoomFunction("visibility", ["event"], kind: .action, access: .app, summary: "Tells the panel what happened: \"willAppear\", \"willDisappear\" (the panel itself; also ends the choosing-sticker activity), \"hostWillAppear\", \"hostWillDisappear\" (the picker around it) or \"prepare\" (the picker is about to open on another tab)."),
        LoomFunction("search", ["event", "generation", "query", "category"], kind: .action, access: .app, summary: "Searches for the query or category ID and replies with generation and the latest result. The result contains categorySearch, relatedFinal, remoteReady, entryCount, relatedCount, premiumCount, related files, found packs with up to five preview files, and premium files. Each file list exposes regular and premium groups. Related files also distinguish animated and other stickers within each group."),
        LoomFunction("cancelSearch", kind: .action, access: .app, summary: "Cancels the running search."),
        LoomFunction("rows", ["sections", "columns", "lineHeight"], kind: .pure, access: .app, summary: "Packs document sections (header, height and items) into keyed header and line rows for the virtual sticker list, using the supplied column count and line height."),
        LoomFunction("scrollTo", ["section"], kind: .action, access: .app, summary: "Scrolls the grid so that the section's header is at the top, and keeps it there while rows load."),
        LoomFunction("scrollToTop", kind: .action, access: .app, summary: "Scrolls the grid to the top, animated."),
        LoomFunction("send", ["media", "silent", "schedule"], kind: .action, access: .app, summary: "Sends the sticker shown by this media to the current chat (silently, or through the schedule picker), with the send flight from its cell unless scheduled, and the pack it came from. When slow mode is still locked, shows the slow mode tooltip at the cell instead."),
        LoomFunction("premiumPreview", ["media"], kind: .action, access: .app, summary: "Shows the Premium sticker preview for this sticker over the picker."),
        LoomFunction("showPack", ["packId"], kind: .action, access: .app, summary: "Opens the sticker pack preview of this pack (in a chat only)."),
        LoomFunction("showFileSet", ["media"], kind: .action, access: .app, summary: "Opens the sticker pack preview of the set this sticker belongs to."),
        LoomFunction("addPack", ["event", "packId"], kind: .action, access: .app, summary: "Loads and installs this sticker pack behind the modal progress, then runs `on <event>(packId)`."),
        LoomFunction("removePack", ["packId"], kind: .action, access: .app, summary: "Deletes this installed sticker pack behind the modal progress."),
        LoomFunction("archivePack", ["packId"], kind: .action, access: .app, summary: "Archives this installed sticker pack (the pack tab's Remove)."),
        LoomFunction("movePack", ["packId", "targetPackId", "after"], kind: .action, access: .app, summary: "Moves the installed pack next to targetPackId (after it when after is true, before it otherwise) and syncs the new order."),
        LoomFunction("clearRecent", kind: .action, access: .app, summary: "Clears the recent stickers."),
        LoomFunction("removeRecent", ["media"], kind: .action, access: .app, summary: "Removes this sticker from the recent stickers."),
        LoomFunction("addFavorite", ["event", "media", "limit"], kind: .action, access: .app, summary: "Adds this sticker to the favourites with this limit (the oldest favourite is replaced past it). Runs `on <event>(ok)`; ok is false when it failed."),
        LoomFunction("removeFavorite", ["media"], kind: .action, access: .app, summary: "Removes this sticker from the favourites."),
        LoomFunction("favoriteLimitNotice", kind: .action, access: .app, summary: "Shows the favourite stickers limit notice (an older sticker was replaced); clicking it opens the Premium limit screen."),
        LoomFunction("createSticker", kind: .action, access: .app, summary: "Opens the sticker creator for the current chat (macOS 14)."),
        LoomFunction("drag", ["media", "ended"], kind: .action, access: .app, summary: "Drags the sticker shown by this media to the chat at the mouse location; ended drops it."),
        LoomFunction("pinMenu", ["media"], kind: .action, access: .app, summary: "Keeps a sticker available while its cell menu is open. Empty media releases it."),
        LoomFunction("peek", kind: .action, access: .app, summary: "Shows the sticker preview under the mouse while the button is held (the long press of a cell)."),
    ])
}

extension LoomTelegramLibraries {
    public static let gifPanel = LoomLibrary(name: "gifPanel", summary: "The GIF panel of the chat input (stickers and emoji picker's GIFs tab): saved and trending GIFs, recommended emoji tabs, GIF search and sending.", functions: [
        LoomFunction("saved", ["live"], kind: .source, access: .app, summary: "While live is true, streams the account's saved GIFs, newest first, as [\"items\": [GIF records], \"limit\": saved GIF limit without Premium, \"premiumLimit\": the Premium limit]. A GIF record is [\"id\", \"file\" (false for a result without a GIF file, which can't be sent or saved)]. With live false nothing is observed and an empty items list is published, so the released panel holds no GIF records."),
        LoomFunction("emojis", ["live"], kind: .source, access: .app, summary: "While live is true, streams the recommended emoji tabs from the app configuration (gif_search_emojies) that the animated emoji pack has a sticker for, as [\"id\", \"media\" (the sticker for Media, add \":inline\"), \"query\" (the emoji searched for), \"label\"]."),
        LoomFunction("restriction", ["revision"], kind: .source, access: .app, summary: "The text explaining that GIFs are restricted in the current chat (its send GIFs permission), or an empty string. Change revision to read it again."),
        LoomFunction("released", kind: .source, access: .app, summary: "false while the panel's data is kept; true after the panel was hidden for 5 minutes and its data was released, false again when it should be loaded again (shown, or prepared before the picker opens)."),
        LoomFunction("visibility", ["event"], kind: .action, access: .app, summary: "Tells the data release timer what happened: \"willAppear\", \"willDisappear\" (the panel itself), \"hostWillAppear\", \"hostWillDisappear\" (the picker around it) or \"prepare\" (the picker is about to open on another tab)."),
        LoomFunction("search", ["event", "key", "query", "offset", "generation", "delayed"], kind: .action, access: .app, summary: "Searches GIFs for query (\"\" is trending) from offset (\"\" for the first page), after 0.2 s when delayed. Runs `on <event>(key, query, offset, generation, items, next)` once with the GIF records found (no repeats within the page) and the next offset (\"\" at the end). A new search with the same key cancels the previous one."),
        LoomFunction("cancel", ["key"], kind: .action, access: .app, summary: "Cancels the running search with this key; \"\" cancels every search."),
        LoomFunction("keepTab", ["tab"], kind: .action, access: .app, summary: "Releases pages from discarded category tabs when the GIF panel disappears."),
        LoomFunction("pinMenu", ["id"], kind: .action, access: .app, summary: "Keeps the selected GIF available for a menu action. An empty id releases it."),
        LoomFunction("rows", ["items"], kind: .pure, access: .app, summary: "Lays the GIF records out in justified rows 350 pt wide, as the legacy inline results grid: [\"id\", \"height\", \"total\" (the width of the row), \"cells\": [\"id\", \"media\" (for Media), \"x\", \"width\", \"file\"]]."),
        LoomFunction("send", ["event", "id", "silent", "schedule"], kind: .action, access: .app, summary: "Sends the GIF with this id to the current chat (silently, or through the schedule picker), with the send flight from its cell unless scheduled. When slow mode is still locked, shows the slow mode tooltip at the cell instead. Runs `on <event>(sent)`."),
        LoomFunction("close", kind: .action, access: .app, summary: "Closes the picker."),
        LoomFunction("caption", ["event", "id"], kind: .action, access: .app, summary: "Opens the media sender for the GIF with this id, to add a caption. Runs `on <event>()` when it opened."),
        LoomFunction("save", ["id"], kind: .action, access: .app, summary: "Adds the GIF with this id to the saved GIFs."),
        LoomFunction("remove", ["id"], kind: .action, access: .app, summary: "Removes the GIF with this id from the saved GIFs."),
        LoomFunction("limitNotice", kind: .action, access: .app, summary: "Shows the saved GIFs limit notice (an older GIF was replaced); clicking it opens the Premium limit screen."),
        LoomFunction("saveAs", ["id"], kind: .action, access: .app, summary: "Saves the GIF file with this id to disk with the save panel."),
        LoomFunction("peek", kind: .action, access: .app, summary: "Shows the GIF preview under the mouse while the button is held (the long press of a cell)."),
        LoomFunction("drag", ["id", "ended"], kind: .action, access: .app, summary: "Drags the GIF with this id to the chat at the mouse location; ended drops it."),
        LoomFunction("scrollToTop", kind: .action, access: .app, summary: "Scrolls the GIF grid to the top, animated."),
    ])
}

extension LoomTelegramLibraries {
    public static let newsHome = LoomLibrary(name: "newsHome", summary: "The News tab in one document: the header (the More menu, the For You and Added tabs, the search field) over the paged feeds and the search panel, hosted by NewsController.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Streams the feed display mode as a record with mode (0 compact, 1 expanded)."),
        LoomFunction("selectTab", ["index"], kind: .action, access: .app, summary: "The tab at index (0 For You, 1 Added) was picked, by a tap on its title or a page swipe: switches the feed to it, or scrolls the current feed to the top when index is already the current tab."),
        LoomFunction("reloadFeed", kind: .action, access: .app, summary: "Reloads the current tab's feed from the server, showing its loading skeleton and scrolling it to the top."),
        LoomFunction("markAllRead", kind: .action, access: .app, summary: "Marks every post of the Added feed as read."),
        LoomFunction("setMode", ["mode"], kind: .action, access: .app, summary: "Saves the feed display mode (0 compact, 1 expanded) and restyles the posts of every feed, staging the visible ones first."),
        LoomFunction("search", ["text"], kind: .action, access: .app, summary: "Sends the search field's trimmed text to the open News search panel (news.search), as legacy SearchInteractions' text callback."),
        LoomFunction("searchState", ["focused", "animated"], kind: .action, access: .app, summary: "The search field entered (true) or left (false) its focus state: opens the News search panel over the feeds, or closes it and returns to the feed, as legacy SearchInteractions' state callback."),
        LoomFunction("searchResponder", ["responder"], kind: .action, access: .app, summary: "The search field gained or lost the keyboard focus: marks the account as in global search while it has it (legacy responderModified, context.isInGlobalSearch)."),
        LoomFunction("pinchBegin", kind: .action, access: .app, summary: "A pinch began over the feeds: forgets the previous pinch so the next display mode switch arms again."),
        LoomFunction("pinchStep", ["ratio"], kind: .action, access: .app, summary: "The pinch is at ratio (1 plus the summed magnification): pinching in past one step (ratio 0.8 or less) switches to the expanded display mode and pinching out past one step to the compact mode, once until the pinch has come back past half a step or reversed (legacy NewsPinchState)."),
        LoomFunction("pinchScale", ["ratio"], kind: .pure, access: .app, summary: "The scale the feed shows at the pinch ratio: 1 plus 0.04 times the tanh of the pinch progress (0.96 to 1.04), or 1 when Reduce Motion is on."),
    ])
}

extension LoomTelegramLibraries {
    public static let newsList = LoomLibrary(name: "newsList", summary: "The News feeds: the rows, chrome and New posts pill of the For You and Added tabs, and the actions of every post row (a row key is unique across both tabs and the search results, so an action routes to its own feed).", functions: [
        LoomFunction("rows", ["tab"], kind: .source, access: .app, summary: "Source: the feed rows of tab (0 For You, 1 Added) (posts, feedback panels, interests, loading and empty rows), in order, as records with key (an int that stays the same while its row stays in the feed) and kind. An \"empty\" row (no channels, no posts, load failed) also has text and action (the localized button title, or nil) and is drawn in Loom; a \"feedback\" row (the panel that replaces a post marked Not Interested) has phase (\"asking\" or \"done\"), title, undo, choices (records with id, title and an avatar or icon image name), confirmation, fading, the media-clock moments appearAt, doneAt and fadeAt (0 when none) and the motion record (sampled legacy springs) and is drawn in Loom; an \"interests\" row (the topic picker) has icon, title, header (the header height), motion (the sampled chip springs and ripple tracks) and chips (records with id, title, emoji or image (a custom emoji image name), spark, selected, w (the chip width), at (the media-clock moment of the last toggle, 0 when none), on (the direction of that toggle), ink (the reveal circle d, x, y in the chip), sparks and, for a toggle on, shine and ripple) and is drawn in Loom; a \"post\" row (a compact or expanded post) has mode (\"compact\" or \"expanded\"), height (the row height), avatar (a peer image name), name, time, active (compact and open in the chat column), selected (open in the chat column), hides (no separator), leading and trailing (swipe options), fading, the media-clock moments fadeAt and appearAt (0 when none) and appearDelay, label, value, the motion record (the sampled return-appear and lens-in springs), morph (the display-mode spring while a compact or expanded switch runs, else a zero duration), fresh (the lens-in moment: at, delay, top, bottom, firstInset and lastInset, or nil) and, for a compact post, text (spans: strike, underline, spoiler, emoji), fontSize, header (the header height), status (a peerStatus:<peer id> source) or statusIcon (a badge image name) with statusW and statusH, thumb (a keyed image name leased at 72 by 72, or \"\"), thumbDuration, thumbProtected, thumbLabel and thumbMatch; an expanded post has x: nameH, columnW, body and preview (nil or source news-body:<key> / news-preview:<key>, y, w and h: the hosted chat-rendered content), hasMore, moreTitle, moreY, moreClip, statusW, galleryY, galleryH, galleryW, tiles (id, x, w, h, image, duration, protected, label and match) and selection (the selected background colour). Every row has id news_row_<key> inside the tab's List."),
        LoomFunction("avatars", ["tab"], kind: .source, access: .app, summary: "Source: the channel avatars of tab (0 For You, 1 Added) of expanded post runs that are pinned under the header while their run scrolls, as records with key (the row key of the run's first post, whose channel the avatar opens), avatar (a peer image name), name, x (the horizontal shift, 0 or minus up to 60 while a gallery scrolls under the avatar), y (the position under the top of the feed), match (the row key whose avatar the pinned one flies from and to on a display-mode switch) and morph (that row's morph spring while it runs, else a zero duration). Outside the pinned phase the run's first or last post row draws its own avatar: the expanded details of a post row have avatarMode (own: at the top of the row, end: 48 pt above the bottom of the row, hidden: another row draws it) and avatarX."),
        LoomFunction("open", ["key"], kind: .action, access: .app, summary: "Opens the post row with this key as a click on it does (NewsPostRowItem.open: the post in its chat, or the full text of an expanded post with more); a leaving post (marked Not Interested) ignores it."),
        LoomFunction("openPeer", ["key"], kind: .action, access: .app, summary: "Opens the channel of the post row with this key, as a click on the avatar of an expanded post does."),
        LoomFunction("openTile", ["key", "index"], kind: .action, access: .app, summary: "Opens the media viewer of the expanded post row with this key at its gallery tile with this index; the viewer's transition starts from, and returns to, that tile."),
        LoomFunction("menu", ["key"], kind: .pure, access: .app, summary: "The context menu of the post row with this key as ui.menu records, built when asked: expand or collapse, show in chat, forward, share, interesting or not interested, open channel, copy link, add to chats and add to or remove from News. Every id is [action, key]; give it to menuPick."),
        LoomFunction("menuPick", ["key", "action"], kind: .action, access: .app, summary: "Runs the picked item of a post row's menu: action is the first element of the picked id (displayMode, open, forward, shareExternally, interesting, notInterested, openChannel, copyLink, addToChats, removeFromNews or addToNews). Sharing outside Telegram anchors the system picker to the list."),
        LoomFunction("swipe", ["key", "action"], kind: .action, access: .app, summary: "Runs the swipe action of the post row with this key, an option id from its leading or trailing records: displayMode toggles compact and expanded, interesting and notInterested vote on the post (only offered when the row allows feedback)."),
        LoomFunction("rowAction", ["key"], kind: .action, access: .app, summary: "Runs the button of the empty row with this key: Refresh reloads For You when it has no posts, Retry reloads For You or Added after a failed load."),
        LoomFunction("interest", ["key", "id"], kind: .action, access: .app, summary: "Toggles the topic with this id in the interests row with this key (NewsFeedModel.toggleInterest: the selection is saved after a short delay); the ink of the toggled chip grows from the click point."),
        LoomFunction("feedback", ["key", "action"], kind: .action, access: .app, summary: "Answers the feedback panel with this key: undo restores the post (and votes like again), hideChannel hides the channel's posts and reports it, fewerLikeThis keeps the post hidden. The feed ignores an answer the panel's state no longer accepts."),
        LoomFunction("pill", ["tab"], kind: .source, access: .app, summary: "Streams the New posts pill state of tab (0 For You, 1 Added). The record contains title (localized text, or nil when no pill is needed), label (the title without its trailing chevron, for VoiceOver), refreshing (whether a pull-to-refresh overlay is covering the pill) and animated (whether the pill fades in or out; a hide that is not animated is published once more with the pill still shown, so it leaves at once)."),
        LoomFunction("chrome", ["tab"], kind: .source, access: .app, summary: "Streams what the host knows about the viewport of tab (0 For You, 1 Added) and draws over its feed: top and bottom (the insets the feed scrolls under, for .contentInsets and .scrollerInsets), blur (whether the top edge uses the variable blur), jump (active, animated, distance and skeleton: the slide of the feed that makes room for the skeleton on a jump to the newest posts) and fades (records with id, y, at and skeleton: skeletons that fade out where loaded posts replaced them, y following the scroll)."),
        LoomFunction("edge", ["tab"], kind: .source, access: .app, summary: "Streams the fade under the header of tab (0 For You, 1 Added) as a record with visible (0 to 1, following the scroll) and animated (whether a change of visible fades over 0.2 s or snaps)."),
        LoomFunction("refresh", ["tab"], kind: .source, access: .app, summary: "Streams the pull-to-refresh drop of tab (0 For You, 1 Added): phase (idle, pull, loading or finishing), progress and ring (0 to 1), scale, opacity, at (the media clock time the phase began), and bob and wobble (whether the loading bob, from 0.2 s, and the icon wobble, from 0.3 s, run)."),
        LoomFunction("openNewPosts", ["tab"], kind: .action, access: .app, summary: "Activates the New posts pill of tab (0 For You, 1 Added). For You scrolls to the newest posts. Added scrolls to its newest posts or fetches them and jumps to them if they are outside the loaded range."),
    ])
}

extension LoomTelegramLibraries {
    public static let saveNotice = LoomLibrary(name: "saveNotice", summary: "Caption and Finder link for the confirmation shown after saving a file.", functions: [
        LoomFunction("caption", kind: .source, access: .app, summary: "Publishes the caption as text spans with opaque link IDs for this saved file, or an empty list for an animation-only notice."),
        LoomFunction("reveal", ["link"], kind: .action, access: .app, summary: "Runs the saved file's Finder action for the clicked caption link. A gallery save also closes the gallery through the caller's action."),
    ])
}

extension LoomTelegramLibraries {
    public static let selectColorParent = LoomLibrary(name: "selectColorParent", summary: "The name/profile colour container (SelectColorParentController): applies what its Profile and Name tabs collected.", functions: [
        LoomFunction("apply", kind: .action, access: .app, summary: "Buys the selected collectible first when the Name tab picked one the account doesn't own; otherwise saves the emoji status and the name and profile colours behind a progress modal and goes back; an error shows a toast."),
        LoomFunction("deactivate", kind: .action, access: .app, summary: "Cancels a pending save; run it from on removed()."),
        LoomFunction("tabs", kind: .source, access: .app, summary: "Streams the Profile and Name tab strip of the colour container's navigation bar as [\"tabs\" (list of [\"id\", \"title\"]), \"selected\" (the selected index), \"label\" (the VoiceOver label of the group)]."),
        LoomFunction("position", kind: .source, access: .app, summary: "Streams the sections' fractional paging position as a number (0 is the first tab, 0.5 halfway to the second), for Segments(position:) so the pill follows the swipe."),
        LoomFunction("select", ["index"], kind: .action, access: .app, summary: "Switches the colour container to the section at index, sliding the sections."),
    ])
}

extension LoomTelegramLibraries {
    public static let sectionsBar = LoomLibrary(name: "sectionsBar", summary: "The segmented control in the navigation bar of a screen with `meta sections` whose host sets no other bar (ChannelStatsSegmentController's centre view).", functions: [
        LoomFunction("tabs", kind: .source, access: .app, summary: "Streams the sections as [\"titles\" (localized titles), \"selected\" (the selected index), \"label\" (the VoiceOver label of the group)]."),
        LoomFunction("select", ["index"], kind: .action, access: .app, summary: "Switches the screen to the section at index, sliding the sections."),
    ])
}

extension LoomTelegramLibraries {
    public static let selectColor = LoomLibrary(name: "selectColor", summary: "Peer name and profile colour customization (SelectColor): colour swatches, background emoji icons, chat and profile previews, channel or group wallpaper and emoji packs, wearable collectible gifts and saving changes.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record describing the screen's live state: ready (false until initialized), source (\"account\", \"channel\" or \"group\"), destination (\"all\", \"profile\" or \"name\"), isPremium, changed (true when unsaved edits differ from the peer), saving (true while saving), peerTitle, subscribers (member or subscriber count, or nil), bubbled (whether the chat preview uses a wallpaper), chatBackground (hex colour for list-mode chat preview), previewChatMedia (Media name for the live chat reply preview row), nameColors (list of [\"id\", \"fill\", \"ring\", \"hueKeys\"] colour swatch records for name and replies, with hue keys in tone order), selectedNameColor (selected name swatch id or \"\"), nameIconImage (Image name for the chosen replies logo, \"\" when unset), nameIconBadge (Image name for the channel boost badge, \"\" when unlocked), nameIconBadgeWidth (the badge width in points, 0 when none), canResetName (true when selected name colour differs from the peer's), profileAvatar (Image name for the 120 pt profile preview avatar), profileBgMedia (Media name for the profile preview backdrop hosted layer), profileTextColor (hex or token foreground colour for the profile name), profileSubtextColor (hex or token colour for the profile status subtitle), profileStatusMedia (Media name for the big emoji status badge next to the profile name, \"\" when none), profileStatusWidth, profileStatusHeight, profileColors (list of [\"id\", \"fill\", \"ring\", \"hueKeys\"] swatch records for the profile cover), selectedProfileColor (selected profile swatch id or \"\"), profileIconImage (Image name for the chosen profile logo, \"\" when unset), profileIconBadge (Image name for the boost badge, \"\" when unlocked), profileIconBadgeWidth, canResetProfile (true when a profile colour is selected), wallpaperBadge, wallpaperBadgeWidth, emojiPackIconImage, emojiPackBadge, emojiPackBadgeWidth, showGifts (true when the wearable gifts card is visible), hasCollections (true when collection tabs exist), collections (list of [\"id\", \"title\", \"icon\", \"tab\"] records for the Segments of gift collection tabs: title is null for My Gifts or the verbatim gift title, icon is the Image name of the collection gift sticker, \"\" for My Gifts, and tab the integer tab id for selectCollection), selectedCollection (index of the selected record in collections), selectedCollectionId (current collection tab id, -1 for My Gifts), resaleLoading (true while a resale collection is loading), resaleEmpty (true when a loaded resale collection has no listings), giftRows (list of [\"id\", \"items\"] chunks of up to 3 GiftCard records for GiftRow), selectedGiftId (selected wearable gift id string, \"\" when none), buyPrice (formatted resale price string when the buy panel is shown, \"\" when hidden)."),
        LoomFunction("toggleColor", ["id", "scope"], kind: .action, access: .app, summary: "Selects the preset peer colour swatch with this id for scope (\"name\" or \"profile\"), clearing any incompatible collectible selection."),
        LoomFunction("showEmojiPanel", ["scope", "anchor"], kind: .action, access: .app, summary: "Opens the background icon emoji picker popover anchored to the element with id anchor for scope (\"name\" or \"profile\"), updating the selected icon when chosen."),
        LoomFunction("resetColor", ["scope"], kind: .action, access: .app, summary: "Resets the selected colour and background icon for scope (\"name\" or \"profile\") back to default."),
        LoomFunction("showChannelWallpaper", kind: .action, access: .app, summary: "Opens the channel or group wallpaper picker modal and updates the preview wallpaper when chosen."),
        LoomFunction("showEmojiPack", kind: .action, access: .app, summary: "Pushes the group emoji pack chooser and updates the selected pack when chosen."),
        LoomFunction("boost", kind: .action, access: .app, summary: "Opens the group boost info modal when boost status is available."),
        LoomFunction("selectCollection", ["id"], kind: .action, access: .app, summary: "Switches the wearable gifts tab to the collection with this integer tab id (-1 for My Gifts), clearing any gift selection and subscribing to resale listings."),
        LoomFunction("browseGifts", kind: .action, access: .app, summary: "Switches from an empty My Gifts tab to the first resale gift collection tab if one is available."),
        LoomFunction("wearCollectible", ["key"], kind: .action, access: .app, summary: "Previews the collectible gift with this GiftCard key on the profile cover or name colour according to the screen's destination."),
        LoomFunction("buyAndApply", ["closeOnDone", "closedEvent"], kind: .action, access: .app, summary: "Starts the resale purchase flow for the currently previewed unowned collectible gift; replies on closedEvent when closeOnDone is true and purchase completes."),
        LoomFunction("loadMore", kind: .action, access: .app, summary: "Loads the next page of wearable gifts and active resale gift collections when scrolling near the bottom."),
        LoomFunction("apply", ["savedEvent", "failedEvent", "closedEvent"], kind: .action, access: .app, summary: "Validates boost levels or unowned gift purchase and saves all pending colour, icon, emoji status, emoji pack and wallpaper changes. Replies on savedEvent when saved, closedEvent when an unowned gift purchase finishes and closes, or failedEvent on error."),
        LoomFunction("cancel", kind: .action, access: .app, summary: "Cancels any in-flight save operation when the screen leaves navigation."),
    ])
}

extension LoomTelegramLibraries {
    public static let messageStats = LoomLibrary(name: "messageStats", summary: "Statistics and public forwards for the message or story selected when this page opened.", functions: [
        LoomFunction("data", kind: .source, access: .app, summary: "Publishes the selected post's statistics. The record contains ready, views, publicShares, privateShares, chart records (id, titleKey, chart state and server or parsing errors when available), and forwards in server order (id, title, date, avatar, kind, live, view count, shares, reactions). Forward ids identify only rows issued by this source."),
        LoomFunction("openForward", ["id"], kind: .action, access: .app, summary: "Opens the exact publicly forwarded message in its chat or the forwarded story in the story viewer. Pass the id of a row from messageStats.data."),
    ])
}

extension LoomTelegramLibraries {
    public static let peerMediaPhotos = LoomLibrary(name: "peerMediaPhotos", summary: "The Media (photos and videos) or GIFs tab of a chat's shared media: its history grid grouped by month, search results inside it, selection shared with the shared media container, and actions on one message.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Streams ready, loading, the search query, selected (message ids mapped to true, nil outside selection), tile size, columns, embedded, optional profile dateColor and rows in history order. A row has a stable id, the localized month or an empty date, leading gap and items. An item supplies its message id, thumbnail availability, file seconds, obscured photo dimensions (spoilerWidth and spoilerHeight), streamable, imageVideo, secret, animated and video attributes, accessibility date, sensitive, forward and delete permissions, the original media type (file or image, absent for other attachments), copyProtected and processing. HLS qualities contain premium status, optional originalBytes and variants with height, standardHeight and optional bytes."),
        LoomFunction("sensitivity", access: .app, summary: "The account's current sensitive media settings: enabled (18+ media is shown without asking), canAdjust (the user may turn it on) and needVerification (turning it on needs an age check)."),
        LoomFunction("page", ["direction"], kind: .action, access: .app, summary: "Loads the next history window: older from the last loaded message, newer from the first one, or the newest messages once the window reached the top of a gap. Requests closer than 0.2 s apart are coalesced. Does nothing while searching or showing external results."),
        LoomFunction("searchMore", kind: .action, access: .app, summary: "Loads the next page of search results while a search query is active."),
        LoomFunction("select", ["id"], kind: .action, access: .app, summary: "Toggles whether the message is selected while the container is in selection mode."),
        LoomFunction("dragSelection", ["selected"], kind: .action, access: .app, summary: "During a mouse drag in selection mode, selects (true) or deselects the message under the pointer."),
        LoomFunction("open", ["id"], kind: .action, access: .app, summary: "Opens the message in the media viewer, zooming from its tile; showing a message from the viewer focuses it in the chat."),
        LoomFunction("verifyAge", kind: .action, access: .app, summary: "Opens the age verification required before 18+ media can be shown."),
        LoomFunction("showSensitive", kind: .action, access: .app, summary: "Turns on showing 18+ media on all of the account's devices."),
        LoomFunction("forward", ["id"], kind: .action, access: .app, summary: "Starts forwarding the message."),
        LoomFunction("showMessage", ["id"], kind: .action, access: .app, summary: "Shows the message in its chat."),
        LoomFunction("save", ["id", "quality"], kind: .action, access: .app, summary: "Saves the photo or file with the save panel. For an HLS video, quality is the index of a qualities entry (-1 the original): it downloads that file, or reveals it in Finder when already downloaded."),
        LoomFunction("delete", ["id"], kind: .action, access: .app, summary: "Asks to delete the message, as the chat does."),
    ])
}

extension LoomTelegramLibraries {
    public static let peerMediaSavedMessages = LoomLibrary(name: "peerMediaSavedMessages", summary: "Shows the messages the current account saved from a particular peer, with search scoped to that peer's Saved Messages thread.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Streams the saved history or current search results. Returns ready, loading, wallpaper (whether to draw the chat background), and rows (stable handles for the hosted message and date rows, newest first)."),
        LoomFunction("search", ["query"], kind: .action, access: .app, summary: "Searches this peer's saved messages. An empty query clears the results and reloads the newest saved history. The state source streams loading and results."),
        LoomFunction("page", ["direction"], kind: .action, access: .app, summary: "Loads an older or newer history window, keeping a visible message as the scroll anchor. Does nothing while searching."),
        LoomFunction("vote", ["row", "options", "submit"], kind: .action, access: .app, summary: "Updates the selected options for a poll in the given row. Options are base64-encoded identifiers. Submit sends the vote, or retracts it when the list is empty. On failure sends savedVoteFailed(text), with nil text for a generic error."),
        LoomFunction("closePoll", ["row"], kind: .action, access: .app, summary: "Closes the poll in the visible row after the chat row's stop-poll confirmation."),
        LoomFunction("revealMedia", ["row", "message"], kind: .action, access: .app, summary: "Reveals spoiler media for this message for the lifetime of the screen. The hosted row supplies the message key so albums reveal the clicked item."),
    ])
}

extension LoomTelegramLibraries {
    public static let starGiftSelfAuction = LoomLibrary(name: "selfAuction", summary: "Preview the personal profile and gift upgrades offered by the auction that opened this modal.", functions: [
        LoomFunction("preview", ["rotation"], kind: .source, access: .app, summary: "Returns the account's display name and avatar key, auction start timestamp and server clock offset (seconds), header backdrop and sticker keys, artwork revision, and limited and upgraded gift-card records. Changing rotation samples a model, backdrop and pattern from the gift's upgrade attributes."),
        LoomFunction("auction", kind: .source, access: .app, summary: "Watches the gift auction for changes. Returns nil while unavailable, otherwise a record with dropSize, dropsTotal, giftsLeft and endDate for the active auction. A finished auction has no remaining-gift count or countdown."),
        LoomFunction("openBid", kind: .action, access: .app, summary: "Opens the bid editor as the current account for the gift auction that opened this preview. Opening the editor does not place a bid."),
        LoomFunction("openAuctionInfo", kind: .action, access: .app, summary: "Opens a modal explaining this auction's rounds, prizes and bid carryover."),
        LoomFunction("openGiftGuide", ["anchor"], kind: .action, access: .app, summary: "Opens the guide to wearing Telegram gifts, animating from the element with the supplied anchor id when available."),
    ])
}

extension LoomTelegramLibraries {
    public static let channelStatistics = LoomLibrary(name: "channelStatistics", summary: "Channel audience and engagement statistics, including the channel's recent posts and stories.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Watches the channel supplied by the caller. Emits {ready, loading, overview, graphs, posts}. Overview tiles contain id, a metric identifier in title, value, spokenValue, detail and tint. Graphs contain id, titleKey, status (loading, loaded, failed or empty), error and seriesCount. Posts contain id, message title, date, integer views, formatted shares and likes, image, story and live, newest first. Requests on-demand charts as their tokens arrive."),
        LoomFunction("loadChartDetail", ["source", "x"], kind: .action, access: .app, summary: "Loads detail for the displayed chart revision at the selected Unix timestamp in seconds. Replies with statsChartDetail(id, source, detail)."),
        LoomFunction("openPost", ["id"], kind: .action, access: .app, summary: "Opens the detailed statistics for a channel message or story identified by a recent post row in channelStatistics.state."),
    ])
}

extension LoomTelegramLibraries {
    public static let starGiftNft = LoomLibrary(name: "starGiftNft", summary: "Viewing, upgrading, wearing, crafting, transferring, and buying or selling a collectible Telegram Star Gift in the gift details modal. Per-screen capabilities bound to the gift and contexts that opened the modal.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: watches the gift modal's live state (gift, owner, author, balances, upgrade form, next upgradable gift, profile visibility, pin status, on-chain sale confirmation, and variant cycling). Returns a record with ready, mode (quickLook, preview, previewWear, upgrade, giftUpgrade, aboutCraft, crafting, craftSuccess), converted, acceptsOnchainGift, isConfirmingOnchainSale, fromManualShow, nameEnabled, hasToggle, toggleHasComment, analytics, okText, okHidden, hasUniqueGift, header (height, titleSpans, infoText, infoSpans, hasInfoLink, hasAuthorPill, authorPillColor, hasVariants, variantsSpans, hasOnSale, onSaleCaption, onSalePillHeight, stacksOnSaleAboveInfo, giftMessage, giftMessageHeight, backdropKey, modelKey, avatarKey, wearTooltip, glassTint, craftGlassTint, darkIcon, showCraftButton, actions, menuItems), showTopBlockchainInfo, showBottomBlockchainInfo, showProfileVisibility, profileSaved, table (leftWidth, rows), wearTitle, wearInfo, and options."),
        LoomFunction("trackMode", ["analytics"], kind: .action, access: .app, summary: "Records the gift modal's current mode in analytics when its screen identifier changes."),
        LoomFunction("dismiss", ["event"], kind: .action, access: .app, summary: "Handles the modal's top-left close button: switches back to quickLook from previewWear, aboutCraft, or crafting (unless crafting failed), or runs `on <event>()` when the modal should close."),
        LoomFunction("primary", ["event"], kind: .action, access: .app, sensitive: .money, summary: "Runs the modal's primary bottom button action for the current mode (closing preview or owned quickLook, upgrading the next gift, buying a resale or on-chain gift, accepting an on-chain gift, wearing the gift, upgrading with keep-details, paying for a prepaid upgrade, or picking another gift after craft success). Runs `on <event>()` when the modal should close."),
        LoomFunction("toggleName", kind: .action, access: .app, summary: "Toggles whether original sender details and comment are kept when upgrading a gift."),
        LoomFunction("toggleProfileVisibility", kind: .action, access: .app, summary: "Toggles whether the owned unique gift is shown on or hidden from the user's profile."),
        LoomFunction("action", ["id", "event"], optional: 1, kind: .action, access: .app, sensitive: .money, summary: "Runs a header quick action or context menu item by id: transfer, wear, sell, unlist, editPrice, share, pin, copyLink, setAsTheme, toggleVisibility, craft, moveToGifts, or makeOffer. Runs `on <event>()` if the action requires closing the modal."),
        LoomFunction("openCraftAbout", kind: .action, access: .app, summary: "Starts the gift crafting flow from the current unique gift, entering either the crafting introduction or the crafting table."),
        LoomFunction("startCrafting", kind: .action, access: .app, summary: "Advances from the crafting introduction view into the interactive crafting table."),
        LoomFunction("showModels", ["section"], kind: .action, access: .app, summary: "Opens the collectible attribute builder modal focused on section (models, symbols, or backdrops)."),
        LoomFunction("openValue", kind: .action, access: .app, summary: "Loads and opens the collectible gift value and price history modal."),
        LoomFunction("openSender", kind: .action, access: .app, summary: "Closes the gift modal without morph and opens the gift sender's profile."),
        LoomFunction("openAuthorMenu", kind: .action, access: .app, summary: "Loads the gift creator peer and opens the author profile context menu at the click location."),
        LoomFunction("openProfileMenu", kind: .action, access: .app, summary: "Shows the originating profile's current gift menu for a quick-look gift, preserving named-collection pin behavior."),
        LoomFunction("openTablePeer", ["target"], kind: .action, access: .app, summary: "Closes the gift modal and opens the profile for its owner or a peer from the original gift details. Pass owner or a peer: identifier from the attributes table."),
        LoomFunction("deleteOriginalInfo", kind: .action, access: .app, sensitive: .money, summary: "Confirms removing the gift's original sender details for Stars and updates the table when confirmed."),
        LoomFunction("openOnSale", kind: .action, access: .app, summary: "Opens the price editor for the gift's active resale or on-chain listing."),
        LoomFunction("originalDetails", ["width"], access: .app, summary: "Lays out the original gift details of the remove-details confirmation at the alert's width. Returns the card (cardWidth, cardHeight, radius), the hosted text (spans, textWidth, textHeight) and its spoken form (accessibility)."),
    ])
}

extension LoomTelegramLibraries {
    public static let giftCrafting = LoomLibrary(name: "giftCrafting", summary: "The collectible gift crafting table drawn inside the gift details modal. Per-screen capabilities bound to the crafting session of the modal that is showing it.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: the crafting table's live state as a record with width, height, failed, sure (the success chance is at least 95), liquid (Liquid Glass is on), title, desc (spans of the description, with the gift sticker as an emoji span), descSpoken, descY, chances (up to 12 records with id, index, x, y, percent, ring, pill, pillW, pillH, kind: backdrop or pattern, colors and image), variants (spans of the all-models pill), variantsLabel, vx, vy, vw, vh, vtx, vty, vcx, vcy, vfill, vborder, craftY, button (title, subtitle, label, enabled, colors, titleColor, subtitleColor, sub), failedTitle, failedDesc (spans), failedTitleY, failedDescY, failedGiftsY and lost (up to 4 records with id, x, title, backdrop, sticker, glassTint, ribbonArt, ribbonText). Publishes again whenever the selected gifts, chances, crafting state or button change."),
        LoomFunction("dismiss", kind: .action, access: .app, summary: "The table's close button: leaves the crafting table, or closes the modal after a failed craft."),
        LoomFunction("info", kind: .action, access: .app, summary: "The table's info button: opens the crafting introduction."),
        LoomFunction("models", kind: .action, access: .app, summary: "Opens the builder with the models the gift can be crafted into."),
        LoomFunction("chance", ["index"], kind: .action, access: .app, summary: "Shows the hint of the chance indicator at index in chances: the backdrop or symbol the indicator stands for and its percent."),
        LoomFunction("craft", kind: .action, access: .app, sensitive: .money, summary: "The table's main button: starts the craft with the selected gifts (running the cube animation and showing the result), or after a failed craft starts another one."),
    ])
}

extension LoomTelegramLibraries {
    public static let starGiftSell = LoomLibrary(name: "starGiftSell", summary: "Pricing and listing a collectible Telegram Star Gift for resale in Stars or TON. Per-screen capabilities bound to the gift and completion callback that opened the sell modal.", functions: [
        LoomFunction("floorPrice", kind: .source, access: .app, summary: "Source: watches cached Star Gifts for this collectible collection's lowest current resale price in Stars, or nil when unavailable."),
        LoomFunction("filterTonInput", ["text"], access: .public, summary: "Keeps the digits and first decimal separator of a TON resale price entry, with up to two fractional digits."),
        LoomFunction("convert", ["text", "fromCurrency"], access: .app, summary: "Converts a resale price entry from fromCurrency (stars or ton) to the other currency using the account's TON-to-USD rate."),
        LoomFunction("quote", ["text", "currency"], access: .app, summary: "Validates text against the account's resale limits for currency (stars or ton) and returns a record with amount (integer Stars or nanotons, or nil if invalid), usd (formatted estimate or empty), and proceeds (formatted payout or commission percentage)."),
    ])
}

extension LoomTelegramLibraries {
    public static let starGiftAddMessage = LoomLibrary(name: "starGiftAddMessage", summary: "Composing an optional message with custom emoji and privacy toggle before purchasing a resale collectible gift for another user.", functions: [
        LoomFunction("draft", kind: .source, access: .app, summary: "Source: watches the message composer's live state and returns a record with backdrop, senderName, fromCaption, fromAccessibility, titleText, titleCaption, titleAccessibility, titleColor, avatar, messageBody (spans, textWidth, textHeight, bubbleWidth, bubbleHeight), messageAccessibility, inputHeight, input (capsuleHeight, rowHeight, textHeight, textTop, emojiWidth, emojiHeight, counter, counterColor, sendColor, sendIcon) and ribbonGlass."),
        LoomFunction("send", ["event", "isPublic"], kind: .action, access: .app, sensitive: .money, summary: "Validates the current message length against the server limit; replies false on <event>(ok) when over limit so the screen can shake the input. Otherwise it stages the message and privacy flag for the caller and replies true so the screen can finish."),
        LoomFunction("pickEmoji", ["id"], parameterTypes: ["string"], kind: .action, access: .app, summary: "Opens the emoji picker anchored to the element with this id and inserts the chosen emoji into the message input."),
    ])
}

extension LoomTelegramLibraries {
    public static let channelBoostStats = LoomLibrary(name: "channelBoostStats", summary: "Boost levels, boosters, and giveaways for the channel or group that opened this statistics screen.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Streams status (nil until available, otherwise level, boosts, current and next boost thresholds, premiumCount and premiumFraction), the public or private boost link, prepaid giveaways (id, quantity, months or stars, art and countArt), and boosters (id, optional gift slug, formatted expiry date, avatar, multiplier, giveaway and gift flags, and either peerId and name, stars, or months and an unclaimed flag). Also returns boosterCount, loadingMore, canLoadMore, giftsAvailable and premiumColors (the colours of the boost progress gradient)."),
        LoomFunction("showMore", kind: .action, access: .app, summary: "Requests the next page of boosters when one is available and the current page has finished loading."),
        LoomFunction("giveaway", ["prepaidId"], kind: .action, access: .app, summary: "Opens giveaway setup for the current channel or group. Pass nil for a new giveaway or a prepaid giveaway's id from state to configure that prize."),
        LoomFunction("boost", ["onlyFeatures"], kind: .action, access: .app, summary: "Opens the boost modal for the current group. Pass true to show the features unlocked at each level, or false to allow applying a boost."),
        LoomFunction("openProfile", ["peerId"], kind: .action, access: .app, summary: "Opens the profile of a booster identified by the packed peer id in state."),
        LoomFunction("openGift", ["slug"], kind: .action, access: .app, summary: "Opens the gift details represented by a booster's gift slug in state."),
        LoomFunction("copyLink", kind: .action, access: .app, summary: "Copies the URL that lets people boost this channel or group to the Mac clipboard."),
        LoomFunction("shareLink", kind: .action, access: .app, summary: "Opens Telegram's share sheet for the URL that lets people boost this channel or group."),
    ])
}

extension LoomTelegramLibraries {
    public static let walletTransaction = LoomLibrary(name: "walletTransaction", summary: "State and actions for the TON wallet transaction details and transfer confirmation sheet.", sensitive: .money, functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Publishes the transaction or transfer preview, including its header operation, collectible and amount fields, comment or encrypted placeholder state, detail rows with roles and action data, comment permissions, explorer URL and primary button state. previewAmount contains the formatted digits for a monetary preview."),
        LoomFunction("onAppear", kind: .action, access: .app, summary: "Runs the sheet's one-time open actions on non-preview transactions: auto-decrypts the comment when requested on open, or checks and shows the first-incoming-transfer info modal when eligible."),
        LoomFunction("send", kind: .action, access: .app, summary: "Starts or queues submitting the prepared transfer in preview mode, authorizing comment encryption or re-preparing if the comment or prepared transfer changed, then hands off to detached transfer submission."),
        LoomFunction("openWallet", kind: .action, access: .app, summary: "Opens the main TON wallet modal after closing a transaction opened from a chat message."),
        LoomFunction("filterComment", ["text"], access: .public, summary: "Truncates a wallet transfer comment to the maximum allowed UTF-8 byte length (960 bytes) on character boundaries."),
        LoomFunction("updateComment", ["text"], kind: .action, access: .app, summary: "Updates the preview transfer comment and schedules debounced transfer re-preparation when editable."),
        LoomFunction("toggleEncryptComment", kind: .action, access: .app, summary: "Toggles end-to-end comment encryption on a TON transfer preview, starting or invalidating the passcode encryption session and showing the privacy notice."),
        LoomFunction("decryptComment", kind: .action, access: .app, summary: "Decrypts an encrypted transaction comment, restoring signing access or prompting for secret-phrase import when the wallet cannot currently sign."),
        LoomFunction("copyAddress", ["address"], kind: .action, access: .app, summary: "Copies a TON address to the pasteboard and displays the wallet address-copied notice."),
        LoomFunction("openChat", ["peerId"], kind: .action, access: .app, summary: "Opens the Telegram chat for the decimal peer id through the wallet UI environment. Close open modals first with ui.closeModals."),
        LoomFunction("sendToCounterparty", ["peerId", "address"], kind: .action, access: .app, summary: "Closes this sheet and opens the Send sheet prefilled with the counterparty peer (decimal peer id, empty when none) or TON address."),
        LoomFunction("showFeeInfo", kind: .action, access: .app, summary: "Shows the network-fees explanation alert, including the transaction's formatted fee and daily free-transfer limit."),
        LoomFunction("showWhatsGram", ["fromRow"], kind: .action, access: .app, summary: "Opens the wallet info modal explaining Gram; when fromRow is true, opens from the bottom What's Gram link rather than the header menu."),
    ])
}

extension LoomTelegramLibraries {
    public static let inviteLinks = LoomLibrary(name: "inviteLinks", summary: "Manages the live invite links for a Telegram group or channel, or for a selected administrator of that chat.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Publishes the chat and optional administrator titles, isAdmin, isChannel, adminIsBot, totalCount, the primary invite or publicURL and publicLabel, active and revoked invites, creators (id, title, count, avatar), up to three primary-link importer avatar names, and canLoadMore. The active list is nil until its first page loads. Each invite has url, title, permanent, revoked, approval, paid, expires (Unix seconds), limit, joined and requested. Absent invite fields are nil."),
        LoomFunction("shortNumber", ["count"], parameterTypes: ["int"], access: .app, returnType: "string", summary: "Formats a count using Telegram's compact number and the system decimal separator."),
        LoomFunction("expiryUnits", ["seconds", "weeks"], parameterTypes: ["int", "bool"], access: .app, returnType: "int", summary: "Rounds remaining seconds up to whole days or weeks with Telegram's single-precision interval calculation."),
        LoomFunction("navigationLabel", ["title", "status"], kind: .action, access: .app, summary: "Sets the pushed page's center title and subtitle. Supply the administrator's display name and invite count, or the screen title and a nil subtitle for the chat's own links."),
        LoomFunction("loadMore", kind: .action, access: .app, summary: "Requests the next invite page for the current chat or administrator, loading active invitations before revoked ones."),
        LoomFunction("copy", ["url"], kind: .action, access: .app, summary: "Copies the full public address or exported invite URL to the clipboard."),
        LoomFunction("share", ["url"], kind: .action, access: .app, summary: "Opens Telegram's share picker with the full invite URL."),
        LoomFunction("showQR", ["url"], kind: .action, access: .app, summary: "Shows the QR code for the supplied invite URL using the current chat type."),
        LoomFunction("open", ["url", "row"], kind: .action, access: .app, summary: "Shows invite details and live joiners or requests for this URL. Row is the element to use as the modal animation source."),
        LoomFunction("openAdmin", ["id"], kind: .action, access: .app, summary: "Pushes this chat's invite list for the creator identified by the string ID from state.creators."),
        LoomFunction("create", ["event", "row"], kind: .action, access: .app, summary: "Opens the new invite editor from row, then creates the invite with cancellable progress after the editor returns a result. Calls event with the new URL on success."),
        LoomFunction("edit", ["url", "event"], kind: .action, access: .app, summary: "Opens the editor for this non-permanent active invite. Saves with cancellable progress and calls event without arguments after the server accepts the update."),
        LoomFunction("revoke", ["url", "event"], kind: .action, access: .app, summary: "Revokes the selected active link after the screen confirms it, showing cancellable progress. Calls event without arguments on success."),
        LoomFunction("delete", ["url", "event"], kind: .action, access: .app, summary: "Permanently deletes this revoked link with cancellable progress. Calls event without arguments on success."),
        LoomFunction("deleteAll", ["event"], kind: .action, access: .app, summary: "Permanently deletes all revoked links for the current administrator after the screen confirms it. Calls event without arguments on success."),
    ])
}

extension LoomTelegramLibraries {
    public static let giftModelBuilder = LoomLibrary(name: "giftModelBuilder", summary: "Upgrade attribute previewer for a star gift: loads the gift's model, backdrop and symbol attributes and exposes them for trait previewing.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Publishes ready, isLoading and title. Loaded gifts include the optional modeOverride, hasUniquePreset, initialSection, onlyCraftedModels, initialModel, initialBackdrop, initialSymbol and random seed. The models, backdrops and symbols keep their native asset indexes. Each trait carries index, name, rarity (integer permille or rare, epic, legendary, uncommon) and badgeColor. Models also carry crafted, and backdrops carry their filtered tint."),
    ])
}

extension LoomTelegramLibraries {
    public static let forumSettings = LoomLibrary(name: "forumSettings", summary: "Reads and changes whether the group shown on this screen uses topics and how its topics appear for all members.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Watches the group for this screen and publishes ready (true after the first peer read) and channel. The channel record contains the isForum, displayForumAsSidebar and displayForumAsTabs flags. It is nil for a missing peer or a peer that is neither a supergroup nor a channel."),
        LoomFunction("save", ["event", "isForum", "mode"], kind: .action, access: .app, summary: "Saves whether topics are enabled and their display mode (sidebar, tabs, or list) with a cancellable progress dialog. Sends event when the request ends or is cancelled. Read the state source for the applied settings."),
    ])
}

extension LoomTelegramLibraries {
    public static let walletImport = LoomLibrary(name: "walletImport", summary: "Secret-phrase entry, backup enabling, wallet import and phrase verification for the TON wallet modal. Every function reaches wallet keys or the clipboard for recovery words, so only app-shipped screens may call them.", sensitive: .secrets, functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Publishes ready, mode (importWallet, enterRecoveryPhrase, enableBackup or verify), wallet phase (empty, wallet, failed, creating or restoring), hasActiveOperation, isImporting, didCompleteVerification and hasPasteboardText. words contains one status per secret field (empty, whitespace, mnemonic or unknown). verificationIndices are zero-based phrase positions and mismatchedIndices are zero-based field positions. Optional suggestions carries the field index, invalid flag and chip count (chips). Recovery words stay in secret fields walletImport.word.<index> and suggestion labels in secret texts walletImport.suggestion.<index>."),
        LoomFunction("setWordCount", ["count"], kind: .action, access: .app, summary: "Switches non-verification phrase entry between 12 and 24 word fields, keeping entered words up to count, clearing suggestions and replying `on focusWord(index)` with the first empty field index."),
        LoomFunction("editWord", ["index"], kind: .action, access: .app, summary: "Processes an edit of the secret word field at zero-based index (it reads the text from the field, never from an argument): lowercases the text, writes the normalized word back to the field, distributes multi-word pastes across fields (alerting on invalid word counts), applies a trailing digit (1-3) when suggestions are open for that field, advances on spaces or commas, and refreshes mnemonic suggestions. Replies `on focusWord(index)`, `on focusWordSelected(index)` or `on blur()` as focus changes."),
        LoomFunction("applySuggestion", ["index", "position"], kind: .action, access: .app, summary: "Fills the word field at zero-based index with the suggestion shown at 1-based position in the chips, clears suggestions and any mismatch highlight on that field, and replies `on focusWord(nextIndex)` or `on blur()` after the last field."),
        LoomFunction("paste", kind: .action, access: .app, summary: "Reads the system clipboard and distributes a recovery phrase starting at the first word field (or inserts a single word and refreshes suggestions), hiding the Paste pill when the clipboard has no text. Replies `on focusWord(index)`, `on focusWordSelected(index)` or `on blur()`."),
        LoomFunction("submitWord", ["index"], kind: .action, access: .app, summary: "Handles Return on the word field at zero-based index: applies the top suggestion if shown, shakes an empty or invalid word via `on shakeWords(indices)`, advances focus via `on focusWord(nextIndex)`, or blurs and submits when ready on the final field."),
        LoomFunction("submit", kind: .action, access: .app, summary: "Validates and submits the entered words for the modal's mode (imports a wallet, restores signing access, enables encrypted backup or verifies the requested phrase words). Shows wallet-styled alerts on invalid phrases or authorization errors, shakes mismatched verification fields via `on shakeWords(indices)` and `on focusWordSelected(index)`, resets to 24 words on outdated-phrase recovery, and replies `on completed(shouldClose)` on success."),
        LoomFunction("markInvalid", ["index"], kind: .action, access: .app, summary: "Tab on a word field at zero-based index that holds a word outside the mnemonic list: shows the Invalid word badge in the suggestions bar for that field and replies `on shakeWords(indices)` with the index (legacy markWordInvalid)."),
        LoomFunction("dismissSuggestions", kind: .action, access: .app, summary: "Clears the suggestions bar (suggestions becomes nil in walletImport.state) when the list scrolls; the next focus change or edit shows it again."),
        LoomFunction("clipboardIsPhrase", access: .app, summary: "True when the clipboard text splits into more than one recovery word (numbering, bullets, quotes, commas and whitespace removed), so a paste into a word field is distributed across the fields instead of pasted as one word (legacy walletRecoveryPasteFilter). The host reads the clipboard itself: the text never reaches the document."),
        LoomFunction("pasteIntoWord", ["index"], kind: .action, access: .app, summary: "Distributes the recovery phrase on the clipboard over the word fields starting at zero-based index (alerting on an invalid word count) and replies `on focusWord(index)`, `on focusWordSelected(index)` or `on blur()`."),
        LoomFunction("showSecretPhraseReason", kind: .action, access: .app, summary: "Shows the wallet-styled alert explaining why the secret phrase must be entered manually when encrypted backup is disabled."),
        LoomFunction("refreshPasteboard", kind: .action, access: .app, summary: "Re-checks whether the system clipboard currently holds text and updates hasPasteboardText in walletImport.state."),
        LoomFunction("cancel", kind: .action, access: .app, summary: "Ends any wallet authorization flow in progress and discards any prepared recovery-phrase import."),
    ])
}

extension LoomTelegramLibraries {
    public static let pollStats = LoomLibrary(name: "pollStats", summary: "Reads the vote timeline for the poll message that opened this statistics screen.", functions: [
        LoomFunction("timeline", kind: .source, access: .app, summary: "Watches the poll's vote timeline. Returns ready, loading (the poll's statistics aren't read yet), onDemand (Telegram sent an on-demand graph; call loadTimeline), and chart (a StatsChart record with state and source; state empty when the poll has no timeline, a skeleton while loading)."),
        LoomFunction("loadTimeline", kind: .action, access: .app, summary: "Requests the poll's vote timeline when Telegram provides an on-demand graph instead of chart data. The result arrives through pollStats.timeline."),
    ])
}

extension LoomTelegramLibraries {
    public static let walletSend = LoomLibrary(name: "walletSend", summary: "The TON Gram send modal and its comment editor: recipient resolution, balance and fiat conversion, network fee estimation, transfer preparation and submission.", sensitive: .money, functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "The send form model. amount and optional balance are integer nanograms. gramAmount, balanceAmount, amountText and optional fiatAmount use the wallet’s currency formatters, with currency holding the fiat code. isPeerMode, hasSelectedPeer, hasRecipient, isResolving, isLoading, isResolvingSigningAccess, isSending, hasWallet and the original comment describe the transfer. isSelfTransfer, optional gaslessEligible, hasFeeRequest and optional feeEstimate (matchesRequest, formatted amount or nil) describe its network fee. ready, themeKey, amountRevision, presentationRevision, buttonRevision, ratePill, recipient and recipientHeight synchronize the native controls."),
        LoomFunction("updateAmount", ["text"], kind: .action, access: .app, summary: "Parses text in the current Gram or fiat mode, clamps non-zero amounts below the configured transfer minimum, updates the live state, and replies clamped(text) when clamping or invalid input rewrites the field."),
        LoomFunction("toggleMode", kind: .action, access: .app, summary: "Switches amount entry between Grams and the selected fiat currency when a valid exchange rate is known, truncating to whole milligrams when returning to Grams."),
        LoomFunction("submit", kind: .action, access: .app, summary: "Validates the current amount (clamping and replying clamped(text) if below minimum), checks wallet signing access (restoring or prompting for the recovery phrase when needed), and either submits the direct peer transfer or opens the transaction preview modal."),
        LoomFunction("deposit", ["anchor"], optional: 1, kind: .action, access: .app, summary: "Opens the wallet's Receive modal when the wallet is ready, optionally morphing from the element with id anchor."),
        LoomFunction("editComment", kind: .action, access: .app, summary: "Opens the transfer comment editor modal (wallet.sendComment) for the current peer transfer and updates the comment and public-visibility flag when saved."),
        LoomFunction("showRecipientInfo", kind: .action, access: .app, summary: "Opens the recipient wallet address alert showing the linked Telegram user (if any) and the copyable full TON address."),
        LoomFunction("copyAddress", kind: .action, access: .app, summary: "Copies the resolved recipient's TON address to the clipboard and shows the copied notice."),
        LoomFunction("openPeer", kind: .action, access: .app, summary: "Closes open modals and opens the Telegram chat with the recipient user when chat navigation is allowed."),
        LoomFunction("cancelSend", kind: .action, access: .app, summary: "Cancels an in-flight direct peer transfer submission and clears the sending state."),
        LoomFunction("confirmDiscard", ["confirmEvent", "cancelEvent"], kind: .action, access: .app, summary: "Shows the wallet-styled discard-transfer confirmation dialog. Replies on confirmEvent() if the user chooses to discard, or on cancelEvent() if the user cancels and keyboard focus should return to the amount field."),
        LoomFunction("close", kind: .action, access: .app, summary: "Closes the transfer modal after the send form handles dismissal."),
        LoomFunction("focusAmount", kind: .action, access: .app, summary: "Restores keyboard focus to the wallet amount field."),
        LoomFunction("shakeAmount", kind: .action, access: .app, summary: "Shakes the wallet amount field after a clamped edit."),
        LoomFunction("presentForm", kind: .action, access: .app, summary: "Starts the wallet send opening motion when the native amount is ready."),
        LoomFunction("dismissForm", kind: .action, access: .app, summary: "Finishes the opening motion when the send form disappears."),
        LoomFunction("filterComment", ["text"], access: .public, summary: "Truncates text at the last whole character that fits within the 960-byte UTF-8 TON transfer comment limit."),
    ])
}

extension LoomTelegramLibraries {
    public static let storyCreation = LoomLibrary(name: "storyCreation", summary: "Story camera, collage, media editor, color adjustments, video note, soundtrack and draft workflow for creating a Telegram story. Every function accesses camera hardware, local drafts, media rendering or story posting, so only app-shipped screens may use them.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: the full story creation UI state as a record: mode (\"camera\", \"editor\", \"adjustments\", \"collage\", or \"collageEdit\"), viewWidth, viewHeight, busy, showSpinner, choosing, closing, confirmingClose, savingDraft, sharing, hasCanvas, hasSource, isVideo, isEditingCaption, isPreviewTransitioning, hasActiveGesture, hasPicker, videoInsetSelected, needsDraftConfirmation, hasNoteCamera, hasCollageTiles, isEditingCollageFromEditor, cameraActive, cameraReady, requestingCamera, cameraStatus, videoMode, recording, recordingLocked, recordingHolding, recordingClock, recordingHint (zoom, lock, releaseToLock or flip), recordingLockReady, capturePending, shutterEnabled, canSwitchCamera, flipEnabled, canUseDualCamera, dualEnabled, dualReady, canChooseMedia, canPhotosPicker, drafts (list of {id, title}), hasCollage, collageReady, collageRowsKey, collageTileCount, collageTotalCount, collageButtonVisible, collageButtonEnabled, collageButtonSelected, collageIsEditorMode, editingVideoTile, editingAudibleTile, collageTilePlaying, collageTileVolume, collageTileVolumeLabel, canEdit, isPlaying, canPlay, isMuted, period, captionHeight, hasVideoNote, isDualVideoNote, dualInsetVisible, noteRecording, noteFinishing, noteTimelineVisible, noteTimelineSelected, noteTimelineStartFrac, noteTimelineWidthFrac, hasSoundtrack, editingSoundtrack, soundtrackTitle, soundtrackVolume, linkURL, clipIndex, clipCount, enhanceVisible, enhancePercent, adjustmentSection, adjustmentTools (list of {id, min, value, formatted}), tintBand, tintColor, tintIntensity, tintSwatches (list of {index, rgb, hex, selected}), blurMode, blurIntensity, blurGuideVisible, blurGuide (record {rings: list of {index, path, x, y, width, height}, dotX, dotY}), curveChannel, curvePoints (five values 0 to 1), curveColor, shutterState (\"photo\", \"video\", \"holding\" or \"handsFree\"), shutterProgress (0 to 1, the recording ring's value one second ahead), histogramRev, and stageRev."),
        LoomFunction("start", kind: .action, access: .app, summary: "Initializes the camera preview when the composer appears if video capture authorization is already granted."),
        LoomFunction("chooseFiles", kind: .action, access: .app, summary: "Opens the system file chooser to import photos or videos into the story editor or active collage."),
        LoomFunction("choosePhotos", kind: .action, access: .app, summary: "Opens the macOS Photos library picker to import photos or videos into the story editor or active collage."),
        LoomFunction("stageDrag", ["x", "y", "dx", "dy", "ended"], kind: .action, access: .app, summary: "Reports a drag over the story stage: x, y is the mouse-down point and dx, dy the translation in the composer view. Depending on the point it moves the dual-camera preview, reorders or reframes a collage tile, or reframes the media."),
        LoomFunction("stagePress", ["pressed", "x", "y"], kind: .action, access: .app, summary: "Reports the mouse going down (true) and coming up (false) on the story stage at x, y; a release without a drag is a click that swaps the dual camera or taps the media preview."),
        LoomFunction("stageMagnify", ["magnification", "ended", "x", "y", "cancelled"], kind: .action, access: .app, summary: "Reports a trackpad pinch step over the story stage: zooms the camera, a collage tile or the media framing."),
        LoomFunction("stageRotate", ["degrees", "ended", "x", "y", "cancelled"], kind: .action, access: .app, summary: "Reports a trackpad rotation step over the story stage: rotates the media framing."),
        LoomFunction("stageScroll", ["dx", "dy", "phase", "momentum", "x", "y", "t"], kind: .action, access: .app, summary: "Reports a scroll event over the story composer: the swipe that dismisses the camera or the editor, the horizontal enhance swipe and the collage tile zoom."),
        LoomFunction("stageDrop", ["files"], kind: .action, access: .app, summary: "Imports the dropped files (paths) into the story composer."),
        LoomFunction("dragBlurGuide", ["x", "y", "dx", "dy", "ended"], kind: .action, access: .app, summary: "Drags the tilt-shift blur guide: x, y is the mouse-down point and dx, dy the translation in the guide view; the handle under the mouse-down point moves and ended is true on release."),
        LoomFunction("magnifyBlurGuide", ["magnification"], kind: .action, access: .app, summary: "Resizes the tilt-shift blur focus area by 1 + magnification (a trackpad pinch step)."),
        LoomFunction("rotateBlurGuide", ["degrees"], kind: .action, access: .app, summary: "Rotates the linear tilt-shift blur by degrees (a trackpad rotation step, counterclockwise positive)."),
        LoomFunction("shutterPress", ["pressed"], kind: .action, access: .app, summary: "Reports the camera shutter being pressed (true) or released (false); a quick press and release takes a photo or toggles recording, a hold records."),
        LoomFunction("shutterDrag", ["dx", "up"], kind: .action, access: .app, summary: "Reports the shutter drag offset in points while it is held: dx to the right, up upwards."),
        LoomFunction("shutterActivate", kind: .action, access: .app, summary: "Activates the camera shutter from accessibility or the keyboard: takes a photo or toggles recording."),
        LoomFunction("toggleCamera", kind: .action, access: .app, summary: "Starts the camera (requesting system camera permission when needed) or stops an active camera capture session."),
        LoomFunction("setVideoMode", ["video"], kind: .action, access: .app, summary: "Switches the camera capture mode between video (true) and photo (false)."),
        LoomFunction("switchCamera", kind: .action, access: .app, summary: "Switches to the next camera device, or swaps the main and inset feeds when dual camera mode is active."),
        LoomFunction("toggleDualCamera", kind: .action, access: .app, summary: "Enables or disables dual-camera picture-in-picture capture using a second connected camera."),
        LoomFunction("selectCollage", ["rows"], kind: .action, access: .app, summary: "Activates a story collage grid whose row counts are encoded as hyphen-separated integers such as \"2-2\" or \"1-2-2\"."),
        LoomFunction("editEditorCollage", kind: .action, access: .app, summary: "Re-enters collage tile editing from a video collage currently open in the story editor."),
        LoomFunction("cancelCollage", kind: .action, access: .app, summary: "Discards the active collage selection or cancels editing an editor collage and returns to the story editor."),
        LoomFunction("removeLastCollageTile", kind: .action, access: .app, summary: "Removes the most recently added tile from the active collage."),
        LoomFunction("beginCollageTileEdit", ["index"], kind: .action, access: .app, summary: "Opens framing, trim and volume editing for the collage tile at zero-based index."),
        LoomFunction("toggleCollageClipPlayback", kind: .action, access: .app, summary: "Plays or pauses the video clip of the collage tile currently being edited."),
        LoomFunction("setCollageClipVolume", ["volume"], kind: .action, access: .app, summary: "Sets the playback audio volume (0 to 1.5) of the video collage tile currently being edited."),
        LoomFunction("finishCollageTileEdit", ["apply"], kind: .action, access: .app, summary: "Applies (true) or discards (false) edits made to the current collage tile."),
        LoomFunction("finishCollage", kind: .action, access: .app, summary: "Composes all filled collage tiles into a photo or video story and opens it in the editor."),
        LoomFunction("openDraft", ["id"], kind: .action, access: .app, summary: "Loads the saved local story draft identified by its UUID string."),
        LoomFunction("selectClip", ["delta"], kind: .action, access: .app, summary: "Moves to the previous (-1) or next (1) clip in a multi-clip story import batch."),
        LoomFunction("togglePlayback", kind: .action, access: .app, summary: "Toggles playback of the current story video or photo soundtrack."),
        LoomFunction("toggleMute", kind: .action, access: .app, summary: "Mutes or unmutes the original audio track of the current story video."),
        LoomFunction("saveMedia", kind: .action, access: .app, summary: "Renders the edited story media and presents a save panel to export it to disk."),
        LoomFunction("cropMedia", kind: .action, access: .app, summary: "Opens the photo cropper for the current photo story."),
        LoomFunction("editTool", ["tool"], kind: .action, access: .app, summary: "Opens the story drawing, text, sticker or link canvas overlay for tool (\"draw\", \"text\", \"stickers\", or \"link\")."),
        LoomFunction("setPeriod", ["hours"], kind: .action, access: .app, summary: "Sets the story expiration duration in hours (6, 12, 24, or 48), opening Telegram Premium onboarding if a non-24-hour duration requires Premium."),
        LoomFunction("toggleVideoNote", kind: .action, access: .app, summary: "Starts or stops recording a picture-in-picture reaction video note over a video story, or cancels an active note camera."),
        LoomFunction("removeVideoNote", kind: .action, access: .app, summary: "Removes the recorded reaction video note from the current video story; ask first with ui.confirm."),
        LoomFunction("toggleDualInset", kind: .action, access: .app, summary: "Hides or restores the dual-camera picture-in-picture inset on a dual-camera video story."),
        LoomFunction("chooseSoundtrack", kind: .action, access: .app, summary: "Opens an audio file picker to attach or replace a soundtrack on the current story."),
        LoomFunction("beginSoundtrackEdit", kind: .action, access: .app, summary: "Opens the soundtrack trim and volume editing controls for the attached audio track."),
        LoomFunction("setSoundtrackVolume", ["volume"], kind: .action, access: .app, summary: "Sets the attached soundtrack volume (0 to 1.5)."),
        LoomFunction("moveSoundtrackToPlayhead", kind: .action, access: .app, summary: "Moves the attached soundtrack start offset to the current video playhead position."),
        LoomFunction("removeSoundtrack", kind: .action, access: .app, summary: "Removes the attached soundtrack from the current story."),
        LoomFunction("finishSoundtrackEdit", ["apply"], kind: .action, access: .app, summary: "Applies (true) or reverts (false) soundtrack trim and volume edits."),
        LoomFunction("openAdjustments", kind: .action, access: .app, summary: "Opens the color, tint, blur and curves adjustment panel for the current story."),
        LoomFunction("selectAdjustmentSection", ["section"], kind: .action, access: .app, summary: "Selects the adjustments panel tab: 0 (Adjust), 1 (Tint), 2 (Blur), or 3 (Curves)."),
        LoomFunction("setAdjustment", ["tool", "value"], kind: .action, access: .app, summary: "Updates one color adjustment tool (enhance, brightness, contrast, saturation, warmth, fade, highlights, shadows, grain, or vignette) to value."),
        LoomFunction("selectTintBand", ["band"], kind: .action, access: .app, summary: "Selects the tint adjustment band: 0 (Shadows) or 1 (Highlights)."),
        LoomFunction("setTint", ["color", "intensity"], kind: .action, access: .app, summary: "Updates the active tint band color (-1 for none, or 0xRRGGBB integer) and intensity (0 to 1)."),
        LoomFunction("setBlur", ["mode", "intensity"], kind: .action, access: .app, summary: "Updates the tilt-shift blur mode (0 off, 1 radial, 2 linear) and intensity (0 to 1)."),
        LoomFunction("selectCurveChannel", ["channel"], kind: .action, access: .app, summary: "Selects the tone curve channel: 0 (All), 1 (Red), 2 (Green), or 3 (Blue)."),
        LoomFunction("moveCurvePoint", ["x", "y", "width", "height"], kind: .action, access: .app, summary: "Moves the tone curve point nearest to x (view coordinates) to the value for y in the curve editor of the given size."),
        LoomFunction("finishAdjustments", ["apply"], kind: .action, access: .app, summary: "Applies (true) or reverts (false) color adjustments and returns to the story editor."),
        LoomFunction("continueToPrivacy", ["event"], kind: .action, access: .app, summary: "Opens the story privacy and posting modal; invokes `on <event>()` once the story is posted."),
        LoomFunction("dismissCaptionMentions", kind: .action, access: .app, summary: "Closes the story caption mention suggestions and cancels their search."),
        LoomFunction("confirmSaveDraft", ["event"], kind: .action, access: .app, summary: "Shows the Save Draft / Discard / Cancel confirmation sheet and invokes `on <event>(choice)` with \"save\", \"discard\", or \"cancel\"."),
        LoomFunction("saveDraft", ["event", "dismiss"], kind: .action, access: .app, summary: "Saves the current story clips as local drafts, removes any opened draft, returns to camera when dismiss is false, and invokes `on <event>(ok, dismiss)`."),
        LoomFunction("discardStory", ["dismiss"], kind: .action, access: .app, summary: "Removes any opened draft and returns to the camera when dismiss is false."),
        LoomFunction("cancelPicker", kind: .action, access: .app, summary: "Cancels an active macOS Photos library picker sheet."),
        LoomFunction("cancelCanvas", kind: .action, access: .app, summary: "Forwards Escape to the embedded story canvas overlay to dismiss or exit the active canvas tool."),
        LoomFunction("cancelGesture", kind: .action, access: .app, summary: "Cancels an in-progress media framing or video note inset placement gesture."),
        LoomFunction("deselectVideoInset", kind: .action, access: .app, summary: "Clears the video note inset selection ring and resize handles."),
        LoomFunction("canvasReturn", kind: .action, access: .app, summary: "Forwards the Return key to the embedded story canvas overlay."),
        LoomFunction("cleanup", kind: .action, access: .app, summary: "Stops active cameras, players, timers, observers and pickers before closing the story composer."),
    ])
}

extension LoomTelegramLibraries {
    public static let widgetAppearance = LoomLibrary(name: "widgetAppearance", summary: "The Appearance card of the empty-chat widgets: system, dark or light theme and the minimalist or colorful chat mode. App-shipped screens only.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record with mode (\"system\" when night mode follows the system, else \"dark\" or \"light\" from the current palette), bubbled (the colorful chat mode is on), g (a palette revision for the mode icon names \"widgetAppearance.<mode>[.active]:<g>\", so a theme change redraws them), monochrome and monochromeBorder (the monochrome palette's selected border colour, accent at 0.65) and minimalist / colorful (image names of the theme previews without and with bubbles, \"widgetAppearance:<min|colorful>:<revision>\"; the revision changes with the previewed theme)."),
        LoomFunction("setMode", ["mode"], kind: .action, access: .app, summary: "system makes night mode follow the system; dark and light install the default dark or day theme and turn the night schedule off."),
        LoomFunction("setBubbled", ["bubbled"], kind: .action, access: .app, summary: "Turns the colorful (bubbled) chat mode on or off."),
        LoomFunction("openAppearance", kind: .action, access: .app, summary: "Opens Settings > Appearance."),
    ])
}

extension LoomTelegramLibraries {
    public static let widgetHiddenSpace = LoomLibrary(name: "widgetHiddenSpace", summary: "The Hidden Chats card the empty-chat widgets lead with while a hidden space is open. App-shipped screens only.", functions: [
        LoomFunction("explain", kind: .action, access: .app, summary: "Shows how safe the hidden space is (the description link)."),
        LoomFunction("hideChats", kind: .action, access: .app, summary: "Opens the chat picker that moves chats into the hidden space."),
        LoomFunction("leave", kind: .action, access: .app, summary: "Leaves the hidden space."),
    ])
}

extension LoomTelegramLibraries {
    public static let widgetStickers = LoomLibrary(name: "widgetStickers", summary: "The Suggest Stickers By Emoji card of the empty-chat widgets: the suggestion mode and three random trending sticker packs. App-shipped screens only.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: a record with mode (\"none\", \"installed\" or \"all\", the emoji sticker suggestion mode), packs (up to three random featured packs: records id, title, media (\"widgetStickers:<id>\", the pack's animated thumbnail)) and cellWidth (290 divided by the pack count)."),
        LoomFunction("setMode", ["mode"], kind: .action, access: .app, summary: "Sets the emoji sticker suggestion mode: none, installed or all."),
        LoomFunction("preview", ["id"], kind: .action, access: .app, summary: "Opens the pack preview; when it closes, the pack's slot shows another random featured pack."),
        LoomFunction("openTrending", kind: .action, access: .app, summary: "Opens Settings > Stickers > Trending Stickers."),
    ])
}

extension LoomTelegramLibraries {
    public static let settingsRoot = LoomLibrary(name: "settingsRoot", summary: "The settings root (AccountViewController): the account header, the section list with icons and badges, account switching.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Settings model with ready, image generation g, optional header (title, formatted phone, username, emoji status, native media and story counts), accounts (identity, title, test and verification flags, native marks, unread count), eligible bots (identity, icon, activation and disclaimer flags), proxy (enabled, online), wallet balance and formatted amount, decimal separator, Stars (units, total), optional nanotons, update text, Dictator status, feature availability and theme capabilities."),
        LoomFunction("destination", kind: .source, access: .app, summary: "The open controller as a screen id record, an ownProfile or businessChat record for native controllers, or nil."),
        LoomFunction("open", ["id"], kind: .action, access: .app, summary: "Opens a section by row id (info, info-avatar, info-status, setStatus, setProfileColor, set2Fa, addAccount, account:<id>, stories, wallet, bot:<peerId>, proxy, general, notifications, privacy, data, sessions, appearance, language, stickers, filters, update, passport, premium, stars, ton, business, gift, faq, ask, dictator, about, headerEdit, headerQr), as the legacy row's action. headerEdit opens the account editor and headerQr the QR Studio."),
        LoomFunction("menu", ["id"], kind: .action, access: .app, summary: "Shows the context menu of a row: account:<id> has Open in Window and Remove Account, and info-avatar has Open Photo when there is a story."),
        LoomFunction("search", ["focused", "query", "responder"], parameterTypes: ["bool", "string", "bool"], kind: .action, access: .app, summary: "Reports the state of the Settings search field: whether it is focused, the text typed in it (empty when it is not focused) and whether its text input is the first responder. The settingsSearch results follow it, and the search screen analytics start and stop with focus."),
        LoomFunction("searchResponder", ["responder"], parameterTypes: ["bool"], kind: .action, access: .app, summary: "Tells the host the search field's text input gained or lost the first responder, so that arrow keys edit the text and Escape clears the field while it is typing."),
    ])
}

extension LoomTelegramLibraries {
    public static let webBrowser = LoomLibrary(name: "webBrowser", summary: "The floating in-app browser window for Telegram Mini Apps, games, Instant View articles and TON sites.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: fullscreen, shakeId, shakeSeq and tabs in session order. Each tab carries its id, selected flag, origin (kind and source title or site URL and host), pageTitle, subtitle, pageURL (host with its surrounding text, or the unmatched address), peer (id, status flags and native control widths), siteIcon, loadingState (none, loading or error), pageLoading, pageError, pageReady, isBackButton, needConfirmation and optional sRGB backgroundColor components (red, green, blue, alpha)."),
        LoomFunction("selectTab", ["id"], kind: .action, access: .app, summary: "Selects the open browser tab with this string id."),
        LoomFunction("selectIndex", ["index"], kind: .action, access: .app, summary: "Selects the open browser tab at zero-based index when one exists."),
        LoomFunction("back", ["id"], kind: .action, access: .app, summary: "Triggers the active page's back action for the tab with this id."),
        LoomFunction("reload", kind: .action, access: .app, summary: "Reloads the currently selected browser tab's page."),
        LoomFunction("closeTab", ["id"], kind: .action, access: .app, summary: "Closes the tab with this id (or the selected tab when empty), exiting fullscreen or hiding the browser window when it is the last tab. Ask first with ui.confirm when the tab requires confirmation."),
        LoomFunction("closeAll", kind: .action, access: .app, summary: "Closes the browser window and all open tabs."),
        LoomFunction("moreMenu", ["anchor"], kind: .action, access: .app, summary: "Shows the browser's more-actions menu anchored to element id anchor, with the active tab's page actions, popular and recently used mini apps, and Close All when multiple tabs are open."),
        LoomFunction("tabMenu", ["id"], kind: .action, access: .app, summary: "Shows the context menu for the browser tab with this id, with page actions for the selected tab and Close when not in fullscreen."),
    ])
}

extension LoomTelegramLibraries {
    public static let aiAgentEditor = LoomLibrary(name: "aiAgentEditor", summary: "Creates or edits a custom AI agent from the agent template picker and the basic agent editor. Every function changes the user's agents, so only app-shipped screens may use them.", functions: [
        LoomFunction("save", ["name", "instructions", "callNotes"], kind: .action, access: .app, summary: "Creates the new agent, or saves the edited one, with this name and these instructions. callNotes true makes it the agent that takes call notes; false stops it doing so. Replies saved(error): nil on success, or the error text to show."),
        LoomFunction("openTemplate", ["title", "state"], kind: .action, access: .app, summary: "Pushes the basic agent editor (ai.agent.basic) into the current modal with this localized title and initial state record. Runs created(value) on this screen when the editor finishes with ui.done(value); back and Escape pop it without an event."),
    ])
}

extension LoomTelegramLibraries {
    public static let storySelect = LoomLibrary(name: "storySelect", summary: "Picks which of the peer's posted stories belong to one story album. Each instance is bound to the album and peer that opened it; nothing changes until submit hands the additions and removals to the caller.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: ready (both the peer's story list and the album are fully loaded), loading (still loading, or a retry is possible when false and not ready) and items, the loaded stories in list order. Each item has id, thumbnail (an image name or nil when the media has no preview), duration (seconds for a video, else nil), date (the full posting date), spokenDuration, seenCount and selected (whether the story will be in the album)."),
        LoomFunction("toggle", ["event", "id"], kind: .action, access: .app, summary: "Adds the story with this id to the album selection or removes it. When adding would pass the album limit from the app configuration, nothing changes and the screen receives on <event>()."),
        LoomFunction("submit", ["event"], kind: .action, access: .app, summary: "Hands the added and removed stories to the caller and replies on <event>(status): done (the screen should close), limit (the selection is over the album limit) or wait (some selected stories are not loaded yet; loading continues)."),
        LoomFunction("retry", kind: .action, access: .app, summary: "Retries loading the story list and the album after a failure."),
        LoomFunction("loadMore", kind: .action, access: .app, summary: "Requests the next page of the peer's stories when the grid scrolls to its end."),
    ])
}

extension LoomTelegramLibraries {
    public static let folderIcon = LoomLibrary(name: "folderIcon", summary: "The icon picker popover of the chat folder editor. Each instance is bound to the folder editor that opened it.", functions: [
        LoomFunction("icons", kind: .source, access: .app, summary: "Source: the folder icons in picker order, each a record with id (its index), image (the icon tinted for the settings list) and emoji (the emoji string, or nil)."),
        LoomFunction("select", ["id"], kind: .action, access: .app, summary: "Sets the folder's icon to the one with this id and closes the popover."),
    ])
}

extension LoomTelegramLibraries {
    public static let exportProgress = LoomLibrary(name: "exportProgress", summary: "The running chat or account data export that opened this progress modal. Every function reads or controls the user's export, so only app-shipped screens may use them.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Publishes ready, password, downloadsMedia and the export phase (preparing, progress, encrypting, completed or failed). Chat exports include peerTitle. Progress supplies processed, total and optional media (name and fraction). Account progress also supplies stage, chatIndex, chatCount, optional peerId and failed peers (peerId and reason). Encrypting supplies the raw fraction. A completed account export includes failed peers and a failed account export includes the failure reason."),
        LoomFunction("cancel", kind: .action, access: .app, summary: "Stops the running export. For an account export that already finished with failures or failed, hides its banner instead. Close the modal after it."),
        LoomFunction("copyPassword", kind: .action, access: .app, sensitive: .secrets, summary: "Copies the encrypted export's password to the clipboard and tells the user it was copied."),
        LoomFunction("showInFinder", kind: .action, access: .app, summary: "Reveals the finished account export folder in Finder."),
    ])
}

extension LoomTelegramLibraries {
    public static let fullExport = LoomLibrary(name: "fullExport", summary: "Starts the Telegram account data export from its settings modal. App-shipped screens only.", functions: [
        LoomFunction("start", ["sections", "media", "megabytes", "path", "format", "encrypted"], kind: .action, access: .app, summary: "Requests a takeout session and starts exporting the account. sections lists the section ids to export (personal, contacts, stories, personal_chats, bot_chats, private_groups, private_channels, public_groups, public_channels, sessions, other), media the selected export media row ids (as chatExport.start), megabytes the file size limit (-1 for unlimited), path the destination folder, format 0 for HTML, 1 for JSON or 2 for both, and encrypted whether to encrypt it. A running export is shown instead. Sends started() when the settings modal should close."),
    ])
}

extension LoomTelegramLibraries {
    public static let forumSidebar = LoomLibrary(name: "forumSidebar", summary: "The trailing topics pane of a forum, monoforum or saved-messages chat. App-shipped screens only.", functions: [
        LoomFunction("search", ["query"], kind: .action, access: .app, summary: "Searches the chat's topics and messages in the rows area, or shows the topic list again for an empty query."),
        LoomFunction("newTopic", kind: .action, access: .app, summary: "Opens the new topic editor (once until the pane appears again)."),
    ])
}

extension LoomTelegramLibraries {
    public static let widgetRecentPeers = LoomLibrary(name: "widgetRecentPeers", summary: "Account data and search for the Chats widget on the empty chat screen.", functions: [
        LoomFunction("data", kind: .source, access: .app, summary: "Publishes favorite and recent lists in display order. Each peer has a packed decimal id, a compact display title and an avatar image name. Also publishes whether the theme is monochrome and whether chat bubbles are enabled."),
        LoomFunction("openSearch", kind: .action, access: .app, summary: "Opens the account’s Quick Switcher search modal from the Chats widget footer."),
    ])
}

extension LoomTelegramLibraries {
    public static let widgetAppIcon = LoomLibrary(name: "widgetAppIcon", summary: "The Dock Icon card of the empty-chat widgets: a shuffled sample of the app icons the user can set as the Dock icon. App-shipped screens only.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: the shown icons as a record: icons (records with id, image, selected, locked (a premium icon for a non-premium user), loading (its file is still downloading), name (empty when unnamed), x and y (its origin inside the icon box)) and boxHeight. The sample is the default icon plus up to seven random others."),
        LoomFunction("select", ["id"], kind: .action, access: .app, summary: "Sets the icon as the Dock icon, or opens the Premium intro for a premium icon when the user is not premium."),
        LoomFunction("shuffle", kind: .action, access: .app, summary: "Picks a new random sample of icons."),
        LoomFunction("openAppearance", kind: .action, access: .app, summary: "Opens Settings > Appearance."),
    ])
}

extension LoomTelegramLibraries {
    public static let storyViewer = LoomLibrary(name: "storyViewer", summary: "Full-screen Telegram story viewer chrome and interactions bound to the active story sequence and media stage.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: publishes live story viewer state as a record: ready, viewportWidth, viewportHeight, contentX, contentY, contentWidth, contentHeight, storyBottom, hasNextGroup, hasPrevGroup, hasNextSlice, hasPrevSlice, hasOverlay, isNotMainScreen, hasModal, hasOverlayModal, hasReactions, reactionsWidth, reactionsHeight, hasLikePanel, likesWidth, likesHeight, isInputFocused, isTextEmpty, isReadingText, isRecording, isPaused, isOwnStory, hasInput, isLiveStream, prevPreview (nil or record with peerId, title, avatar, mediaKey), nextPreview (same), tooltip (nil or record with revision, kind, argument, icon, hasButton, entryId, maxWidth), tooltipDismissal (nil or record with revision, shrinks, pivotX, pivotY), pendingDelete (nil or record with revision, peerId, storyId)."),
        LoomFunction("previous", kind: .action, access: .app, summary: "Steps to the previous story in the current peer's sequence, restarts the first story when there is no previous peer, or transitions to the previous peer group. Closes an open reactions bar first."),
        LoomFunction("next", kind: .action, access: .app, summary: "Steps to the next story in the current peer's sequence, transitions to the next peer group, or closes the viewer after the last story. Closes an open reactions bar first."),
        LoomFunction("prevGroup", kind: .action, access: .app, summary: "Transitions directly to the previous peer's story group when available."),
        LoomFunction("nextGroup", kind: .action, access: .app, summary: "Transitions directly to the next peer's story group when available."),
        LoomFunction("resetInput", kind: .action, access: .app, summary: "Clears keyboard focus from the story reply input and exits reply-focus mode."),
        LoomFunction("closeReactions", ["reactByFirst"], optional: 1, kind: .action, access: .app, summary: "Closes the quick reactions overlay bar. When reactByFirst is true, triggers the first reaction without the parabolic animation instead of dismissing empty."),
        LoomFunction("closeLikePanel", kind: .action, access: .app, summary: "Dismisses the story likes reaction picker overlay and resumes story playback."),
        LoomFunction("closeTooltip", kind: .action, access: .app, summary: "Dismisses the currently displayed story status or confirmation tooltip pill."),
        LoomFunction("releaseTooltip", ["revision"], kind: .action, access: .app, summary: "Releases artwork after the corresponding story tooltip row finishes its dismissal."),
        LoomFunction("openTooltipChat", ["peerId"], kind: .action, access: .app, summary: "Opens the Telegram chat for decimal peerId from the tooltip's View in Chat action and closes the story viewer."),
        LoomFunction("openTooltipLink", ["url"], kind: .action, access: .app, summary: "Handles an inline link tapped inside a story tooltip, such as opening Telegram Premium onboarding for the \"premium\" link."),
        LoomFunction("stopRecording", kind: .action, access: .app, summary: "Cancels an active story reply voice or video recording."),
        LoomFunction("stopReadingText", kind: .action, access: .app, summary: "Collapses expanded story caption reading mode and resumes playback."),
        LoomFunction("requestDelete", kind: .action, access: .app, summary: "Starts deleting the current story when it belongs to the active account and the reply input is unfocused, publishing pendingDelete for confirmation."),
        LoomFunction("showDeleteConfirmation", ["event", "revision"], kind: .action, access: .app, summary: "Shows the Story Viewer confirmation in its fixed appearance and sends event(revision) after approval."),
        LoomFunction("confirmDelete", ["peerId", "storyId"], kind: .action, access: .app, summary: "Executes story deletion for decimal peerId and integer storyId behind modal progress after user confirmation, advancing to the next or previous story or closing the viewer."),
        LoomFunction("showViewers", kind: .action, access: .app, summary: "Opens the viewers modal for the current story, or shows the no-views tooltip when the story has zero views."),
        LoomFunction("toggleSpacePause", ["isLongRelease"], optional: 1, kind: .action, access: .app, summary: "Toggles spacebar pause on press, or clears spacebar pause on long-hold release when isLongRelease is true."),
        LoomFunction("startRecordingShortcut", kind: .action, access: .app, summary: "Starts locked voice or video reply recording via Cmd+R when the reply text is empty, showing the voice-privacy error if voice replies are unavailable."),
        LoomFunction("zoom", ["direction"], kind: .action, access: .app, summary: "Zooms the current story media \"in\" (Cmd+=) or \"out\" (Cmd+-)."),
        LoomFunction("formatInput", ["transform"], kind: .action, access: .app, summary: "Applies a rich-text formatting shortcut to the reply input: \"bold\", \"italic\", \"underline\", \"spoiler\", \"strikethrough\", \"url\" or \"clear\"."),
        LoomFunction("prepareClose", kind: .action, access: .app, summary: "Performs viewer teardown before dismissal: stops reply, profile and delete operations, leaves any active live stream call, runs the disappear morph animation and marks the viewer closed."),
    ])
}

extension LoomTelegramLibraries {
    public static let groupCreate = LoomLibrary(name: "groupCreate", summary: "The New Group screen: members, auto-delete timer and creating the group. The name, photo, username and revoke list use createChannel. App-shipped screens only.", functions: [
        LoomFunction("suggestedTitle", kind: .source, access: .app, summary: "Source: a suggested group name (\"Me & A, B\") when the screen opened with no name and fewer than five members, otherwise an empty string. Emits once the names load."),
        LoomFunction("autoremove", kind: .source, access: .app, summary: "Source: the account's default auto-delete timer as a record with available (the account has a default timer setting) and timeout (seconds, 0 for never). nil until the privacy settings load."),
        LoomFunction("timerTitle", ["seconds"], access: .app, summary: "Returns the unit and whole count used to label an auto-delete interval in seconds."),
        LoomFunction("addMembers", ["event", "exclude"], kind: .action, access: .app, summary: "Opens the contacts picker without the members already in exclude (string ids). Replies on event(ids) with the picked user ids as strings, possibly empty."),
        LoomFunction("step", ["name"], kind: .action, access: .app, summary: "Records a step of the create.group analytics flow: add_member, remove_member, change_title, change_photo or set_auto_delete."),
        LoomFunction("create", ["event", "title", "photo", "peerIds", "autoremove", "username"], kind: .action, access: .app, summary: "Creates the group with the members (string ids), the auto-delete timer in seconds (nil keeps the account default), the public username when the screen requires one, and the photo chosen through createChannel.pickPhoto, behind the modal progress, then opens it. Replies on event(ok): false when creation failed, after its alert."),
    ])
}

extension LoomTelegramLibraries {
    public static let modelViewer = LoomLibrary(name: "modelViewer", summary: "The 3D model viewer opened from a model file in a chat: its file's details and the file actions the chat allows.", functions: [
        LoomFunction("info", ["stats"], access: .app, summary: "Returns size formatted for the file and the format extension when known. With a scene statistics record, dimensions contains its x, y and z measurements formatted to four significant digits."),
        LoomFunction("open", kind: .action, access: .app, summary: "Opens the model file in the system's default app, after preparing a readable copy off the main thread. Does nothing when the chat forbids saving the file."),
        LoomFunction("showInFinder", kind: .action, access: .app, summary: "Reveals the model file in Finder, when the chat allows it."),
        LoomFunction("saveAs", kind: .action, access: .app, summary: "Shows the save panel for the model file, when the chat allows it."),
    ])
}

extension LoomTelegramLibraries {
    public static let instantView = LoomLibrary(name: "instantView", summary: "Controls the Instant View window and the Instant View browser tab, and their stack of article pages.", functions: [
        LoomFunction("reader", kind: .source, access: .app, summary: "Live record of the active article: id identifies the web page, websiteName is optional, stackDepth counts the articles in the navigation stack, scrolled reports whether the page is below its top, progress is 0 to 1, and fullScreen and spaceScroll are the current window mode and keyboard preference (always true in the browser tab)."),
        LoomFunction("pages", kind: .source, access: .app, summary: "Source: the article pages that are mounted, back to front, as records with key (names the page's hosted Media, \"instantView:page:<key>\") and side (0 the page in front, 1 the page behind it, shifted a third of the width to the left, 2 a page entering or leaving at the right edge). Only the top page is mounted while the stack rests; a push mounts the new page at side 2 and a pop mounts the revealed page at side 1, then once the screen has rendered the host moves the sides so the document animates the offsets, and drops the page that left after the slide."),
        LoomFunction("serif", kind: .source, access: .app, summary: "Reports the account's saved Instant View font preference. True means Georgia and false means San Francisco."),
        LoomFunction("setSerif", ["enabled"], kind: .action, access: .app, summary: "Saves the account's Instant View font preference and updates open articles through the reader's existing appearance subscription. True selects Georgia and false selects San Francisco."),
        LoomFunction("push", ["id"], kind: .action, access: .app, summary: "Pushes the article supplied by the caller if its web page identifier matches id, then brings the Instant View window to the front and restores it if minimized."),
        LoomFunction("back", kind: .action, access: .app, summary: "Returns to the previous article in the Instant View window's article stack."),
        LoomFunction("share", kind: .action, access: .app, summary: "Presents Telegram's share picker in the Instant View window for the loaded article's original URL."),
        LoomFunction("openInBrowser", ["event"], kind: .action, access: .app, summary: "Sends the loaded article's original URL to Telegram's external link handler, preserving its Lockdown Mode and hostname checks. Runs on <event>(id) with that web page's identifier once the link is handed off, so the reader can pop or close. With no URL it does nothing."),
        LoomFunction("scroll", ["direction"], kind: .action, access: .app, summary: "Scrolls the current Instant View article one 50 point keyboard step in direction up or down."),
        LoomFunction("exitFullScreen", kind: .action, access: .app, summary: "Leaves full screen for the Instant View window. The reader source reports the new mode after the transition completes."),
    ])
}

extension LoomTelegramLibraries {
    public static let instantPage = LoomLibrary(name: "instantPage", summary: "An Instant View article page: live document blocks, appearance, stored state, link and anchor navigation, media playback and scrolling. App-shipped screens only.", functions: [
        LoomFunction("document", kind: .source, access: .app, summary: "Source: watches the article webpage (including actualized updates), Instant View appearance (serif font and saved read position), app theme, stored details state and async code syntax highlighting. Emits a record with ready, pageUrl, title, websiteName, isComplete, rtl, serif, backgroundColor, textColor, secondaryColor, linkColor, codeBg, codeHeaderBg, separatorColor, controlColor, grayBg, ringBackground (the disc colour of the media download ring), detailsArrowColor, blocks, links, anchors, storedDetails, initialAnchor, savedScrollBlockId, savedScrollOffset, highlightVersion and slideshows (a record per slideshow with more than one slide: key, the block id, and count)."),
        LoomFunction("syncViewport", ["width", "height"], kind: .source, access: .app, summary: "Source: informs the article layout session of the current viewport width and height so media, tables, collages and dividers recompute their pixel geometry. Emits the applied width."),
        LoomFunction("containsRTL", ["text"], access: .app, summary: "Whether text contains a right-to-left character for Instant Page row alignment."),
        LoomFunction("parseLink", ["url"], access: .app, summary: "Splits url at # into a record with base (the portion before #) and anchor (the percent-decoded fragment after #, or an empty string when absent)."),
        LoomFunction("mergeDetails", ["current", "stored"], access: .app, summary: "Returns a copy of current (details expansion flags keyed by index string) with entries from stored added only for keys not already present in current."),
        LoomFunction("withDetailsExpanded", ["current", "indices"], access: .app, summary: "Returns a copy of current (details expansion flags keyed by index string) with every details index in indices set to true."),
        LoomFunction("openUrl", ["url", "webpageId", "progressEvent"], kind: .action, access: .app, summary: "Opens an external or Telegram link from the article through InstantPageHooks, cancelling any prior webpage fetch and replying on progressEvent(progress) with 0...1 loading progress."),
        LoomFunction("openExternalUrl", ["url"], kind: .action, access: .app, summary: "Opens an external URL directly through Telegram's external link handler (used for map locations and embedded video covers)."),
        LoomFunction("openPeer", ["peerId", "openChat", "messageId"], kind: .action, access: .app, summary: "Opens a Telegram peer chat or profile from the article through InstantPageHooks and closes open modals."),
        LoomFunction("openMedia", ["mediaIndex", "slideIndex"], kind: .action, access: .app, summary: "Opens the Instant View media gallery at mediaIndex offset by slideIndex with an interactive zoom transition from the hosted video view or the drawn photo or slide."),
        LoomFunction("mediaStatus", kind: .source, access: .app, summary: "Source: watches the download state of the drawn photos and the embed covers that are on screen. Emits a record keyed by the media tile's key, with a record per tile that shows a ring: ring (\"fetching\", \"remote\" after a cancelled download, or \"play\" for a loaded embed cover) and progress (0...1). Tiles without a ring have no entry. A tile is watched, and its photo downloaded, while its image is loaded by the screen."),
        LoomFunction("toggleMediaFetch", ["key"], kind: .action, access: .app, summary: "Cancels the download of the drawn media tile with this key while it is fetching, or starts it again after a cancel. Does nothing for a tile that is not on screen."),
        LoomFunction("audio", kind: .source, access: .app, summary: "Source: watches the audio the article is playing. Emits nil until an audio block starts (or the app's own player already plays one of the article's files), then a record with id (the audio block's audioId), playing, progress (0...1), clock (the render-server playback record for Slider.playback, nil unless playing) and fetching (the fraction of the file buffered from its start, 0 when complete)."),
        LoomFunction("toggleAudio", ["audioId"], kind: .action, access: .app, summary: "Starts inline playback of the article audio with this audioId, or pauses and resumes it when it is already the current one. Starting another audio replaces the current one: audio the article started is stopped, and the app's own player is left playing."),
        LoomFunction("seekAudio", ["audioId", "progress"], kind: .action, access: .app, summary: "Seeks the article audio with this audioId to a fraction from zero to one. Does nothing unless that audio is the current one."),
        LoomFunction("setDetailsExpanded", ["index", "expanded"], kind: .action, access: .app, summary: "Records the expanded or collapsed state of the collapsible details section at index so stored-state snapshots and offscreen anchor offsets stay synchronized."),
        LoomFunction("expandDetails", ["indices"], kind: .action, access: .app, summary: "Expands every details section index in indices in the session without animation before scrolling to an anchor inside them."),
        LoomFunction("setWebEmbedHeight", ["embedIndex", "height"], kind: .action, access: .app, summary: "Records a grown height reported by a web embed's resize_frame message and schedules a debounced 80 ms layout refresh."),
        LoomFunction("scrollToBlock", ["blockId", "offset", "animated"], kind: .action, access: .app, summary: "Scrolls the article scroll view to the element with blockId plus offset in points, or to the top when blockId is empty."),
        LoomFunction("scrollBy", ["delta", "animated"], kind: .action, access: .app, summary: "Scrolls the article vertically by delta points (negative scrolls up, positive scrolls down), clamped to the document bounds."),
        LoomFunction("reportProgress", ["progress"], kind: .action, access: .app, summary: "Publishes the current 0...1 article loading progress to the article's host container."),
        LoomFunction("syncChrome", ["active"], kind: .action, access: .app, summary: "Reports appear and disappear transitions so the host container receives current scroll state on appear and tears down window interactions on disappear."),
    ])
}

extension LoomTelegramLibraries {
    public static let starsList = LoomLibrary(name: "starsList", summary: "Telegram Stars and Gram (TON) balance, top-up options, subscriptions, transactions and withdrawals for the Stars list modal.", functions: [
        LoomFunction("data", kind: .source, access: .app, summary: "Source: watches the account's Stars or TON balance, top-up or gift options, active subscriptions, transaction history and revenue stats for the screen's currency and source. Emits a record with currency (\"stars\" or \"ton\"), source (\"account\", \"buy\", \"purchase\", \"purchaseSubscribe\", \"prolongSubscription\", \"gift\" or \"reactions\"), suffix, requested, peerTitle, giftAvatar, blurEnabled, balance, largeBalanceText, tonBalance, tonBalanceUsd, tonTopUpAvailable, canWithdraw, walletWithdrawalAvailable, withdrawalAmount, affiliateEnabled, overviewAvailable, overviewTotal, options, subscriptions, transactions, isLoading, canLoadMoreSubscriptions and canLoadMoreTransactions. A nil balance means loading. Transaction rows include the signed amount and nanos, source, flags, counts and media references."),
        LoomFunction("scrolled", kind: .source, access: .app, summary: "Source: true while the modal's scroll view is scrolled past the top, fading in the floating header backdrop and title."),
        LoomFunction("buy", ["optionId"], kind: .action, access: .app, sensitive: .money, summary: "Starts purchasing the top-up or gift option with optionId using App Store or bot payment checkout, plays confetti and shows the confirmation notice on success, and sends on purchased() so the modal closes."),
        LoomFunction("buyMore", kind: .action, access: .app, summary: "Opens the Stars top-up modal from the Stars account balance screen."),
        LoomFunction("giftStars", kind: .action, access: .app, summary: "Opens the multi-recipient Gift Stars picker from the Stars account balance screen."),
        LoomFunction("openAffiliate", kind: .action, access: .app, summary: "Opens the account's Affiliate Program screen. Close the modal first with ui.done()."),
        LoomFunction("openStatsOrWithdraw", kind: .action, access: .app, summary: "For Stars, opens the account's Stars monetization statistics. For TON, starts the TON withdrawal flow (opening the Gram Wallet vs Fragment destination chooser or the Fragment password prompt)."),
        LoomFunction("withdrawTo", ["destination"], kind: .action, access: .app, sensitive: .money, summary: "From the TON withdrawal destination modal, pushes the Two-Step Verification password prompt for destination (\"wallet\" for Gram Wallet or \"fragment\" for Fragment)."),
        LoomFunction("openTransaction", ["key", "rowId"], kind: .action, access: .app, summary: "Opens the transaction details modal for the transaction with this key, morphing from the element with id rowId."),
        LoomFunction("openSubscription", ["key", "rowId"], kind: .action, access: .app, summary: "Opens the subscription details modal for the subscription with this key, morphing from the element with id rowId."),
        LoomFunction("loadMoreTransactions", kind: .action, access: .app, summary: "Loads the next page of Stars or TON transactions."),
        LoomFunction("loadMoreSubscriptions", kind: .action, access: .app, summary: "Loads the next page of active Stars subscriptions."),
        LoomFunction("openRecommendedApps", kind: .action, access: .app, summary: "Opens the Recommended Mini Apps modal showing apps that accept Stars."),
    ])
}

extension LoomTelegramLibraries {
    public static let emptyChat = LoomLibrary(name: "emptyChat", summary: "The account's empty chat pane, shown when no conversation is selected.", functions: [
        LoomFunction("tipsPreference", kind: .source, access: .app, summary: "Reads whether tips should be visible when opening the empty chat pane. Defaults to true when no choice has been saved."),
        LoomFunction("carouselReady", kind: .source, access: .app, summary: "Publishes whether the first tip card has finished loading, even if the carousel is hidden."),
        LoomFunction("appearance", kind: .source, access: .app, summary: "Publishes illustrated (the plain chat background uses the empty-chat illustration) and bubbled (the selected theme uses chat bubbles) whenever the app appearance changes."),
        LoomFunction("onStage", kind: .source, access: .app, summary: "Publishes whether the empty chat pane is being shown in navigation. Loading a pane in advance leaves this false."),
        LoomFunction("saveTipsPreference", ["visible"], kind: .action, access: .app, summary: "Saves whether to show tips the next time the ordinary empty chat pane opens."),
        LoomFunction("clearSelection", kind: .action, access: .app, summary: "Clears the account's selected conversation so the window uses its default chat background and stops showing conversation-specific controls."),
        LoomFunction("search", kind: .action, access: .app, summary: "Focuses the chat list's global search with an empty query and no peer filter."),
        LoomFunction("previousTip", kind: .action, access: .app, summary: "Moves the empty chat carousel to the previous tip, wrapping from the first card to the last."),
        LoomFunction("nextTip", kind: .action, access: .app, summary: "Moves the empty chat carousel to the next tip, wrapping from the last card to the first."),
    ])
}

extension LoomTelegramLibraries {
    public static let chatThemeSelector = LoomLibrary(name: "chatThemeSelector", summary: "Previews and applies the theme and wallpaper for the chat that opened the inline theme picker, including collectible gifts that can be used as chat themes.", functions: [
        LoomFunction("session", kind: .source, access: .app, summary: "Streams the chat name, opening theme ID (selected), installed theme ID, opening bubble preference, current wallpaper token and default wallpaper token. The theme ID none means no theme."),
        LoomFunction("catalog", ["bubbled"], kind: .source, access: .app, summary: "Streams the ordered theme IDs and tile records keyed by ID, with wallpaper token, thumbnail, sticker or emoji, owner avatar, accessibility label and loading flag. Collectibles come first, followed by standard chat themes once all collectible pages are loaded. canLoadMore is true when another page is available."),
        LoomFunction("preview", ["id", "bubbled"], kind: .action, access: .app, summary: "Previews the selected theme and bubble style in the open chat without saving either. Use none to preview the app's default theme."),
        LoomFunction("checkOwner", ["id", "event"], kind: .action, access: .app, summary: "Checks whether the selected collectible theme is used in another chat. Replies on event with the requested ID, an availability status (available, transfer or missing), and the other chat's display name when known."),
        LoomFunction("apply", ["id", "bubbled"], kind: .action, access: .app, summary: "Saves the selected theme to this chat, persists a changed bubble preference and drops the temporary chat preview when the request finishes. Call only after checking whether the user must confirm moving a collectible theme."),
        LoomFunction("chooseWallpaper", ["event"], kind: .action, access: .app, summary: "Opens the wallpaper chooser with this chat's current wallpaper. Sends event once a wallpaper is applied. Dismissing the chooser leaves the theme picker open."),
        LoomFunction("removeWallpaper", kind: .action, access: .app, summary: "Removes the custom wallpaper from this chat on the current user's side."),
        LoomFunction("loadMore", kind: .action, access: .app, summary: "Requests the next page of collectible chat themes when another page is available."),
    ])
}

extension LoomTelegramLibraries {
    public static let communityEdit = LoomLibrary(name: "communityEdit", summary: "Reads and edits the active community’s name, chat permissions, linked chats and photo.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Also stackScale, the community stack artwork’s size over its front card, so the stacked cards sit behind the photo as legacy AvatarControl draws them. Streams the community’s saved title, chat permission, avatar, upload progress and the picked photo being uploaded (a picked:<n> name), administrator and request counts, linked chats and their member counts, the chat limit, and the current user’s administrator and creator flags."),
        LoomFunction("save", ["title", "adminsOnly"], kind: .action, access: .app, summary: "Updates the name and who can add chats. Pass nil for each unchanged field. Replies with communityEditSaved(success)."),
        LoomFunction("openAdmins", kind: .action, access: .app, summary: "Opens the administrator list for this community."),
        LoomFunction("openPendingRequests", kind: .action, access: .app, summary: "Opens the pending membership and chat requests for this community."),
        LoomFunction("openRemovedUsers", kind: .action, access: .app, summary: "Opens the list of users removed from this community."),
        LoomFunction("pickChat", ["title"], kind: .action, access: .app, summary: "Presents the chat picker and excludes already linked chats. Replies with communityEditChatPicked(peerId) after a selection."),
        LoomFunction("openAddChat", ["peerId"], kind: .action, access: .app, summary: "Opens the confirmation screen for adding the selected chat to this community."),
        LoomFunction("removeChat", ["peerId"], kind: .action, access: .app, summary: "Unlinks an existing chat from the community when the current user is an administrator. Replies with communityEditRemoved(peerId, success)."),
        LoomFunction("deleteCommunity", kind: .action, access: .app, summary: "Deletes this community when the current user is its creator. Replies with communityEditDeleted(success)."),
        LoomFunction("pickPhoto", kind: .action, access: .app, summary: "Opens the local image picker and crop editor, then uploads the cropped community photo. Emits communityEditPhotoFailed on an error."),
        LoomFunction("cancelPhotoUpload", kind: .action, access: .app, summary: "Cancels the active community photo upload."),
    ])
}

extension LoomTelegramLibraries {
    public static let peerMediaGifts = LoomLibrary(name: "peerMediaGifts", summary: "Gifts tab of a user or channel profile: the collection strip, gift card grid, collection management and gift actions bound to the profile peer that opened the screen.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Watches the profile peer and gift contexts. Emits ready, loading, ownProfile, creator, hasAddressName, selectedCollection, count, allGiftCount (loaded unfiltered gifts), collectionGiftsLimit, collectionsLimit, inProfile, liquidGlass, sRGB components for optional profileCardColor and profileLabelColor, accentColor and themeTextColor, collections (ordered id, title, hasIcon and loaded giftCount, nil until received), wornGiftId (optional decimal string), and gifts (GiftCard records with hasReference, isUnique and collectionIds)."),
        LoomFunction("selectCollection", ["id"], kind: .action, access: .app, summary: "Selects the gift collection with this integer id (-1 selects All Gifts) and updates peerMediaGifts.state."),
        LoomFunction("createCollection", ["giftKey"], optional: 1, kind: .action, access: .app, summary: "Opens the create-collection name prompt (16-character limit) and creates a new collection, optionally pre-populated with the gift identified by giftKey, then selects the new collection."),
        LoomFunction("renameCollection", ["id"], kind: .action, access: .app, summary: "Opens the rename prompt prefilled with the current title of the collection with this id (16-character limit) and saves the new title."),
        LoomFunction("deleteCollection", ["id"], kind: .action, access: .app, summary: "Deletes the gift collection with this id. Ask for confirmation first with ui.confirm."),
        LoomFunction("shareCollection", ["id"], kind: .action, access: .app, summary: "Opens the share sheet for the public link of the collection with this id."),
        LoomFunction("openAddGifts", ["collectionId"], kind: .action, access: .app, summary: "Opens the gift multi-picker modal for the collection with this id and applies added and removed gifts when confirmed."),
        LoomFunction("toggleGiftInCollection", ["collectionId", "giftKey"], kind: .action, access: .app, summary: "Adds the gift identified by giftKey to the collection with collectionId, or removes it if already present."),
        LoomFunction("openGift", ["giftKey"], kind: .action, access: .app, summary: "Opens the detail modal for the gift identified by giftKey (unique collectible view or gift transaction view), morphing from its card element."),
        LoomFunction("openGiftMenu", ["giftKey"], kind: .action, access: .app, summary: "Shows the current profile gift menu shared with gift details, revalidating its reference and profile ownership before actions."),
        LoomFunction("togglePin", ["giftKey"], kind: .action, access: .app, summary: "Pins (up to 6) or unpins the unique gift identified by giftKey at the top of the profile's gifts."),
        LoomFunction("toggleWear", ["giftKey"], kind: .action, access: .app, summary: "Wears or takes off the unique gift identified by giftKey as the peer's emoji status."),
        LoomFunction("transferGift", ["giftKey"], kind: .action, access: .app, summary: "Opens the gift transfer flow for the unique gift identified by giftKey, checking Stars balance and presenting transfer outcome."),
        LoomFunction("toggleVisibility", ["giftKey"], kind: .action, access: .app, summary: "Shows or hides the gift identified by giftKey on the peer's profile."),
        LoomFunction("copyGiftLink", ["giftKey"], kind: .action, access: .app, summary: "Copies the public collectible link of the unique gift identified by giftKey to the clipboard."),
        LoomFunction("loadMore", kind: .action, access: .app, summary: "Requests the next page of gifts for the currently selected collection."),
        LoomFunction("reorderCollections", ["order"], kind: .action, access: .app, summary: "Persists a new display order of collection ids (a list of integer collection ids)."),
    ])
}

extension LoomTelegramLibraries {
    public static let audioPlaylist = LoomLibrary(name: "audioPlaylist", summary: "The audio queue sheet opened from the inline player or from music on a Telegram profile. Its library belongs to the open sheet and uses the queue and account that opened it.", functions: [
        LoomFunction("tracks", kind: .source, access: .app, summary: "Streams the displayed queue window, with mode (chat, own, or profile), profile title, initial anchor id and its row index, whether tracks can be reordered, whether earlier or later chat history is available, and items containing message id, row index, saved music id, title, subtitle and artwork name."),
        LoomFunction("playback", kind: .source, access: .app, summary: "Watches the sheet's audio player. Returns nil when there is no current song, or the current track id, title, artist, cover, saved music id, playing state, button availability, order, repeat, timeline progress and buffered ranges."),
        LoomFunction("savedIds", kind: .source, access: .app, summary: "Watches the active account's saved music ids as decimal strings, so the current song and track menus follow server changes."),
        LoomFunction("scrollPosition", ["offset"], kind: .source, access: .app, summary: "Publishes the playlist's latest scroll offset as a source value so the sheet can compare it with the previous offset when loading newer chat history."),
        LoomFunction("scrollToTrack", ["offset", "centerId"], kind: .action, access: .app, summary: "Moves the playlist to this document offset without animation. If centerId is the message id of a track, animates that track to the center, including when its row has not been realized yet."),
        LoomFunction("control", ["command", "reveal"], kind: .action, access: .app, summary: "Controls the active queue: previous, next, playPause, order or repeat. When reveal is true, a successful step to a chat song replies with steppedToTrack(id) so the sheet can reveal that row."),
        LoomFunction("seek", ["progress"], kind: .action, access: .app, summary: "Seeks the active track to a fraction from zero to one when the listener releases the scrubber."),
        LoomFunction("searchArtist", ["artist"], kind: .action, access: .app, summary: "Prefills the active player's account-wide search with this artist's name and focuses it."),
        LoomFunction("page", ["direction"], kind: .action, access: .app, summary: "Requests the next anchored chat history window toward top (newer) or bottom (earlier). For a profile, bottom requests more saved music."),
        LoomFunction("setSaved", ["id", "add", "fromRow"], kind: .action, access: .app, summary: "Adds or removes a song from the active user's profile. A row supplies its message id and uses the file in that row. The current-track affordance supplies the current saved music id and uses its original media reference."),
        LoomFunction("sendToSelf", ["track"], kind: .action, access: .app, summary: "Enqueues a copy of the audio file in the selected playlist row in the active account's Saved Messages."),
        LoomFunction("move", ["track", "after"], kind: .action, access: .app, summary: "Moves one track in the active user's own profile playlist after the given track id, or to the start when after is nil."),
    ])
}

extension LoomTelegramLibraries {
    public static let affiliateProgram = LoomLibrary(name: "affiliateProgram", summary: "Affiliate program preview opened for a bot and a target peer. App-shipped screens only.", functions: [
        LoomFunction("programPreview", kind: .source, access: .app, summary: "Reads the target peer for the affiliate program preview supplied by the caller. Emits nil until loaded, then a record with botName, botAvatar and peerAvatar (Image names, with a nil peerAvatar when the target peer is unavailable), commission (permille), duration (months, 2147483647 for lifetime), monthlyUsers (subscriber count, or nil when unknown), and revenue (daily Stars per user as whole and nanos)."),
        LoomFunction("join", ["event"], kind: .action, access: .app, summary: "Connects the target peer to the previewed bot's affiliate program behind Telegram's modal progress indicator. Replies to on <event>(status) once with connected, failed or cancelled."),
    ])
}

extension LoomTelegramLibraries {
    public static let store = LoomLibrary(name: "store", summary: "The document's own key-value storage in the account database (docs/loom/engine/storage.md). The host gives each screen, widget or document one namespace; a document passes only keys and can't reach another namespace. Values are null, bools, numbers, strings, lists and records. Reads come from memory; writes are saved off the main thread. Without a namespace from the host every function returns nil and does nothing. A refused write runs `on storeError(reason, key)` with reason quota, keys, key, value, rate or account.", functions: [
        LoomFunction("get", ["key"], parameterTypes: ["string"], returnType: "value?", example: "let saved = store.get(\"draft\")", summary: "The stored value of key, or nil. Not reactive: an expression using it is not re-evaluated when the key changes; follow a key with store.watch."),
        LoomFunction("keys", ["prefix"], parameterTypes: ["string"], optional: 1, returnType: "[string]", example: "let all = store.keys(\"note.\")", summary: "The stored keys that start with prefix (every key without one), sorted."),
        LoomFunction("usage", [], returnType: "record", example: "let u = store.usage()", summary: "[\"bytes\": Int, \"keys\": Int, \"maxBytes\": Int, \"maxKeys\": Int]: how much of the namespace's quota is used."),
        LoomFunction("set", ["key", "value"], parameterTypes: ["string", "value"], kind: .action, example: "store.set(\"count\", count + 1)", summary: "Stores value under key (1-256 bytes of text). store.get and store.watch see it at once; it is saved shortly after."),
        LoomFunction("remove", ["key"], parameterTypes: ["string"], kind: .action, example: "store.remove(\"draft\")", summary: "Removes the stored value for key from the document's namespace."),
        LoomFunction("clear", [], kind: .action, example: "store.clear()", summary: "Removes every key of the namespace."),
        LoomFunction("flush", [], kind: .async, returnType: "bool", example: "await store.flush()", summary: "Flushes pending writes for this namespace to disk and resolves to true once durable. Fails with \"unavailable\" if the namespace was revoked."),
        LoomFunction("watch", ["key", "default"], parameterTypes: ["string", "value"], optional: 1, kind: .source, returnType: "value", example: "state count = 0 from store.watch(\"count\", 0)", summary: "Follows key: state count = 0 from store.watch(\"count\", 0). Emits the stored value, or default while the key is missing (nothing at all without a default), and again after every change from any document of the namespace. A value already in memory arrives before the first render."),
    ])
}

extension LoomTelegramLibraries {
    public static let declarations: [LoomLibrary] = [
        shareExtension,
        store,
        instantView,
        instantPage,
        emptyChat,
        chatThemeSelector,
        gifPanel,
        stickerPanel,
        audioPlaylist,
        forumSidebar,
        widgetRecentPeers,
        widgetCarousel,
        widgetAppIcon,
        groupCreate,
        modelViewer,
        contactsList,
        settingsRoot,
        aiAgentEditor,
        exportProgress,
        fullExport,
        storyViewer,
        inviteLinks,
        channelWallpapers,
        passport,
        entertainmentPanel,
        newsHome,
        storyMedia,
        newsList,
        saveNotice,
        channelStatistics,
        walletHome,
        widgetAppearance,
        widgetHiddenSpace,
        widgetStickers,
        walletTonConnect,
        mainTabBar,
        chatHistoryDrawn,
        chatKeyboard,
        mainShell,
        chatHeader,
        chatAccessory,
        inputContext,
        chatChips,
        chatInputMenu,
        chatStaged,
        chatPaidStars,
        chatScreenChrome,
        chatMonoforum,
        foldersSidebar,
        chatInputDisallow,
        chatInputAttach,
        chatInputAI,
        chatInputExpand,
        chatInputBotMenu,
        chatInputActions,
        chatInputSend,
        chatInputState,
        chatInputSelection,
        chatInputSendAs,
        chatInputRecording,
        chatInputActionChips,
        chatInputDictation,
        calendarModal,
        calendarSearch,
        selectGifts,
        calendarPicker,
        dateSelector,
        videoRecorder,
        previewSender,
        editImage,
        groupMembers,
        peerRows,
        peerEdit,
        peerActions,
        peerIdentity,
        authUpdate,
        messagesPrivacy,
        folders,
        account,
        chatExport,
        navigate,
        ui,
        premiumStatus,
        audioVolume,
        wallet,
        community,
        botAdmin,
        gigagroup,
        quickReplies,
        aiStyle,
        archive,
        appupdate,
        ai,
        calls,
        groupcall,
        reactions,
        aiAccess,
        proxy,
        peers,
        liteMode,
        language,
        business,
        developer,
        loomdev,
        notifications,
        privacySecurity,
        aiProfile,
        device,
        lockdown,
        savedTag,
        tonFunding,
        media,
        settingsSearch,
        countryPicker,
        peerInfo,
        ageVerification,
        vcard,
        inviteJoin,
        invitePermanent,
        twoStep,
        factCheck,
        rtmp,
        location,
        channelAdmins,
        password,
        forum,
        report,
        contacts,
        newTheme,
        agentProvider,
        stars,
        inputURL,
        agentPicker,
        stickerPack,
        stickerPreview,
        entertainmentSidebar,
        emojies,
        autoremove,
        autoNight,
        accountReset,
        webApp,
        webpage,
        webGame,
        website,
        loginEmail,
        globalAutoremove,
        authEmail,
        authEmailSetup,
        authPassword,
        authCode,
        authSignup,
        authWord,
        authQr,
        auth,
        onchainOffer,
        collectible,
        richTextCompose,
        recentActions,
        shortcutLibrary,
        aiStylePreview,
        storyStealthMode,
        aboutFeature,
        paidPrice,
        invitePrivacy,
        premiumPrivacy,
        desktopCapture,
        desktopCapturer,
        premiumBoarding,
        premiumFeatures,
        channelAdmin,
        dictator,
        wallpaperPicker,
        session,
        sessions,
        giftTransfer,
        giftTransferConfirm,
        auctionAcquired,
        storyStarMessage,
        diceStake,
        viewOnce,
        secretChatKey,
        blocklist,
        members,
        permissions,
        affiliate,
        affiliateProgram,
        groupMessageModeration,
        businessLinks,
        inviteDetails,
        inviteQr,
        inviteEdit,
        premiumGifting,
        passkeys,
        starPurchase,
        starReactions,
        suggestedPost,
        giftOffer,
        chatList,
        chatListChrome,
        communityList,
        downloads,
        paymentCard,
        newPoll,
        about,
        storageExceptions,
        privacyExceptions,
        selectivePrivacy,
        storageUsage,
        storageUsageScreen,
        storageMedia,
        galleryThumbs,
        galleryControls,
        galleryVideo,
        peerCallChrome,
        peerMedia,
        suggestPost,
        affiliateStart,
        quickPreview,
        usernames,
        passcode,
        coldStartLock,
        passcodeSettings,
        discussion,
        businessTimezones,
        shippingInfo,
        walletAuthorize,
        walletRecipient,
        walletDetails,
        walletAmount,
        walletIntro,
        walletHero,
        webTransfer,
        customEmoji,
        dataStorage,
        generalSettings,
        webSessions,
        installedStickers,
        blockedPeers,
        archivedStickers,
        featuredStickers,
        webbotShareMessage,
        businessIntro,
        checkout,
        encryptedExport,
        communityRequests,
        auctionBid,
        auctionList,
        giveaway,
        assistantSidebar,
        assistantTab,
        aiFloating,
        boostReassign,
        storyLink,
        starWithdraw,
        aiAgentProfile,
        editTheme,
        groupEmojiPack,
        groupStickerSet,
        suggestLanguage,
        premiumLimit,
        savedPeers,
        groupsInCommon,
        quickSwitcher,
        recentCalls,
        altTab,
        callRating,
        paymentsReceipt,
        shareCloudFolder,
        locationPreview,
        channelParticipant,
        sendAudio,
        restricted,
        appearance,
        customAccentColor,
        giftLink,
        marketplace,
        starMonetization,
        modalAlert,
        progressModal,
        wallpaperPreview,
        richTextEditor,
        loginWidget,
        affiliateLink,
        similarBots,
        starGiftNftValue,
        awaitingReset,
        frozenAccount,
        similarChannels,
        inactiveChannels,
        themePreview,
        avatarConstructor,
        fragmentPrice,
        createChannel,
        channelVisibility,
        channelIntro,
        newTodo,
        groupCallInviteLink,
        statsSections,
        groupsStats,
        pollResults,
        networkUsage,
        autoDownload,
        terms,
        boost,
        storyPrivacy,
        translate,
        storySearch,
        createBot,
        RequestJoinMemberList,
        channelReactions,
        editAccountInfo,
        walletCollectible,
        businessMessage,
        groupCallScreen,
        businessChatbot,
        walletReceive,
        walletGiftDeposit,
        walletMoveGift,
        walletPeerBalance,
        changePhoneIntro,
        selectPeers,
        qrStudio,
        peerMediaList,
        peerMediaPolls,
        authPhone,
        starTransaction,
        gifting,
        folderEditor,
        selectColor,
        selectColorParent,
        sectionsBar,
        messageStats,
        peerMediaSavedMessages,
        peerMediaPhotos,
        starGiftSelfAuction,
        starGiftNft,
        giftCrafting,
        starGiftSell,
        starGiftAddMessage,
        channelBoostStats,
        walletTransaction,
        newsSearch,
        giftModelBuilder,
        forumSettings,
        walletImport,
        pollStats,
        imageCanvas,
        imageCutout,
        giftPreview,
        walletSend,
        folderIcon,
        storyCreation,
        webBrowser,
        storySelect,
        videoPip,
        videoTools,
        videoEditor,
        videoTrim,
        editImageControls,
        starsList,
        share,
        videoAvatar,
        locationPicker,
        lockdownConfirm,
        peerMediaGifts,
        communityEdit,
    ]
}

extension LoomTelegramLibraries {
    public static let videoPip = LoomLibrary(name: "videoPip", summary: "The floating round video shown over the window while a playing round video message is scrolled out of the chat. The screen is the 200x200 bubble; positions are in the window's content view coordinates, origin at the bottom left, of the bubble's bottom-left corner. The host sends show(w, h, placed, animated) when the bubble should appear, hide(w, h, animated) when it should go, and pointerDown(x, y), pointerDrag(dx, dy, w, h) and pointerUp(x, y, w, h) for a mouse press, drag and release on the bubble (x, y the bubble's current origin, dx, dy the pointer's movement since the press, w, h the content view size).", functions: [
        LoomFunction("ring", kind: .source, access: .app, summary: "Source: the playing position ring as a record with state (\"impossible\" while the round video plays or is paused, \"none\" otherwise), progress (0 to 1) and force (true while paused, so the ring jumps instead of animating)."),
        LoomFunction("place", ["x", "y", "animated"], kind: .action, access: .app, summary: "Moves the bubble's bottom-left corner to x, y in the window's content view, animated or at once."),
        LoomFunction("slideOut", ["x", "y", "animated"], kind: .action, access: .app, summary: "Moves the bubble to x, y (outside the window edge), then removes it from the window and clears its video, unless it was shown again meanwhile."),
        LoomFunction("fade", ["opacity", "animated"], kind: .action, access: .app, summary: "Sets the whole bubble's opacity (0 to 1), animated over 0.2 s or at once."),
        LoomFunction("playOrPause", kind: .action, access: .app, summary: "Toggles play and pause of the audio player's current round video, on the next main-queue turn."),
        LoomFunction("stop", kind: .action, access: .app, summary: "Stops the audio player on the next main-queue turn: completes its queue and cleans it up, which hides the bubble."),
    ])
}

extension LoomTelegramLibraries {
    public static let videoEditor = LoomLibrary(name: "videoEditor", summary: "The video editor of the attachment preview: the player (Media(\"videoEditor:player\"): the video with crop, paint and tools applied, click to play or pause, Space too), the edited video's flags, and its crop, paint and tools steps.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "The audio, crop, orientation, painting and entity counts, tool values and tint colors of the edit, trimmed and optional changedFromInitial, the selected and best export quality IDs, and levels in model order with numeric ID and resolution."),
        LoomFunction("mute", kind: .action, access: .app, summary: "Toggles sending as a GIF without sound; muting shows the GIF tooltip at the button and plays."),
        LoomFunction("quality", ["id"], kind: .action, access: .app, summary: "Sets the export quality from a qualities id (auto clears it)."),
        LoomFunction("crop", kind: .action, access: .app, summary: "Pauses and opens the crop step on the current frame."),
        LoomFunction("paint", kind: .action, access: .app, summary: "Pauses and opens the drawing canvas on the current frame."),
        LoomFunction("tools", kind: .action, access: .app, summary: "Pauses and opens the adjustments step on the current frame."),
        LoomFunction("finish", kind: .action, access: .app, summary: "Pauses and hands the result to the caller: the original video when nothing is edited, else a progressively exported copy. Close with ui.done() after it."),
        LoomFunction("cancelled", kind: .action, access: .app, summary: "Pauses and reports the editor as cancelled. Close with ui.done() after it."),
    ])
}

extension LoomTelegramLibraries {
    public static let videoTrim = LoomLibrary(name: "videoTrim", summary: "The drawn video trim timeline (the prelude's TrimTimeline component): a thumbnail strip with trim handles, a playhead and seek, shared by the video editor and the story editor. The host backs each timeline id with a VideoTrimTimeline and forwards the component's trimPointer, trimSelect and trimKey events to these actions.", functions: [
        LoomFunction("state", ["id", "width", "height", "adjoining"], optional: 2, kind: .source, access: .app, summary: "Source: the timeline's drawing record for TrimTimeline (geometry, thumbnails, trim frame, playhead run); it changes on trims, seeks, play and pause, never on a playback tick. width is the timeline's width in points, height (default 48) its frame height and adjoining the [x, y, width, height] of a neighbouring track in this timeline's coordinates that the playhead also spans; the host sets them on the timeline and the source restarts when they change."),
        LoomFunction("pointer", ["id", "phase", "value"], kind: .action, access: .app, summary: "A pointer event on the timeline: phase press and release carry x in the timeline, drag carries the translation since the press."),
        LoomFunction("key", ["id", "name"], kind: .action, access: .app, summary: "A key on the timeline: left and right seek by a quarter of a second, return and space select a collapsed track."),
        LoomFunction("select", ["id"], kind: .action, access: .app, summary: "Selects a collapsed track (its VoiceOver press)."),
    ])
}

extension LoomTelegramLibraries {
    public static let videoTools = LoomLibrary(name: "videoTools", summary: "The video editor's adjustments step: a still of the video rendered with the tool values and the shadows and highlights tint (Media(\"videoTools:preview\"), suffix :original while the original is shown; its onChange reports true while it is held and false on release), and the editor's sliders (Media(\"videoTools:slider:<id>:<min>:<max>:<value>:<enabled 0/1>\"); onChange reports [value, dragging], with dragging false once the drag ends).", functions: [
        LoomFunction("tools", access: .app, summary: "The adjustment tools in order as records with id, min and max."),
        LoomFunction("swatches", ["section"], access: .app, summary: "The tint colours of section (\"shadows\" or \"highlights\") as records with id (none or the rrggbb hex) and color (#rrggbb, clear for none), starting with none."),
        LoomFunction("valueText", ["value", "maximum"], access: .app, summary: "The tool value shown next to its title: empty for 0, else value / maximum signed with two decimals (+0.25)."),
        LoomFunction("render", ["tools", "tint", "original"], kind: .action, access: .app, summary: "Renders the still with tools (a record of tool id to value) and tint (shadowsColor, shadowsIntensity, highlightsColor, highlightsIntensity; colours as rrggbb or none), or unedited when original is true."),
    ])
}

extension LoomTelegramLibraries {
    public static let editImageControls = LoomLibrary(name: "editImageControls", summary: "Controls the crop and drawing tools in the photo editor's bottom toolbar.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Emits the live toolbar state: rotated, flipped, drawn and aspectSelected track the photo edits; allowsAspect and allowsCutout govern the available tools; aspects lists the crop ratio names in menu order and doneTitle is the optional custom Save label."),
        LoomFunction("save", kind: .action, access: .app, summary: "Asks the photo editor to export its current edits and crop."),
        LoomFunction("rotate", kind: .action, access: .app, summary: "Turns the photo and its crop clockwise by 90 degrees."),
        LoomFunction("flip", kind: .action, access: .app, summary: "Mirrors the photo and its crop horizontally."),
        LoomFunction("draw", kind: .action, access: .app, summary: "Opens the drawing canvas with the photo editor's current strokes and overlays."),
        LoomFunction("setAspect", ["index"], kind: .action, access: .app, summary: "Locks the photo's crop to the menu ratio at the given zero-based index, or clears the lock when index is nil."),
        LoomFunction("cutout", kind: .action, access: .app, summary: "Opens the object cutout editor for the currently cropped photo when available."),
    ])
}

extension LoomTelegramLibraries {
    public static let videoAvatar = LoomLibrary(name: "videoAvatar", summary: "Edits a local video for use as a profile photo. The editor previews a cropped clip and gives the caller the exported video and its cover image.", functions: [
        LoomFunction("position", kind: .source, access: .app, summary: "The playhead as a fraction of the original video's duration, updated while the preview plays or seeks."),
        LoomFunction("filmstrip", kind: .source, access: .app, summary: "The revision and number of thumbnails available for the timeline. Thumbnails arrive progressively and use the current crop."),
        LoomFunction("playback", ["start", "end", "position", "playing"], kind: .action, access: .app, summary: "Seeks to position within the start and end trim bounds. All three are fractions of the original duration. Playing loops within those bounds, otherwise the preview remains paused on the frame."),
        LoomFunction("thumbnails", ["crop", "size", "count"], kind: .action, access: .app, summary: "Generates count timeline images across the video using the square crop in the preview's coordinates. Crop has x, y and side in points. Size has the displayed video's width and height in points."),
        LoomFunction("preview", ["request", "frame", "crop", "size", "start", "end", "animated"], kind: .action, access: .app, summary: "Makes the cropped still and its 30-point version for the chosen frame, cancelling the previous request. Frame, start and end are fractions of video duration. Pass nil for frame to clear it. Replies to previewReady(request, animated) on success and previewDone(request, success) on failure or immediate completion. The document schedules animated completion."),
        LoomFunction("export", ["request", "crop", "size", "start", "end", "frame"], kind: .action, access: .app, summary: "Prepares the export with the current crop, trim bounds and optional cover-frame fraction. When the caller approves its existing photo confirmation, or immediately if it requires none, replies to exportApproved(request). Finishing with that request hands the export signal to the caller."),
        LoomFunction("stop", kind: .action, access: .app, summary: "Pauses the preview and cancels outstanding timeline and cover-image generation when the editor leaves its window."),
    ])
}

extension LoomTelegramLibraries {
    public static let locationPicker = LoomLibrary(name: "locationPicker", summary: "The location picker modal (send a location to a chat, pick one for a poll or a business, or place a location sticker on a story). The interactive map is Media(\"locationPicker:<mode>:<height>\"): mode is normal or expanded (the map moves up so only a 50 pt strip around its centre shows), height is the modal height the map spans; the document draws the pin (centred on the map's centre, 70 pt tall, its dot at the centre), the close button and the locate button above it. Its onChange reports records with an event field: user (latitude, longitude, accuracy in metres: the user's location updated), drag (the first left-mouse drag of a press anywhere in the window, which legacy took as the user moving the map), will (the region starts changing), did (latitude, longitude under the pin: the region stopped changing), denied (latitude, longitude under the pin; request: true when the location permission request failed, false when the map could not locate the user), collapse (latitude, longitude under the pin: a click or scroll on the map strip while expanded); the close and locate buttons are drawn by the document, which raises the close and locate events itself.", functions: [
        LoomFunction("venues", ["location", "query", "ready"], kind: .source, access: .app, summary: "Source: nearby places from the @foursquare inline bot around location (a record latitude, longitude, or nil) matching query. Emits loading, the query of this answer and its items in bot order. Each item carries its id and reference (internal or external). External references also carry color and optional title, address and icon. Map messages carry message = mapLocation. While ready is false emits loading with no items. Answers are cached per query for this screen (per coordinate and query when the picker was opened for a story); a new non-empty query without a cached answer waits 0.2 s before asking, and until then the previous answer stays on screen."),
        LoomFunction("storyChoices", ["location"], kind: .source, access: .app, summary: "Source: the story location choices for location (a record latitude, longitude, or nil): {exact, city}, each nil or a record with id, latitude, longitude and optional placemark (street, city and country). exact is the point itself (titled by its street and city once reverse geocoding answers), city is the centre of its city when that is within 1000 km."),
        LoomFunction("address", ["location"], kind: .source, access: .app, summary: "Reverse geocodes a coordinate. Emits nil immediately, then the placemark's optional street, city and country when available."),
        LoomFunction("height", kind: .source, access: .app, summary: "Source: the picker modal's height, the window content height minus 70 capped at 500, updated (and the modal resized) when the window resizes."),
        LoomFunction("distance", ["meters"], access: .app, summary: "A distance in metres in words in the app language, as MKDistanceFormatter's full style writes it: 65 is \"65 meters\" in English."),
        LoomFunction("focus", ["target"], kind: .action, access: .app, summary: "Centres the map: \"user\" on the user's location (not animated the first time), or a record latitude, longitude, animated; both zoom to a 0.005 degree span. Waits until the map is laid out."),
        LoomFunction("confirm", ["event", "venue"], kind: .action, access: .app, summary: "Asks the chat's send confirmation (the paid-message prompt when the chat charges Stars; nothing otherwise) and replies on event(venue) when the user confirms."),
        LoomFunction("storyVenue", ["event", "location", "venue"], kind: .action, access: .app, summary: "Prepares the story location sticker for location (a record latitude, longitude) or the place id venue from venues: reverse geocodes it (2 s at most), keeps the sticker's place, title and country code for the screen's result, and replies on event()."),
    ])
}

extension LoomTelegramLibraries {
    public static let lockdownConfirm = LoomLibrary(name: "lockdownConfirm", summary: "The Lockdown Mode slide-to-confirm sheet. Media(\"lockdownConfirm:slider\") is the slide-to-confirm control (drag, horizontal trackpad scroll, or the arrow keys and Return when focused; particles while it moves); its onChange fires once when the thumb reaches the end and its confirmation animation finishes. Media(\"lockdownConfirm:warning\") is the warning animation, played once (one still frame with Reduce Motion).", functions: [
        LoomFunction("dissolve", ["event"], kind: .action, access: .app, summary: "Dissolves the whole sheet into dust spreading from the slider's thumb while its backdrop fades out, then replies to event. Replies at once when the sheet isn't on screen."),
        LoomFunction("press", kind: .action, access: .app, summary: "Presses the slide-to-confirm control as Return does: confirms only when it is already at the end (after the arrow keys moved it there), otherwise does nothing."),
    ])
}

extension LoomTelegramLibraries {
    public static let newsSearch = LoomLibrary(name: "newsSearch", summary: "Searches Telegram News posts in the open News search panel and lists the found posts; the actions of a found post are the newsList ones.", functions: [
        LoomFunction("rows", ["session"], kind: .source, access: .app, summary: "Source: the presented search post rows while session is not 0 (the host's search session; 0 while the panel is closed, which frees the search feed), in order, as records with key (an int that stays the same while its post stays in the results, unique across the feeds) and kind: \"post\" rows are the record of newsList.rows; every row has id news_row_<key> inside the panel's List."),
        LoomFunction("avatars", ["session"], kind: .source, access: .app, summary: "Source: the pinned channel avatars of expanded result runs while session is not 0, as the records of newsList.avatars."),
        LoomFunction("results", ["request", "limit", "delay"], kind: .source, access: .app, summary: "Searches Telegram News after delay seconds for request.query, asking for at most limit posts. A nil request is idle. Replacing the request cancels the previous search. Emits {attempt, version, status}, echoing request.attempt and identifying the response by version. Status is posts, empty or failed. Updates when the returned messages or channels change."),
        LoomFunction("present", ["version"], kind: .action, access: .app, summary: "Presents the posts for the latest response with this version as the rows source. A nil version, failed response or empty response clears the rows. When the posts are from a different query, scrolls the list to the top."),
        LoomFunction("layout", ["mode", "rowModes", "expandedText", "scope"], kind: .action, access: .app, summary: "Updates the search post rows. Mode is 0 for compact or 1 for expanded. Row modes override the default by post identity. Expanded text is the list of identities whose full text is visible. Scope identifies the News search surface's display settings."),
        LoomFunction("track", ["active", "activity"], kind: .action, access: .app, summary: "Enables or suspends read tracking for the search rows and marks user activity when requested. Reports visible search post and album metrics only while the window is active and visible."),
    ])
}

extension LoomTelegramLibraries {
    public static let qrStudio = LoomLibrary(name: "qrStudio", summary: "Interactive QR code studio modal for the account or a channel: customizes color, emoji and collectible gift backdrops, manages paid-message fee waivers and temporary expiring contact links, and exports or shares the QR card.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: watches the open QR studio session and emits a record with ready, canEdit, temporary, username, baseColor, isLight, glassTint, glassIsDark, panelIsDark, panelTint, panelText, panelSecondary, panelAccent, panelPillColor, toastTint, cardHeight, cardRestY, cardOpenY, cardOpenScale, pillRestY, pillOpenY, sheetHeight, emojiPickerKey, cardAccessibility, cardBounce (counts card bounces), cardAnimates (whether this update animates the card shadow and username fades), usernameSmooth (font smoothing on 1x displays), usernameSpans (host text spans of the card username), usernameX, usernameY, usernameW, usernameH (its position and size in the card), usernameSlot (alternates when the username text changes), fillColors (hex colours of the card gradient fill, empty without one), fillKey (identity of the fill colours), hasPaidPrice, paidPrice, codeRemoveFee, codeExpires, colorsTitle, giftsTitle, themeRows (rows of 6 theme swatch records), paletteRows (rows of 6 backdrop swatch records), giftsLoaded, giftCount, giftRows (rows of 3 collectible gift tile records) and toast (nil or a record with id, icon, text, actionTitle and action)."),
        LoomFunction("pill", kind: .source, access: .app, summary: "Source: watches the paid-message code pill and emits a record with width, kind (0 paid fee, 1 free permanent code, 2 free expiring code), slashed, isLight, glyphColor, dotColor, star (SVG path of the star glyph in a 12 by 12 box), starX, starY, title and detail (host text spans), titleX, titleY, titleW, titleH, detailX, detailY, detailW, detailH, dotX, dotY (positions in points inside the pill), accessibility, bump (counts pour bumps), fade (seconds of the label cross-fade) and smooth (font smoothing on 1x displays). The expiring code's remaining time re-emits it once a second."),
        LoomFunction("setSheet", ["open", "tab"], kind: .action, access: .app, summary: "Updates whether the customization sheet is open and which tab (\"color\", \"emoji\", \"gift\", or \"\") is active; schedules the delayed backdrop kind switch when opening or switching tabs and cancels any pending switch when closed."),
        LoomFunction("selectPalette", ["id"], kind: .action, access: .app, summary: "Selects the color or backdrop palette identified by id (\"b:<id>\" for a share-theme backdrop or \"c:<id>\" for a profile color), marks the look modified, switches to the color kind and schedules saving settings."),
        LoomFunction("selectTheme", ["id"], kind: .action, access: .app, summary: "Selects the chat theme identified by its emoticon id, marks the look modified, switches to the color kind and schedules saving settings."),
        LoomFunction("selectGift", ["id"], kind: .action, access: .app, summary: "Selects the collectible gift identified by its decimal Int64 id string, marks the look modified, switches to the gift kind and schedules saving settings."),
        LoomFunction("loadMoreGifts", kind: .action, access: .app, summary: "Requests the next page of unique collectible gifts for the peer from the server."),
        LoomFunction("codeAction", ["action", "fromPill"], kind: .action, access: .app, summary: "Performs a paid-message fee code action (\"expire\", \"permanent\", \"renew\" or \"restore\"), constraining \"permanent\" to \"expire\" for temporary contact codes, updating pill pour/shatter animations (pour bump when fromPill is true), showing the corresponding toast and issuing or revoking the server no-paid-messages token."),
        LoomFunction("shareImage", kind: .action, access: .app, summary: "Renders the QR card on its current backdrop as a JPEG and opens Telegram's share modal with the image and current link, or shows an error toast if rendering fails."),
        LoomFunction("copyLink", kind: .action, access: .app, summary: "Copies the current QR link (including any active fee-waiver or temporary contact token) to the clipboard and shows the Link Copied toast. Does nothing when the link is empty."),
        LoomFunction("saveImage", kind: .action, access: .app, summary: "Renders the QR card at 360x640@3x story resolution and opens the macOS save panel to save it as a JPEG, showing an error toast on failure."),
        LoomFunction("copyImage", kind: .action, access: .app, summary: "Renders the QR card at 360x640@3x story resolution, writes it to the general pasteboard and shows the Image Copied toast, or an error toast on failure."),
        LoomFunction("openPremium", kind: .action, access: .app, summary: "Opens Telegram Premium onboarding when the user taps Subscribe on the custom-emoji Premium notice."),
        LoomFunction("openGiftShop", kind: .action, access: .app, summary: "Opens the collectible gifts shop when the user taps Browse Gifts in the empty Gifts tab."),
        LoomFunction("dismissToast", kind: .action, access: .app, summary: "Dismisses the currently displayed in-studio toast banner immediately."),
        LoomFunction("pan", ["dx", "dy", "ended"], kind: .action, access: .app, summary: "Drives the interactive background stage pan, velocity glide and elastic stretch physics from pointer drags on the stage or QR card."),
        LoomFunction("flush", kind: .action, access: .app, summary: "Pushes any modified share theme to the server if it differs from the last synced server theme and flushes any pending local look settings save."),
    ])
}

extension LoomTelegramLibraries {
    public static let richTextEditor = LoomLibrary(name: "richTextEditor", summary: "The rich-text message editor and its LaTeX formula and button property sheet modals. Per-screen capabilities bound to the open editor session. App-shipped screens only.", functions: [
        LoomFunction("status", kind: .source, access: .app, summary: "Source (rich-text editor modal only): watches the open editor's layout height and premium-formatting state. Emits a record with contentHeight (integer points, 0 until laid out) and needsPremium (true when the current content would send as a rich message and the account lacks Telegram Premium in a non-secret chat)."),
        LoomFunction("toastReserve", ["width", "editing"], access: .app, summary: "Returns the integer vertical points to reserve above the rich-text editor canvas when the non-premium formatting toast is visible at modal width width (editing selects the edit vs send wording)."),
        LoomFunction("prepareSend", ["event"], kind: .action, access: .app, summary: "Snapshots the current rich-text editor draft for a direct send and runs `on <event>(snapshotId, kind)`: kind is \"empty\", \"delete\", \"secretEmpty\", \"secretFallback\", \"needsPremium\" or \"direct\", and snapshotId identifies the snapshot to pass to richTextEditor.commitSend (0 when no commit is possible)."),
        LoomFunction("showSendMenu", ["event", "id"], kind: .action, access: .app, summary: "Shows the chat's send options context menu anchored to element id (silent send, schedule). If the user picks an option while the editor content is still unchanged, snapshots the draft with those options and runs `on <event>(snapshotId, kind)` with the same arguments as richTextEditor.prepareSend."),
        LoomFunction("commitSend", ["snapshotId", "mode"], kind: .action, access: .app, summary: "Delivers a snapshot created by richTextEditor.prepareSend or richTextEditor.showSendMenu and closes the editor modal without morph animation. mode is \"direct\", \"secretFallback\" (sends the plain formatted fallback if content is unchanged) or \"stripFormatting\" (sends the plain-text preview without rich formatting)."),
        LoomFunction("deleteMessage", kind: .action, access: .app, summary: "Closes the rich-text editor modal without morph animation and triggers deletion of the message being edited after the user cleared all content and pressed Send."),
        LoomFunction("cancel", ["discard"], kind: .action, access: .app, summary: "Closes the rich-text editor modal without sending and returns the current draft to the chat composer. When discard is true, discards the draft instead of returning rich formatting."),
        LoomFunction("handleClose", ["event"], kind: .action, access: .app, summary: "Handles a modal close request (Escape or clicking outside) in the rich-text editor. If an active input-method composition consumed the Escape key, keeps the editor open and does nothing; otherwise runs `on <event>()`."),
        LoomFunction("handleReturn", kind: .action, access: .app, summary: "Forwards the current Return key event to the rich-text editor canvas so Return and Shift-Return insert paragraphs or exit tables instead of being consumed by modal chrome."),
        LoomFunction("showMenu", ["kind"], kind: .action, access: .app, summary: "Shows one of the rich-text editor's toolbar menus anchored to the button whose element id equals kind: \"format\", \"list\", \"quote\", \"table\" or \"attach\"."),
        LoomFunction("openLink", kind: .action, access: .app, summary: "Opens the link editor modal for the rich-text editor's current selection (ignored during a structural table selection)."),
        LoomFunction("openEmoji", ["id"], kind: .action, access: .app, summary: "Opens Telegram's emoji picker popover anchored to element id and inserts the chosen standard or custom emoji at the rich-text editor caret."),
        LoomFunction("openAI", kind: .action, access: .app, summary: "Opens the AI transform modal for the current selection in the rich-text editor, or the free-form AI compose modal when there is no selection."),
        LoomFunction("openPremium", kind: .action, access: .app, summary: "Opens Telegram Premium onboarding attributed to the rich-text formatting feature in the current editor's analytics context."),
        LoomFunction("formulaPreview", ["latex", "maxWidth"], access: .app, summary: "Measures a LaTeX expression for the formula modal at maxWidth points. Returns a record with image (the theme image key to show, or \"\" when rendering failed), width and height (fitted display points), and status (\"ok\", \"empty\" or \"invalid\"). Empty input renders a faint E=mc^2 ghost preview."),
        LoomFunction("buttonProfileName", ["peerId"], kind: .source, access: .app, summary: "Source (button editor modal only): resolves the display name of the Telegram user identified by decimal peerId string, or emits \"\" when peerId is empty or not a valid user id."),
        LoomFunction("pickButtonUser", ["event", "version"], kind: .action, access: .app, summary: "Opens the user picker for a User Profile button in the button editor modal. When a user is chosen, runs `on <event>(version, peerId, name)` with the echoed version, decimal peer id string and display name."),
        LoomFunction("cancelButtonUserPick", kind: .action, access: .app, summary: "Clears text-field focus and cancels any in-flight user picker or peer-name lookup in the button editor modal after switching button actions."),
        LoomFunction("validateButtonURL", ["url"], access: .app, summary: "Validates that url is a single complete external or Telegram-internal link for a rich-text button. Returns the normalized URL string when valid, or nil otherwise."),
    ])
}

extension LoomTelegramLibraries {
    public static let loginWidget = LoomLibrary(name: "loginWidget", summary: "Authorizes the website login or app login request that opened this modal, using a Telegram account selected by the user.", sensitive: .signIn, functions: [
        LoomFunction("accounts", kind: .source, access: .app, summary: "Returns the available Telegram accounts once, as {preferred, items}. Preferred is the account ID suggested by the request, falling back to the presenting account. Each item has a string id, name and avatar image key."),
        LoomFunction("emoji", ["codes"], kind: .source, access: .app, summary: "Looks up animated emoji matching the offered verification codes. Returns a record keyed by code. Each animation gives its media name, width, height, x and y offsets, and the width and height of its text box."),
        LoomFunction("chooseAccount", ["event", "selected"], kind: .action, access: .app, summary: "Opens the Telegram account menu with avatars and marks the selected account. Replies to on event(accountId) when the user picks an account."),
        LoomFunction("phoneConsent", ["event", "accountId", "name"], kind: .action, access: .app, summary: "Shows the selected account's formatted phone number and asks whether to share it with the named site or app. Replies to on event(choice) with true on Allow, false on Deny, or nil on dismissal without a choice."),
        LoomFunction("permissionSpans", ["bot", "template"], access: .app, summary: "Styles the localized Allow messages footer, inserting the bot name as literal text at permissionBotMarker."),
        LoomFunction("operation", ["event", "request"], kind: .source, access: .app, summary: "Idle for a nil request. Otherwise runs a login operation for request.account (a string account ID) and replies to on event(id, status, payload), using request.id to identify the attempt. Refresh returns ready with updated site, permissions and codes. Verify checks request.code and returns verified or failed. Accept sends request.write, request.phone and optional request.code with cancellable progress, then returns accepted with an optional redirect URL, failed, or cancelled. Replacing the request or closing the screen cancels pending work."),
        LoomFunction("decline", ["accountId"], kind: .action, access: .app, summary: "Tells Telegram that the selected account declined this URL login. Message-button login requests do not have a URL to decline."),
        LoomFunction("track", ["choosingCode"], kind: .action, access: .app, summary: "Updates website-login screen analytics when entering or leaving the verification-code selection step."),
    ])
}

extension LoomTelegramLibraries {
    public static let previewSender = LoomLibrary(name: "previewSender", summary: "Attachment preview and caption composer modal bound to the files or app file and target chat that opened it.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: live composer state for the open preview sender. Publishes ready (false until initial options and media prepare), isAppFile, mode (\"media\", \"file\" or \"archive\"), isCollage, isSpoiler, sort (\"down\" or \"up\"), payAmount (integer Stars or nil), canMedia, canCollage, canSpoiler, totalCount, mediaCount, canHaveCaption, hasPeer, isSecretChat, isChannel, canMakePaid, isSingleVideo, hasVideoCover, sendLargePhotos, isPreparing, isRenderingEdit, canCancelRender, pendingRenderSend, captionLength, captionDirty, captionPlaceholder (localization key), composerHeight (points, 40...180), isPremium, captionLimit, paidMessageStars, paidMessageStarsText, effectId (custom emoji file id string or \"\"), sendMode (\"normal\", \"scheduled\" or \"disabled\"), slowModeLocked, slowModeActive, totalBoostNeed, canSendSilent, isSelfChat, canScheduleWhenOnline, canUseSendMenu, canScheduleInMenu, hasMessageEffectsPanel, rows (list of records id, key, height, isArchive) and empty (true after the last attachment is removed)."),
        LoomFunction("setMode", ["mode"], kind: .action, access: .app, summary: "Switches attachment sending mode to \"media\" (compressed), \"file\" (uncompressed) or \"archive\" (ZIP archive), recomputing collage and spoiler eligibility, scrolling to the top and recording the analytics step."),
        LoomFunction("setCollage", ["grouped"], kind: .action, access: .app, summary: "Enables or disables grouped album collage mode, saves the choice in FastSettings and records the analytics step."),
        LoomFunction("toggleSpoiler", kind: .action, access: .app, summary: "Toggles hiding the attached media behind a spoiler and records the analytics step."),
        LoomFunction("toggleSort", kind: .action, access: .app, summary: "Toggles whether the caption appears above (\"up\") or below (\"down\") the media."),
        LoomFunction("togglePaid", kind: .action, access: .app, summary: "Opens the paid media price modal when unpaid, or clears the current Stars price and records the analytics step."),
        LoomFunction("toggleLargePhotos", kind: .action, access: .app, summary: "Toggles FastSettings.sendLargePhotos between high and standard photo compression quality and updates previewSender.state."),
        LoomFunction("editVideoCover", kind: .action, access: .app, summary: "Opens the image picker and crop editor to upload or replace the custom video cover for a single video attachment."),
        LoomFunction("removeVideoCover", kind: .action, access: .app, summary: "Removes the custom video cover from the single video attachment and records the analytics step."),
        LoomFunction("openPrimaryEditor", kind: .action, access: .app, summary: "Opens the photo or video editor for the first attachment when it is editable."),
        LoomFunction("reorder", ["from", "to"], kind: .action, access: .app, summary: "Moves the attachment at zero-based index from to index to in the preview list and records the reorder analytics step."),
        LoomFunction("showEmoji", ["anchor"], kind: .action, access: .app, summary: "Opens the emoji and custom emoji picker popover anchored to element id anchor, inserting picked emoji into the caption editor."),
        LoomFunction("cancelRender", kind: .action, access: .app, summary: "Cancels an in-progress animated sticker image edit render, clears any queued send and returns to editing."),
        LoomFunction("openSendMenu", ["event", "anchor", "fromEffect"], kind: .action, access: .app, summary: "Opens the native send options menu anchored to element id anchor with the message effects reaction strip for 1-on-1 user chats, or the effect removal menu when fromEffect is true. Picking a send option runs `on <event>(choice)` with \"silent\", \"schedule\", \"online\" or \"spoiler\"."),
        LoomFunction("prepareSend", ["event"], kind: .action, access: .app, summary: "First step of every send: checks that the preview still belongs to the chat that opened it, queues the send while an edit is rendering or attachments change, and runs any pre-send AI caption rewrite with glow. Replies `on <event>(status, detail)` with \"ready\" (validate and call previewSender.send), \"resend\" (a queued render or caption rewrite finished: call prepareSend again with the same arguments) or \"sourceInvalid\"."),
        LoomFunction("send", ["event", "silent", "schedule", "spoiler", "via"], kind: .action, access: .app, summary: "Commits a send that passed prepareSend and the screen's checks: opens the schedule date picker when schedule is \"pick\" or schedules when online for \"online\", checks slow mode, archive readiness and peer media permissions (shaking offending rows or caption), confirms paid-message Stars when required, launches the send flight animation and enqueues the messages. Replies `on <event>(status, detail)` with status \"sent\", \"permissionError\" (detail is the notice text), \"boostNeeded\" (detail is the required boost count), \"sourceInvalid\" or \"blocked\"."),
        LoomFunction("returnKey", ["event"], kind: .action, access: .app, summary: "Handles Return pressed outside the caption: when the Send-with setting accepts the key (Return or Cmd+Return), the preview is ready and no text is being composed, replies `on <event>(via)` with \"cmdEnter\" or \"enter\"."),
        LoomFunction("closeSent", kind: .action, access: .app, summary: "Closes the preview after a successful send without morphing back to the attach button."),
        LoomFunction("confirmDiscard", ["event"], kind: .action, access: .app, summary: "Asks whether to discard the edited caption, recording the openConfirmation step. Discard runs `on <event>()`; Cancel records cancelConfirmation."),
        LoomFunction("shakeCaption", ["selectAll"], kind: .action, access: .app, summary: "Shakes the native caption editor, selecting all text first when selectAll is true."),
        LoomFunction("slowModeTooltip", ["anchor", "text"], kind: .action, access: .app, summary: "Shows a Telegram tooltip with text anchored to element id anchor when slow mode disallows attaching a comment to multiple separate messages."),
        LoomFunction("openCaptionLimitPremium", ["length"], kind: .action, access: .app, summary: "Opens Telegram's Premium caption length limit sheet for a caption of UTF-16 length length using this preview's analytics context."),
        LoomFunction("boostToUnrestrict", kind: .action, access: .app, summary: "Triggers the group boost-to-unrestrict flow after the user confirms the boost prompt."),
        LoomFunction("trackStep", ["step"], kind: .action, access: .app, summary: "Records a media journey analytics step (such as \"openConfirmation\") or submission-blocked reason (\"blocked:preparation\", \"blocked:captionLimit\", \"blocked:slowMode\")."),
        LoomFunction("prepareClose", kind: .action, access: .app, summary: "Finalizes teardown before closing without sending: closes pending actions, discards or cancels unsent media journey analytics and restores any saved chat draft."),
    ])
}

extension LoomTelegramLibraries {
    public static let starTransaction = LoomLibrary(name: "starTransaction", summary: "Details and actions for a Telegram Stars or TON transaction or Star Gift modal, bound to the transaction that opened it. App-shipped screens only.", functions: [
        LoomFunction("details", kind: .source, access: .app, summary: "Watches the transaction, purpose, gift, associated peers and appearance. Includes platform-formatted dates and currency amounts."),
        LoomFunction("layoutTable", ["rows"], access: .app, summary: "Shapes the supplied transaction rows, registers hosted text and returns their measured layouts."),
        LoomFunction("descriptionText", ["markdown", "peerName", "mode", "suffix"], access: .app, summary: "Shapes transaction Markdown with literal peer names and returns the spans and spoken text."),
        LoomFunction("groupedNumber", ["amount"], access: .app, summary: "Formats an integer with the application’s current decimal grouping."),
        LoomFunction("speechPart", ["text"], access: .app, summary: "Trims Foundation's horizontal whitespace set from a spoken header fragment, preserving line breaks."),
        LoomFunction("convertQuote", access: .app, summary: "Returns the current server time, conversion deadline, localized cutoff date, peer title and Stars amount for a convertible gift."),
        LoomFunction("copy", ["text"], kind: .action, access: .user, summary: "Copies the given transaction identifier or collectible gift link text to the Mac clipboard."),
        LoomFunction("openLink", ["url"], kind: .action, access: .app, summary: "Opens a Telegram or external link from the transaction modal; when the link resolves to a message, fetches it behind modal progress, opens the chat at that message and closes modals, or shows a not-found notice."),
        LoomFunction("previewMedia", kind: .action, access: .app, summary: "Opens the paid media gallery viewer for the media attached to this transaction, anchored to the preview artwork."),
        LoomFunction("openApps", kind: .action, access: .app, summary: "Opens the recommended Telegram Mini Apps examples modal over the current window."),
        LoomFunction("openStars", kind: .action, access: .app, summary: "Opens the Telegram Stars info and use promo modal over the current window."),
        LoomFunction("convertToStars", kind: .action, access: .app, sensitive: .money, summary: "Rechecks the gift conversion deadline and eligibility, submits conversion when valid, then emits convertedToStars so the modal can close."),
        LoomFunction("openGiftMenu", kind: .action, access: .app, summary: "Shows the current generic gift menu, sharing profile collection and visibility actions when opened from a profile."),
        LoomFunction("toggleProfileVisibility", kind: .action, access: .app, summary: "Toggles whether the Star Gift referenced by this modal is shown on or hidden from the recipient's profile."),
        LoomFunction("sendGift", ["peerId"], kind: .action, access: .app, summary: "Opens the send-gift modal for the numeric peerId string."),
        LoomFunction("openAffiliate", kind: .action, access: .app, summary: "Opens the affiliate program screen for the peer whose Stars transaction opened this modal."),
        LoomFunction("upgrade", ["event"], kind: .action, access: .app, summary: "Loads the Star Gift upgrade preview behind modal progress, runs `on <event>()` so the modal closes, and opens the unique gift upgrade flow when preview attributes are returned."),
        LoomFunction("giftUpgrade", ["event", "hash"], kind: .action, access: .app, summary: "Loads the prepaid gift upgrade preview for hash behind modal progress, runs `on <event>()` so the modal closes, and opens the prepaid upgrade flow when preview attributes are returned."),
        LoomFunction("transferUnique", ["event"], kind: .action, access: .app, summary: "Opens the unique collectible gift transfer sheet, checks balance or opens Stars purchase if needed, starts the transfer, and runs `on <event>()` when the transfer is submitted."),
        LoomFunction("shareNft", kind: .action, access: .app, summary: "Opens the Telegram share sheet for the unique collectible gift's link."),
        LoomFunction("changeFee", kind: .action, access: .app, summary: "Loads the account's messages privacy settings and opens the paid messages fee settings screen."),
        LoomFunction("deleteGift", kind: .action, access: .app, summary: "Deletes the Star Gift referenced by this modal from the account or channel profile."),
        LoomFunction("openAuthorMenu", ["event"], kind: .action, access: .app, summary: "Fetches the gift issuer peer and bio and shows Telegram's author info context menu; choosing an item runs `on <event>(peerId)` with the peer id string."),
    ])
}

extension LoomTelegramLibraries {
    public static let gifting = LoomLibrary(name: "gifting", summary: "The catalog of Premium, Stars gifts and owned collectibles for the recipient of this gifting screen.", functions: [
        LoomFunction("catalog", kind: .source, access: .app, summary: "Source: recipient name and avatar, birthday eligibility, gift restrictions and the sender's Stars balance, with lists of Premium products, Stars gifts and owned collectibles. Each item contains GiftCard display data and a catalog-local key; Stars gifts also describe availability, resale, auction, Premium, and per-user limits. The caller supplies the recipient."),
        LoomFunction("intro", ["markdown", "name"], access: .app, summary: "Returns the formatted catalog introduction. Pass the catalog's introMarker as the localization argument to keep the recipient name literal inside Markdown."),
        LoomFunction("checkLock", ["id"], kind: .action, access: .app, summary: "Checks whether a Stars gift in the catalog can be sent before its unlock date. Replies on lockChecked(id, status), with status available, locked, or failed."),
        LoomFunction("lookupAuction", ["id"], kind: .action, access: .app, summary: "Loads the auction for the selected gift. Replies on auctionLoaded(id, status, fromName), where status is missing, inactive, active, or changeRecipient when an active bid is for another recipient. FromName names that recipient."),
        LoomFunction("continueAuction", ["id"], kind: .action, access: .app, summary: "Continues a loaded auction purchase after the recipient change is confirmed or the user proceeds from auction preview. Opens the gift preview, or loads attributes and opens the self-auction customization when the gift supports upgrades."),
        LoomFunction("open", ["destination", "id"], kind: .action, access: .app, summary: "Opens a destination for a catalog item: premiumGift, preview, limitedPremium, marketplace, unavailable, auctionBid, auctionPreview, or topUp. The id is the item's catalog key. Destination locked shows the server's attributed explanation after a locked reply to checkLock. Destination stars opens the Stars explanation without an item."),
        LoomFunction("transfer", ["id"], kind: .action, access: .app, sensitive: .money, summary: "Transfers the selected owned collectible to this screen's recipient. Call after confirmation. Presents the outcome over the account window after the catalog closes."),
        LoomFunction("confirmTransfer", ["event", "id", "text", "button"], kind: .action, access: .app, summary: "Asks to confirm the transfer of the owned collectible id to this screen's recipient: the gift and recipient header, text, a button named button and the gift's attributes. Runs `on <event>()` when the user agrees."),
        LoomFunction("confirmRecipient", ["event", "id", "title", "text", "button"], kind: .action, access: .app, summary: "Asks to confirm moving the auction bid of gift id from the recipient named by auctionLoaded to this screen's recipient, with both avatars in the header. Runs `on <event>()` when the user agrees."),
    ])
}

extension LoomTelegramLibraries {
    public static let imageCanvas = LoomLibrary(name: "imageCanvas", summary: "Interactive image and story drawing canvas editor: brushes, colors, text overlays, shapes, stickers, undo history, color picker, eyedropper and export.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: publishes the live editor state as a record containing tool (pen, arrow, marker, neon, blur or eraser), tools (ordered list of tool records with id, color, darkColor, size, hasBand, hasTip, tipAbove and labelKey), mode (drawing, sticker or text), canUndo, canRedo, canClear, hasChanges, isEditingText, hasSelectedEntity, isExporting, stickersAvailable, centerKind (none, shape, bubble, vector, sticker or zoom), drawType (fill or stroke), vectorType (oneSidedArrow, twoSidedArrow or line), currentColor (#RRGGBB), currentColorAlpha (0 to 1), currentColorIsPreset, currentColorKey (the accessibility hue key), hasSizeSlider, sizeSliderValue (0 to 1), sizePreviewDiameter (0 when hidden), selectedText (nil or record with style, alignment, fontTitle and fontId), colorPickerOpen, eyedropperOpen, weatherLoading, embeddedInStory, viewportWidth, viewportHeight, storyCanvasX, storyCanvasY, storyCanvasWidth and storyCanvasHeight."),
        LoomFunction("didAppear", kind: .action, access: .app, summary: "Runs the editor's initial-tool setup once the screen appears, such as opening text editing, stickers, story links or a story preview hit-test."),
        LoomFunction("selectTool", ["tool"], kind: .action, access: .app, summary: "Switches the active drawing tool to pen, arrow, marker, neon, blur or eraser, committing open text edits, closing the sticker picker, clearing entity selection and saving tool preferences."),
        LoomFunction("updateSize", ["value", "final"], kind: .action, access: .app, summary: "Updates the brush size or selected entity stroke or font size to value in 0 to 1. Pushes a single undo entry across a continuous entity gesture and saves preferences when final is true."),
        LoomFunction("previewSize", ["value"], kind: .action, access: .app, summary: "Shows the brush-diameter preview circle for normalized size value in 0 to 1 when no entity is selected, or hides it when value is nil."),
        LoomFunction("selectColor", ["hex", "final"], kind: .action, access: .app, summary: "Applies the RGB or RGBA hex color string to the selected colorable entity or to the active drawing tool (switching blur or eraser to pen), saving preferences when final is true."),
        LoomFunction("showColorPicker", kind: .action, access: .app, summary: "Opens the full color picker overlay initialized to the current drawing or entity color."),
        LoomFunction("hideColorPicker", kind: .action, access: .app, summary: "Closes the color picker overlay without changing the selected color."),
        LoomFunction("hideEyedropper", kind: .action, access: .app, summary: "Closes the eyedropper overlay and restores the pointer cursor."),
        LoomFunction("showShapesMenu", ["event", "anchor"], kind: .action, access: .app, summary: "Opens the dark shape menu anchored to the element with id anchor. Choosing a shape runs on <event>(kind) with rectangle, ellipse, bubble, star or arrow."),
        LoomFunction("addShape", ["kind"], kind: .action, access: .app, summary: "Inserts a new shape entity (rectangle, ellipse, bubble, star or arrow) in the current drawing color and selects it as an undoable edit."),
        LoomFunction("showStickers", ["anchor"], kind: .action, access: .app, summary: "Commits any open text edit and opens the sticker picker popover anchored to the element with id anchor, supporting click insertion and drag-and-drop onto the canvas."),
        LoomFunction("modeDraw", kind: .action, access: .app, summary: "Closes the sticker picker, commits any open text edit and clears entity selection to enter drawing mode."),
        LoomFunction("addText", kind: .action, access: .app, summary: "Closes the sticker picker, commits any open text edit, inserts a new centered text entity and enters inline text editing."),
        LoomFunction("endTextEditing", ["commit"], kind: .action, access: .app, summary: "Ends inline text editing. When commit is true, keeps non-empty text and removes empty text; when false, restores the pre-edit snapshot."),
        LoomFunction("cycleTextStyle", kind: .action, access: .app, summary: "Cycles the selected text entity style through regular, filled and semi-transparent."),
        LoomFunction("cycleTextAlignment", kind: .action, access: .app, summary: "Cycles the selected text entity alignment through left, center and right."),
        LoomFunction("showFontsMenu", ["event", "anchor"], kind: .action, access: .app, summary: "Opens the dark font picker menu anchored to the element with id anchor. Choosing a font runs on <event>(fontId) with the integer font identifier."),
        LoomFunction("setTextFont", ["fontId"], kind: .action, access: .app, summary: "Sets the font of the selected text entity to the font identified by integer fontId."),
        LoomFunction("undo", kind: .action, access: .app, summary: "Restores the previous canvas snapshot from the undo stack and pushes the current state to redo."),
        LoomFunction("redo", kind: .action, access: .app, summary: "Restores the next canvas snapshot from the redo stack and pushes the current state to undo."),
        LoomFunction("clearAll", kind: .action, access: .app, summary: "Clears all drawn strokes and entities as one undoable edit. Confirm first with ui.confirm."),
        LoomFunction("toggleDrawType", kind: .action, access: .app, summary: "Toggles the selected shape or speech bubble between filled and stroked rendering."),
        LoomFunction("cycleVectorType", kind: .action, access: .app, summary: "Cycles the selected vector entity between one-sided arrow, two-sided arrow and plain line."),
        LoomFunction("flip", kind: .action, access: .app, summary: "Mirrors the selected sticker or reaction horizontally, or flips the tail side of a selected speech bubble."),
        LoomFunction("zoomOut", kind: .action, access: .app, summary: "Resets canvas zoom to 1x and re-centers the image."),
        LoomFunction("deselectEntity", kind: .action, access: .app, summary: "Clears the currently selected entity and closes any attached reaction picker."),
        LoomFunction("deleteSelected", kind: .action, access: .app, summary: "Deletes the currently selected entity as an undoable edit when not editing text."),
        LoomFunction("pasteImage", kind: .action, access: .app, summary: "Decodes an image from the system pasteboard in the isolated decoder and adds it as a sticker entity."),
        LoomFunction("commitDone", ["event"], kind: .action, access: .app, summary: "Commits any open text edit, saves tool preferences and runs the caller export pipeline if provided. Runs on <event>(ok) with true when the edits were delivered and the editor can close, or false if export failed."),
        LoomFunction("prepareCancel", ["event"], kind: .action, access: .app, summary: "Cancels any open text edit without committing, saves tool preferences and runs on <event>(hasChanges) indicating whether the user has unsaved edits to confirm discarding."),
        LoomFunction("finishCancel", kind: .action, access: .app, summary: "Marks the editor closed, fires the caller cancellation callback once and notifies the close handler."),
    ])
}

extension LoomTelegramLibraries {
    public static let imageCutout = LoomLibrary(name: "imageCutout", summary: "Lifts a subject from the photo supplied to the sticker editor and prepares the selected image for the caller.", functions: [
        LoomFunction("appear", kind: .action, access: .app, summary: "Warms up subject recognition, binds Cmd+Z to the screen's undo event while the editor is open, and tells the caller that the editor opened."),
        LoomFunction("lift", ["anchor", "event"], kind: .action, access: .app, summary: "Lifts the subject at the click inside the photo identified by anchor. Replies on event with a status of ready, missing or ignored and, on success, the subject rectangle in normalized image coordinates and records for the plain and outlined previews (image name, width and height)."),
        LoomFunction("discardSubject", kind: .action, access: .app, summary: "Releases the selected subject and its two prepared previews so the user can select another subject."),
        LoomFunction("prepare", ["cut", "outlined", "event"], kind: .action, access: .app, summary: "Stops pending recognition and writes a temporary sticker WebP from the selected subject, with an optional outline, or from the whole photo. Replies on event with the file URL and output dimensions, or nil on failure."),
        LoomFunction("outputPrepared", ["cut"], kind: .action, access: .app, summary: "Tells the caller that the output was prepared and whether it contains a subject cutout."),
        LoomFunction("preparationFailed", kind: .action, access: .app, summary: "Tells the caller that no sticker file could be prepared."),
        LoomFunction("showOutputMenu", ["anchor", "output", "event"], kind: .action, access: .app, summary: "Opens the calling feature's destination menu at the Done button identified by anchor. The menu retains its original actions and replies on event when the chosen destination requests that the editor close."),
        LoomFunction("cancel", kind: .action, access: .app, summary: "Stops any pending work and tells the caller that the user cancelled the editor."),
    ])
}

extension LoomTelegramLibraries {
    public static let giftPreview = LoomLibrary(name: "giftPreview", summary: "Previewing and purchasing a Telegram Star Gift or Telegram Premium gift for a recipient. Per-screen capabilities bound to the gift, recipient and caller profile context.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "The gift kind, sender and recipient identities and names, recipient restrictions, optional inventory, upgrade and resale prices, auction phase and rounds, Premium months and prices, balance, message fee and limit, and appearance."),
        LoomFunction("filterMessage", ["text", "entities"], access: .public, summary: "Collapses runs of three or more newlines into two newlines and strips leading newlines from text, keeping UTF-16 entity offsets and lengths aligned. Returns a record with text and entities."),
        LoomFunction("isEmojiFileId", ["fileId"], access: .public, summary: "Whether the original string is a valid signed 64-bit Telegram media id."),
        LoomFunction("wishPreview", ["text", "entities", "placeholder", "textColor"], access: .app, summary: "Formats and measures the Star Gift wish bubble for text and entities (or placeholder at 60 percent opacity when text is empty) using balanced gift-message measurement. Returns a record with spans for Text(spans:), textWidth, bubbleWidth and bubbleHeight."),
        LoomFunction("premiumDraftSpans", ["text", "entities", "textColor"], access: .app, summary: "Formats a nonempty Premium gift message draft and its rich entities into Text(spans:) spans tinted with textColor."),
        LoomFunction("upgradeInfoSpans", ["markdown", "peerTitle"], access: .app, summary: "Formats the localized Make Unique explanation for peerTitle with bold emphasis and a previewUpgrade link span."),
        LoomFunction("auctionDroppedSpans", ["markdown"], access: .app, summary: "Formats the localized auction drop explanation with bold counts and an auctionInfo Learn More link span including its inline chevron icon."),
        LoomFunction("balanceSpans", ["markdown"], access: .app, summary: "Formats the localized Stars balance line with an inline animated Star icon and a buyStars Get More Stars link span."),
        LoomFunction("captions", ["view", "upgrade", "limited", "remaining", "total", "ribbon"], access: .app, summary: "Shapes the supplied button and optional inventory captions with the current chat theme and provides the ribbon image with its lettering. Returns native spans and measured sizes."),
        LoomFunction("openMarketplace", kind: .action, access: .app, summary: "Opens the resale marketplace modal for this Star Gift and recipient."),
        LoomFunction("badgeShape", ["width", "tail"], access: .public, summary: "Builds the Star Gift remaining-count badge outline: a 30 pt tall capsule of the given width with a speech tail at the fractional position tail (0 to 1) below it, with the tail morphing into the nearest corner at the ends. Returns a record with d (SVG path data normalised to its bounding box), x and y (the box's offset from the badge's top-left corner), width and height for a Path(d) frame."),
        LoomFunction("previewUpgrade", kind: .action, access: .app, summary: "Fetches the gift's upgrade preview attributes behind modal progress and opens the collectible upgrade preview modal."),
        LoomFunction("showAuctionInfo", kind: .action, access: .app, summary: "Opens the auction rules modal for this auction gift."),
        LoomFunction("buyStars", ["amount"], kind: .action, access: .app, summary: "Opens the Buy Stars modal, optionally preselected for amount Stars (nil for no preset amount)."),
        LoomFunction("openAuthorMenu", ["id"], kind: .action, access: .app, summary: "Loads the releasing author's profile and bio and opens the author context menu anchored to the element with id. Selecting an item closes all modals and opens that peer's chat."),
        LoomFunction("pickEmoji", ["event", "id"], kind: .action, access: .app, summary: "Opens the emoji and custom emoji picker popover anchored to the element with id. Picking an item runs on <event>(emoji, fileId), where fileId is the custom emoji file ID as a string or nil for a standard emoji."),
        LoomFunction("openAuctionBid", ["event", "hideName", "text", "entities"], kind: .action, access: .app, summary: "Opens the auction bid modal for this gift with the anonymity choice and wish message. Replies on <event>(opened) with true when opened and false when the auction context is unavailable."),
        LoomFunction("sendStarGift", ["event", "hideName", "includeUpgrade", "count", "text", "entities"], kind: .action, access: .app, sensitive: .money, summary: "Purchases and sends count copies of this Star Gift behind modal progress. On completion plays confetti, reloads the recipient's gifts profile, opens the channel gifts profile or recipient chat, and replies on <event>(\"done\"); on failure reloads the profile and replies on <event>(\"error\"); ignores duplicate calls while a purchase is running."),
        LoomFunction("buyPremiumWithStars", ["event", "text", "entities"], kind: .action, access: .app, sensitive: .money, summary: "Purchases the Telegram Premium gift with Telegram Stars behind modal progress. On completion plays confetti, refreshes Stars balances, and replies on <event>(\"done\", \"\"); on failure replies on <event>(code, message) with an error code (invoiceNotExists, alreadyPaid, generic, paymentFailed, precheckoutFailed, starGiftOutOfStock, disallowedStarGift, starGiftUserLimit, or serverProvided with server text)."),
        LoomFunction("buyPremium", ["event", "text", "entities"], kind: .action, access: .app, sensitive: .money, summary: "Purchases the Telegram Premium gift through the App Store (when available in App Store builds) or Telegram checkout. On completion plays confetti and replies on <event>(\"done\", \"\"); on failure replies on <event>(code, \"\") with an error code (invoiceNotExists, generic, network, notAllowed, cantMakePayments, or cancelled)."),
    ])
}

extension LoomTelegramLibraries {
    public static let emojies = LoomLibrary(name: "emojies", summary: "Emoji, custom emoji, status, reaction, topic icon, background icon and message effect picker bound to the mode and interactions supplied when the screen opens.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: watches the picker's live packs, recents, reactions, statuses, collectibles, message effects, search results, categories, selection state, theme chrome and permissions. Emits a record with ready, mode, isPremium, userIsPremium, isSelfChat, ignorePremium, isTransparent, isGlass, showsGlassSurface, blackChrome, isFocusSearch, canDrag, canSendLarge, debugFocusFilter, bottomInset, searchActive, searchLoading, hasMoreSearch, categories, hasRecentTab, hasSegmentsTab, recentTabIcon, recentTabActiveIcon, segments, installedTabs, featuredTabs and sections."),
        LoomFunction("duration", ["seconds"], access: .public, summary: "Formats a status expiration duration in seconds into a localized interval string such as \"1 hour\" or \"2 days\"."),
        LoomFunction("skinVariants", ["emoji"], access: .public, summary: "Returns the list of skin-tone variants for an unmodified Unicode emoji as records with emoji and modifier (empty string for default tone), or an empty list if the emoji does not support skin tones."),
        LoomFunction("isControlClick", access: .app, summary: "Returns true when the current interaction event has the Control modifier held, enabling developer context-menu entries."),
        LoomFunction("search", ["query", "category"], kind: .action, access: .app, summary: "Updates the picker's live search query and selected category identifier (empty string for none) without restarting underlying Postbox subscriptions."),
        LoomFunction("setSearchFocused", ["focused"], kind: .action, access: .app, summary: "Notifies the host when search focus changes so transparent popovers update window key focus and search command indicators."),
        LoomFunction("sendUnicode", ["emoji", "elementId"], kind: .action, access: .app, summary: "Delivers the tapped Unicode emoji and the window-space rect of elementId to the caller's sendEmoji handler."),
        LoomFunction("sendAnimated", ["itemId", "packId", "timeout", "elementId"], kind: .action, access: .app, summary: "Delivers the tapped custom or animated emoji, status (with optional StarGift and expiration timeout in seconds or nil), reaction, topic icon, background icon or message effect to the caller, recording packId for scroll restoration on reappear."),
        LoomFunction("sendLarge", ["itemId", "elementId"], kind: .action, access: .app, summary: "Performs haptic feedback and sends a large reaction for itemId anchored at elementId."),
        LoomFunction("peek", ["itemId"], kind: .action, access: .app, summary: "Starts the native press-and-hold quick preview handle for the animated or custom emoji under the pointer."),
        LoomFunction("dragItem", ["kind", "itemId", "dx", "dy", "ended"], kind: .action, access: .app, summary: "Forwards a drag move or drop of a \"unicode\" or \"animated\" emoji item to the caller's dragItem handler when dragging is enabled."),
        LoomFunction("setSkinTone", ["emoji", "modifier", "recentSource"], kind: .action, access: .app, summary: "Saves the preferred skin-tone modifier (empty string resets to default) for unmodified Unicode emoji in Postbox, also updating recentSource when non-empty."),
        LoomFunction("removeRecentUnicode", ["source"], kind: .action, access: .app, summary: "Removes the Unicode emoji source string from the account's recently used emoji in Postbox."),
        LoomFunction("removeRecentAnimated", ["itemId"], kind: .action, access: .app, summary: "Removes the custom emoji identified by itemId from the account's recently used animated emoji in Postbox."),
        LoomFunction("clearRecentReactions", kind: .action, access: .app, summary: "Clears the account's recently used reactions list on the server and in Postbox."),
        LoomFunction("setStatus", ["itemId"], kind: .action, access: .app, summary: "Sets the custom emoji identified by itemId as the account's active emoji status with progress feedback and a confirmation toast."),
        LoomFunction("setQuickReaction", ["itemId"], kind: .action, access: .app, summary: "Sets the reaction identified by itemId as the account's default quick reaction."),
        LoomFunction("applyFocusFilter", ["itemId"], kind: .action, access: .app, summary: "Assigns the custom emoji identified by itemId as the active emoji status for macOS Focus Filter in debug builds."),
        LoomFunction("copy", ["itemId", "packId"], kind: .action, access: .app, summary: "Copies the emoji identified by itemId (preserving animated custom-emoji rich text attributes and packId) to the clipboard."),
        LoomFunction("viewSet", ["packId"], kind: .action, access: .app, summary: "Opens Telegram's emoji set preview modal for the pack identified by packId."),
        LoomFunction("installPack", ["packId"], kind: .action, access: .app, summary: "Installs the featured emoji pack identified by packId (loading all pack items first when windowed) and scrolls to it once installed."),
        LoomFunction("removePack", ["packId"], kind: .action, access: .app, summary: "Removes or archives the installed emoji pack identified by packId."),
        LoomFunction("reorderPack", ["from", "to"], kind: .action, access: .app, summary: "Moves the installed emoji pack from zero-based index from to index to in Postbox CloudEmojiPacks and schedules server synchronization."),
        LoomFunction("revealSection", ["revealId"], kind: .action, access: .app, summary: "Notifies the windowed data store that the collapsed section revealId was expanded so any remaining prefix-deferred items load."),
        LoomFunction("openPremium", ["source"], kind: .action, access: .app, summary: "Opens Telegram Premium onboarding for \"emoji\" (also closing the picker if closeCurrent is set) or \"stickers\"."),
        LoomFunction("loadMoreSearch", kind: .action, access: .app, summary: "Requests the next page of custom emoji search results from the active search context."),
        LoomFunction("scrollTo", ["target"], kind: .action, access: .app, summary: "Scrolls the picker list to \"top\" or to the section matching target (such as \"seg_1\" or \"pack_<id>\"), prioritizing windowed pack loads when needed."),
        LoomFunction("devPackAction", ["action", "packId"], kind: .action, access: .app, summary: "Runs a Control-click developer tool action (\"copyThumb\" or \"saveAll\") on the emoji pack identified by packId."),
        LoomFunction("devItemAction", ["action", "itemId"], kind: .action, access: .app, summary: "Runs a Control-click developer tool action (\"copyThumb\") on the animated emoji item identified by itemId."),
        LoomFunction("visibility", ["event"], kind: .action, access: .app, summary: "Forwards a visibility event to the picker's data lifecycle: \"willAppear\" (puts the data on stage, loads the full set and scrolls to the pack last sent from once the data is rebuilt), \"willDisappear\" (takes the data off stage, arming the release after 5 minutes hidden), \"hostWillAppear\" and \"hostWillDisappear\" (the picker popover holding the panel opens or closes) and \"prepare\" (rebuilds released data in the background before the popover opens)."),
        LoomFunction("visibleSection", ["offset"], kind: .source, access: .app, summary: "Source: for the list's scroll offset, the tab of the topmost visible section as a record with tabId (\"recent\", \"segments\" or \"pack_<id>\", empty when nothing is laid out) and segmentId (the Unicode emoji segment, 0 for none); also tells the windowed pack store which part of the list is on screen."),
        LoomFunction("mediaTime", access: .app, summary: "Returns the current Core Animation media time in seconds, for keyframes that start at a given moment (since:), such as the picker's opening scale-in."),
    ])
}

extension LoomTelegramLibraries {
    public static let editImage = LoomLibrary(name: "editImage", summary: "Photo crop, transform, drawing, object cutout and pasted-image overlay editor modal bound to the image file being edited.", functions: [
        LoomFunction("state", kind: .source, access: .app, summary: "Source: ready, elementsHidden while a child editor is open, orientation (case name or nil), isHorizontalFlipped, paintingCount, entityCount, dimensions (crop ratio key), fixedDimensions (configured ratio key or nil in plain mode), didApplyInitialSettings, canCutOut (caller option), cutoutAvailable (system support), doneString (caller title or nil) and isExporting."),
        LoomFunction("rotate", kind: .action, access: .app, summary: "Rotates the image 90 degrees clockwise through right, down, left and original orientation, mapping the current crop rectangle onto the rotated canvas."),
        LoomFunction("flip", kind: .action, access: .app, summary: "Toggles horizontal mirroring of the image and mirrors the current crop rectangle across the canvas width."),
        LoomFunction("setDimensions", ["dimension"], kind: .action, access: .app, summary: "Sets the crop aspect ratio constraint to dimension (\"none\", \"original\", \"square\", \"2x3\", \"3x5\", \"3x4\", \"4x5\", \"5x7\", \"9x16\" or \"16x9\") when aspect-ratio selection is enabled."),
        LoomFunction("openDraw", kind: .action, access: .app, summary: "Hides the image editor chrome and opens the drawing and sticker canvas modal over the current oriented image, restoring the chrome on close and saving any updated strokes and entities."),
        LoomFunction("openCutout", ["event"], kind: .action, access: .app, summary: "Hides the image editor chrome and opens the macOS 14+ object cutout modal on the cropped image. Restores the chrome if cancelled, or saves the cutout URL and runs `on <event>()` after the cutout modal finishes."),
        LoomFunction("reset", kind: .action, access: .app, summary: "Clears crop selection, orientation, horizontal flip, aspect ratio, drawings, canvas entities and pasted overlay images."),
        LoomFunction("save", ["event"], kind: .action, access: .app, summary: "Exports the edited image (or animated video when allowed and animated stickers are present), runs any caller confirmation step, and replies `on <event>(status)` with \"saved\", \"saveFailed\" or \"editsChanged\"."),
        LoomFunction("cancel", kind: .action, access: .app, summary: "Cancels the editing session once and notifies the caller's cancellation handler before the modal dismisses."),
        LoomFunction("deleteSelectedImage", kind: .action, access: .app, summary: "Deletes the currently selected pasted overlay image, records an undo snapshot and selects the remaining topmost pasted image."),
        LoomFunction("undo", kind: .action, access: .app, summary: "Restores the previous pasted overlay image state from the undo stack and pushes the replaced state onto the redo stack."),
        LoomFunction("redo", kind: .action, access: .app, summary: "Reapplies the next pasted overlay image state from the redo stack and pushes the replaced state onto the undo stack."),
        LoomFunction("copy", kind: .action, access: .app, summary: "Copies the currently selected pasted overlay image to the system clipboard."),
        LoomFunction("paste", kind: .action, access: .app, summary: "Reads image URLs from the general pasteboard, decodes them through the isolated image decoder and appends them as selectable overlay images with an undo snapshot."),
    ])
}

extension LoomTelegramLibraries {
    public static let shareExtension = LoomLibrary(name: "shareExtension", summary: "macOS Share Extension recipient picker: active accounts, chat folders, peers, search results, community chats, forum topics, selection tracking and sending.", functions: [
        LoomFunction("accounts", kind: .source, access: .app, summary: "Source: active Telegram accounts for the share extension switcher. Publishes a record with primary (account record id string), avatar (image name for the primary account), title (primary account display title) and accounts (list of records with id, title, avatar and selected)."),
        LoomFunction("folders", kind: .source, access: .app, summary: "Source: chat list filter tabs for the active account. Publishes a record with ready, folders (list of records with id and title) and defaultId."),
        LoomFunction("items", ["query", "focused", "folderId", "destinationKind", "destinationPeerId", "destinationMonoforum"], kind: .source, access: .app, summary: "Source: visible rows for the current share extension mode (root chat list, search recents/results, community child chats or forum/monoforum topics). Publishes ready, loading, rows (list of section, peer and topic records) and communityChildren (record mapping community peer id strings to arrays of child peer id strings)."),
        LoomFunction("trackSearchSelection", ["peerId"], kind: .action, access: .app, summary: "Records peerId as selected while search is focused so it is promoted near the top of the root list when search closes."),
        LoomFunction("selectionChanged", ["peerIds", "threadIds"], kind: .action, access: .app, summary: "Synchronizes the currently selected peer id strings and forum peer-to-thread id map with the share extension host."),
        LoomFunction("send", ["peerIds", "threadIds"], kind: .action, access: .app, summary: "Performs the share extension upload to peerIds with threadIds and the current comment text."),
        LoomFunction("cancel", kind: .action, access: .app, summary: "Cancels the share extension request."),
        LoomFunction("switchAccount", ["accountId"], kind: .action, access: .app, summary: "Switches the share extension to the account identified by accountId."),
        LoomFunction("scrollTop", kind: .action, access: .app, summary: "Scrolls the recipient list back to the top when switching chat folders."),
        LoomFunction("clearSearchField", ["animated"], kind: .action, access: .app, summary: "Cancels search focus and clears the native search field."),
        LoomFunction("ready", kind: .action, access: .app, summary: "Signals that the initial share extension recipient list has loaded so the controller can mark itself ready."),
    ])
}

extension LoomTelegramLibraries {
    private static let declared: LoomLibraries = {
        let l = LoomLibraries(declarations + [payments])
        l.declare(storyViewers)
        l.declare(monetization)
        l.declare(folderSharing)
        l.declare(StarAuctionPreview)
        l.declare(peerCallVideo)
        return LoomLibraries.standard.merged(with: l)
    }()
}

extension LoomTelegramLibraries {
    public static func registry() -> LoomLibraries {
        LoomLibraries.standard.merged(with: declared)
    }
}
