import AVFoundation
import BasicAlerts
import NoticeModals
import AppAnalytics
import CallCaptions
import CallVideoLayer
import Cocoa
import ColorPalette
import Foundation
import HotKey
import InAppSettings
import InlineStickerLayer
import InputDataUI
import InputView
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import ObjcUtils
import Postbox
import PushToTalk
import ShortPeerRow
import Strings
import SwiftSignalKit
import TGUIKit
import TelegramCallsCore
import TelegramContext
import InlineStickers
import TelegramCore
import LottiePlayer
import MessageMedia
import SoundEffects
import TelegramTheme
import TelegramUtils
import TgVoipWebrtc

private struct GroupCallTooltips: Equatable {
    var dismissed: Set<GroupCallUIState.ControlsTooltip.`Type`>
    var speechDetected: Bool

    static var initialValue: GroupCallTooltips {
        GroupCallTooltips(dismissed: [], speechDetected: false)
    }
}

private struct GroupCallActiveVideos: Equatable {
    var set: [GroupCallUIState.ActiveVideo]
    var index: Int
}

private struct GroupCallMessagePresentation {
    let text: String
    let entities: [MessageTextEntity]
    let spans: Value
    let links: [String: Any]

    static func reactionFileID(_ message: GroupCallMessagesContext.Message) -> Int64? {
        guard message.entities.count == 1, let entity = message.entities.first,
              entity.range == 0 ..< message.text.utf16.count,
              case let .CustomEmoji(_, fileID) = entity.type else { return nil }
        return fileID
    }

    init(message: GroupCallMessagesContext.Message, context: any AccountContextProtocol) {
        text = message.text
        entities = message.entities
        let attributed = AppActions.perform(.groupCallFormatMessageText, context, (text, entities)) ?? NSAttributedString(string: text)
        let formatted = attributed.string as NSString
        let fullRange = NSRange(location: 0, length: formatted.length)
        var spans: [Value] = []
        var links: [String: Any] = [:]
        attributed.enumerateAttributes(in: fullRange) { attributes, range, stop in
            var span: [String: Value] = ["text": .string(formatted.substring(with: range))]
            if attributes[TextInputAttributes.bold] != nil { span["weight"] = .string("bold") }
            if attributes[TextInputAttributes.italic] != nil { span["italic"] = .bool(true) }
            if attributes[TextInputAttributes.underline] != nil { span["underline"] = .bool(true) }
            if attributes[TextInputAttributes.strikethrough] != nil { span["strike"] = .bool(true) }
            if attributes[TextInputAttributes.spoiler] != nil { span["spoiler"] = .bool(true) }
            if attributes[TextInputAttributes.monospace] != nil { span["code"] = .bool(true) }
            if let emoji = attributes[TextInputAttributes.customEmoji] as? TextInputTextCustomEmojiAttribute {
                span["emoji"] = .string(String(emoji.fileId))
            }
            var linkRange = NSRange()
            if let link = attributed.attribute(.link, at: range.location, longestEffectiveRange: &linkRange, in: fullRange) {
                let token = String(linkRange.location)
                links[token] = link
                span["link"] = .string(token)
            }
            spans.append(.record(span))
            stop.pointee = ObjCBool(spans.count == LoomSpans.maxSpans)
        }
        self.spans = .list(spans)
        self.links = links
    }
}

public enum GroupCallLoomLibrary {
    public static func environment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
        let resolver = base.resolver
        return LoomUIEnvironment(
            overrides: resolver.directory,
            signer: resolver.signer,
            requireSignatures: resolver.requireSignatures,
            overrideTrust: resolver.overrideTrust
        ) {
            var context = base.refresh()
            let colors = TelegramThemeHooks.shared.darkAppearance().colors
            context.theme.colors["decline"] = GroupCallTheme.declineColor.cgColor
            context.theme.colors["surface"] = GroupCallTheme.settingsColor.cgColor
            context.theme.colors["card"] = GroupCallTheme.membersColor.cgColor
            context.theme.colors["background"] = GroupCallTheme.windowBackground.cgColor
            context.theme.colors["backdropTint"] = colors.listBackground.cgColor
            context.theme.colors["separator"] = GroupCallTheme.memberSeparatorColor.cgColor
            context.theme.colors["secondary"] = GroupCallTheme.grayStatusColor.cgColor
            context.theme.colors["accent"] = GroupCallTheme.blueStatusColor.cgColor
            context.theme.colors["link"] = colors.accent.cgColor
            context.theme.colors["green"] = GroupCallTheme.greenStatusColor.cgColor
            context.theme.colors["red"] = GroupCallTheme.speakLockedColor.cgColor
            context.theme.colors["recording"] = GroupCallTheme.speakLockedColor.cgColor
            context.theme.colors["purple"] = GroupCallTheme.purple.cgColor
            context.theme.colors["pink"] = GroupCallTheme.pink.cgColor

            let fallback = context.theme.images
            let icons: [String: () -> CGImage?] = [
                "gc.hidePeers": { GroupCallTheme.hide_peers },
                "gc.unhidePeers": { GroupCallTheme.unhide_peers },
                "gc.pinWindow": { GroupCallTheme.pin_window },
                "gc.unpinWindow": { GroupCallTheme.unpin_window },
                "gc.settingsSmall": { GroupCallTheme.smallSettingsIcon },
                "gc.videoPaused": { GroupCallTheme.video_paused },
                "gc.videoBoxMuted": { GroupCallTheme.videoBox_muted },
                "gc.videoBoxUnmuted": { GroupCallTheme.videoBox_unmuted },
                "gc.videoBoxMutedLocked": { GroupCallTheme.videoBox_muted_locked },
                "gc.videoBoxVideo": { GroupCallTheme.videoBox_video },
                "gc.videoBoxScreencast": { GroupCallTheme.videoBox_screencast },
                "gc.videoBack": { GroupCallTheme.video_back },
                "gc.pinVideo": { GroupCallTheme.pin_video },
                "gc.unpinVideo": { GroupCallTheme.unpin_video },
                "gc.videoLimit": { GroupCallTheme.video_limit },
                "gc.invite": { GroupCallTheme.inviteIcon },
                "gc.shareLink": { GroupCallTheme.shareIcon },
                "gc.closeTooltip": { GroupCallTheme.closeTooltip },
                "gc.message": { GroupCallTheme.messageIcon },
                "gc.settings": { GroupCallTheme.settingsIcon },
                "gc.decline": { GroupCallTheme.declineIcon },
                "gc.sendMessage": { GroupCallTheme.send_message_image },
                "gc.emoji": { GroupCallTheme.emoji_image_active },
                "gc.smallSpeaking": { GroupCallTheme.small_speaking },
                "gc.smallUnmuted": { GroupCallTheme.small_unmuted },
                "gc.smallMuted": { GroupCallTheme.small_muted },
                "gc.smallMutedLocked": { GroupCallTheme.small_muted_locked },
                "gc.smallRaisedHand": { GroupCallTheme.small_raised_hand },
                "gc.invited": { GroupCallTheme.invitedIcon },
                "gc.videoStatusMutedRed": { GroupCallTheme.video_status_muted_red },
                "gc.videoStatusMutedGray": { GroupCallTheme.video_status_muted_gray },
                "gc.videoStatusUnmutedGreen": { GroupCallTheme.video_status_unmuted_green },
                "gc.videoStatusUnmutedAccent": { GroupCallTheme.video_status_unmuted_accent },
                "gc.videoStatusUnmutedGray": { GroupCallTheme.video_status_unmuted_gray },
                "gc.statusVideoRed": { GroupCallTheme.status_video_red },
                "gc.statusVideoGreen": { GroupCallTheme.status_video_green },
                "gc.statusVideoAccent": { GroupCallTheme.status_video_accent },
                "gc.statusVideoGray": { GroupCallTheme.status_video_gray },
                "gc.statusScreencastRed": { GroupCallTheme.status_screencast_red },
                "gc.statusScreencastGreen": { GroupCallTheme.status_screencast_green },
                "gc.statusScreencastAccent": { GroupCallTheme.status_screencast_accent },
                "gc.statusScreencastGray": { GroupCallTheme.status_screencast_gray },
                "gc.statusMutedRed": { GroupCallTheme.status_muted_red },
                "gc.statusUnmutedGreen": { GroupCallTheme.status_unmuted_green },
                "gc.statusUnmutedAccent": { GroupCallTheme.status_unmuted_accent },
                "gc.statusUnmutedGray": { GroupCallTheme.status_unmuted_gray },
                "gc.fake": { GroupCallScreenUIHooks.shared.generateFakeIconReversed(GroupCallTheme.speakLockedColor, GroupCallTheme.membersColor) },
                "gc.scam": { GroupCallScreenUIHooks.shared.generateScamIconReversed(GroupCallTheme.speakLockedColor, GroupCallTheme.membersColor) },
                "gc.premium": { TelegramThemeHooks.shared.image(.iconPeerPremium).precomposed(GroupCallTheme.blueStatusColor) },
            ]
            context.theme.images = { name in
                if let builder = icons[name] {
                    return builder()
                }
                return fallback?(name)
            }
            return context
        }
    }

    public static func make(
        data: GroupCallUIController.UIData,
        initialSize: NSSize,
        window: Window?
    ) -> (libraries: LoomLibraries, media: LoomNativeControlFactory, layers: LoomHostedLayerFactory, avatars: LoomImageSource, session: GroupCallLoomSession) {
        let fallbackImages = (data.call.accountContext as? LoomUIContextProviding)?.loomImages
        let peerAvatars = LoomPeerAvatars(account: data.call.account, fallback: fallbackImages) { size in
            .avatar(size.width > 40 ? 20 : 13)
        }
        let imageSource = GroupCallImageSource(avatars: peerAvatars, context: data.call.accountContext, fallback: fallbackImages)
        let session = GroupCallLoomSession(data: data, initialSize: initialSize, window: window, avatars: peerAvatars, imageSource: imageSource)
        let libraries = LoomTelegramLibraries.registry()

        libraries.implementSource("groupCallScreen.state") { _, call, update in
            session.subscribe(origin: call.origin as? NSView, update: update)
        }
        libraries.implement("groupCallScreen.captionLayout") { args in
            guard let text = args.first?.asString, args.count == 3,
                  let width = args[1].asDouble, let height = args[2].asDouble else { return .null }
            return session.captionPresentation.value(text, width: width, height: height)
        }
        libraries.implementAction("groupCallScreen.leave") { args, _ in
            session.leave(terminate: args.first?.isTruthy ?? false)
        }
        libraries.implementAction("groupCallScreen.openSettings") { args, call in
            session.openSettings(anchorID: args.first?.asString, call: call)
        }
        libraries.implementAction("groupCallScreen.toggleSpeaker") { _, _ in
            session.toggleSpeaker()
        }
        libraries.implementAction("groupCallScreen.raiseHand") { _, _ in
            session.raiseHand()
        }
        libraries.implementAction("groupCallScreen.playRaiseHandAnimation") { _, _ in
            session.playRaiseHandAnimation()
        }
        libraries.implementAction("groupCallScreen.startVoiceChat") { _, _ in
            session.startVoiceChat()
        }
        libraries.implementAction("groupCallScreen.toggleReminder") { args, _ in
            session.toggleReminder(args.first?.isTruthy ?? false)
        }
        libraries.implementAction("groupCallScreen.toggleWindowFullScreen") { _, call in
            session.toggleWindowFullScreen(call: call)
        }
        libraries.implementAction("groupCallScreen.zoomWindow") { _, call in
            session.zoomWindow(call: call)
        }
        libraries.implementAction("groupCallScreen.setWindowPinned") { args, call in
            session.setWindowPinned(args.first?.isTruthy ?? false, call: call)
        }
        libraries.implementAction("groupCallScreen.togglePeersHidden") { _, _ in
            session.togglePeersHidden()
        }
        libraries.implementAction("groupCallScreen.stopRecording") { _, _ in
            session.stopRecording()
        }
        libraries.implementAction("groupCallScreen.shareVideo") { args, call in
            session.shareSource(.video, takeFirst: args.first?.isTruthy ?? false, call: call)
        }
        libraries.implementAction("groupCallScreen.cancelShareVideo") { _, _ in
            session.cancelShareVideo()
        }
        libraries.implement("groupCallScreen.hasScreencastPicker") { _ in
            .bool(session.hasScreencastPicker)
        }
        libraries.implementAction("groupCallScreen.hideSharePicker") { _, _ in
            session.hideSharePicker()
        }
        libraries.implementAction("groupCallScreen.shareScreencast") { args, call in
            session.shareSource(.screencast, takeFirst: args.first?.isTruthy ?? false, call: call)
        }
        libraries.implementAction("groupCallScreen.cancelShareScreencast") { _, _ in
            session.cancelShareScreencast()
        }
        libraries.implementAction("groupCallScreen.inviteMembers") { _, call in
            session.inviteMembers(call: call)
        }
        libraries.implementAction("groupCallScreen.shareInviteLinks") { _, call in
            session.shareInviteLinks(call: call)
        }
        libraries.implementAction("groupCallScreen.invitePeer") { args, _ in
            guard let id = args.first?.asString.flatMap(Int64.init) else { return }
            session.invitePeer(PeerId(id))
        }
        libraries.implementAction("groupCallScreen.openPeerMenu") { args, call in
            guard let id = args.first?.asString.flatMap(Int64.init) else { return }
            session.openPeerMenu(PeerId(id), call: call)
        }
        libraries.implementAction("groupCallScreen.focusVideo") { args, _ in
            let endpoint = args.first?.asString ?? ""
            session.focusVideo(endpoint.isEmpty ? nil : endpoint)
        }
        libraries.implementAction("groupCallScreen.pinVideo") { args, _ in
            guard let endpoint = args.first?.asString, !endpoint.isEmpty else { return }
            session.pinVideo(endpoint)
        }
        libraries.implementAction("groupCallScreen.unpinVideo") { _, _ in
            session.unpinVideo()
        }
        libraries.implementAction("groupCallScreen.dismissTooltip") { args, _ in
            session.dismissTooltip(args.first?.asString ?? "")
        }
        libraries.implementAction("groupCallScreen.setShowConferenceKey") { args, _ in
            session.setShowConferenceKey(args.first?.isTruthy ?? false)
        }
        libraries.implementAction("groupCallScreen.setMessageInputOpen") { args, call in
            session.setMessageInputOpen(args.first?.isTruthy ?? false, call: call)
        }
        libraries.implementAction("groupCallScreen.openMessageEmoji") { _, call in
            session.openMessageEmoji(call: call)
        }
        libraries.implementAction("groupCallScreen.openMessageLink") { args, call in
            guard args.count == 2, let messageID = args[0].asString.flatMap(Int.init), let token = args[1].asString else { return }
            session.openMessageLink(messageID: messageID, token: token, call: call)
        }
        libraries.implementAction("groupCallScreen.sendMessage") { args, call in
            let text = args.first?.asString ?? ""
            let entities = args.count > 1 ? args[1] : .list([])
            session.sendMessage(text: text, entities: entities, call: call)
        }
        libraries.implementAction("groupCallScreen.loadMore") { _, _ in
            session.loadMore()
        }
        libraries.implementAction("groupCallScreen.confirm") { args, call in
            session.confirm(args: args, call: call)
        }
        libraries.implementAction("groupCallScreen.confirmOption") { args, call in
            session.confirmOption(args: args, call: call)
        }

        let media: LoomNativeControlFactory = { element, _ in
            guard element.kind == .media else { return nil }
            let source = element.style.image
            if source == "gcReactions" {
                return session.makeReactionsControl()
            }
            if source.hasPrefix("gcVideo:") {
                return session.makeVideoControl(source: source)
            }
            return nil
        }

        let layers: LoomHostedLayerFactory = { [weak session] element in
            guard let session else { return nil }
            let source = element.style.image
            switch source {
            case GroupCallToolbarLayerName.speak:
                return session.makeSpeakIconLayer()
            case GroupCallToolbarLayerName.titleSpeaking:
                return GroupCallTitleSpeakingLayer()
            default:
                guard source.hasPrefix(GroupCallToolbarLayerName.actionPrefix),
                      let icon = GroupCallActionIcon(rawValue: String(source.dropFirst(GroupCallToolbarLayerName.actionPrefix.count))) else {
                    return nil
                }
                return session.makeActionIconLayer(icon)
            }
        }

        return (libraries, media, layers, imageSource, session)
    }

    public static func messageSpans(_ text: String, _ entities: [MessageTextEntity]) -> Value {
        let nsText = text as NSString
        var cuts: Set<Int> = [0, nsText.length]
        var marks: [(range: Range<Int>, key: String, value: Value)] = []
        for entity in entities {
            let start = max(0, entity.range.lowerBound)
            let end = min(nsText.length, entity.range.upperBound)
            guard start < end else { continue }
            let range = start ..< end
            switch entity.type {
            case .Bold:
                marks.append((range, "weight", .string("bold")))
            case .Italic:
                marks.append((range, "italic", .bool(true)))
            case .Underline:
                marks.append((range, "underline", .bool(true)))
            case .Strikethrough:
                marks.append((range, "strike", .bool(true)))
            case .Spoiler:
                marks.append((range, "spoiler", .bool(true)))
            case .Code, .Pre:
                marks.append((range, "code", .bool(true)))
            case let .CustomEmoji(_, fileId):
                marks.append((range, "emoji", .string("\(fileId)")))
            default:
                continue
            }
            cuts.insert(range.lowerBound)
            cuts.insert(range.upperBound)
        }
        let points = cuts.sorted()
        var out: [Value] = []
        for (from, to) in zip(points, points.dropFirst()) where to > from {
            var span: [String: Value] = [
                "text": .string(nsText.substring(with: NSRange(location: from, length: to - from)))
            ]
            for mark in marks where mark.range.lowerBound <= from && to <= mark.range.upperBound {
                span[mark.key] = mark.value
            }
            out.append(.record(span))
        }
        return .list(Array(out.prefix(LoomSpans.maxSpans)))
    }

    static func captionText(_ state: CallCaptionsState, nameForSpeaker: (UInt32) -> String?) -> String {
        guard state.status == .active else { return "" }
        return state.lines.map { line in
            guard let name = nameForSpeaker(line.speaker) else { return line.text }
            return "\(name): \(line.text)"
        }.joined(separator: "\n")
    }

    public static func makeRecord(
        state: GroupCallUIState,
        size: NSSize,
        videoLimit: Int,
        conferenceLimit: Int32,
        messageLimit: Int,
        windowPinned: Bool,
        controlsHidden: Bool,
        captionsState: CallCaptionsState,
        myAudioLevel: Float,
        peerAudioLevels: [PeerId: Float],
        now: TimeInterval = Date().timeIntervalSince1970,
        formattedMessageSpans: (Int) -> Value? = { _ in nil }
    ) -> Value {
        let isScheduled = state.state.scheduleTimestamp != nil
        let isFullScreen = state.isStream || state.isFullScreen
        let activeMainVideos = state.activeVideoViews.filter { $0.mode == .main }
        let mainMembers = state.videoActive(.main)
        let hasMainVideo = !mainMembers.isEmpty

        let pinnedEndpoint = state.pinnedData.focused?.id ?? state.pinnedData.permanent
        let speakingTitleMembers = state.memberDatas.filter { member in
            if state.videoActive(.list).isEmpty { return false }
            if !state.hideParticipants && state.isFullScreen { return false }
            if member.isSpeaking && member.peer.id != state.peer?.id {
                if pinnedEndpoint == nil {
                    return member.videoEndpoint == nil && member.presentationEndpoint == nil
                }
                return member.videoEndpoint != pinnedEndpoint && member.presentationEndpoint != pinnedEndpoint
            }
            return false
        }
        let speakingNames: String
        if (!state.isFullScreen || state.tooltipSpeaker == nil) && !speakingTitleMembers.isEmpty {
            speakingNames = speakingTitleMembers.map { $0.peer.compactDisplayTitle }.joined(separator: ", ")
        } else {
            speakingNames = ""
        }

        let scheduleLate: Bool
        let scheduleTimerText: String
        let schedulePulse: Bool
        let scheduleDateText: String
        if let scheduleTimestamp = state.state.scheduleTimestamp {
            let remaining = Int(scheduleTimestamp - Int32(now))
            scheduleLate = remaining < 0
            scheduleTimerText = timerText(remaining, addminus: false)
            schedulePulse = remaining <= 5
            scheduleDateText = stringForMediumDate(timestamp: scheduleTimestamp)
        } else {
            scheduleLate = false
            scheduleTimerText = ""
            schedulePulse = false
            scheduleDateText = ""
        }

        let noStream = !isScheduled && state.isStream && !hasMainVideo && state.peer != nil
        let noStreamTimedOut = noStream && (now - state.initialTimestamp > 10)
        let streamPeerName = noStream && state.peer?.groupAccess.isCreator == false ? state.peer?.displayTitle : nil

        let cantUnmute = state.state.muteState?.canUnmute == false
        let blobState: String
        let blobActive: Bool
        if isScheduled {
            blobState = "disabled"
            blobActive = false
        } else {
            switch state.state.networkState {
            case .connecting:
                blobState = "connecting"
                blobActive = false
            case .connected:
                if state.isMuted {
                    if state.state.muteState != nil {
                        if state.canUnmute {
                            blobState = "muted"
                            blobActive = true
                        } else {
                            blobState = "disabled"
                            blobActive = false
                        }
                    } else {
                        blobState = "unmuted"
                        blobActive = true
                    }
                } else {
                    blobState = "unmuted"
                    blobActive = true
                }
            }
        }

        let presentingPeerName = mainMembers
            .first(where: { $0.presentationEndpoint != nil })?
            .peer.compactDisplayTitle ?? ""

        let videoAreaSize = Self.videoContainerSize(for: state, windowSize: size)
        var rawTiles: [(member: PeerGroupCallData, endpoint: String, source: VideoSourceMacMode, isPinned: Bool, isFocused: Bool, index: Int)] = []
        for member in mainMembers {
            let endpoints = [member.presentationEndpoint, member.videoEndpoint].compactMap { $0 }
            for endpointId in endpoints {
                if let activeVideo = activeMainVideos.first(where: { $0.endpointId == endpointId }) {
                    let source: VideoSourceMacMode? = member.videoEndpoint == endpointId
                        ? .video
                        : (member.presentationEndpoint == endpointId ? .screencast : nil)
                    if let source {
                        let pinVideo = state.dominantSpeaker?.endpointId == endpointId ? state.dominantSpeaker : nil
                        let isPinned = pinVideo?.pinMode == .permanent
                        let isFocused = pinVideo?.pinMode == .focused || activeMainVideos.count == 1
                        rawTiles.append((member, endpointId, source, isPinned, isFocused, activeVideo.index))
                    }
                }
            }
        }
        rawTiles.sort { $0.index < $1.index }
        let pinnedIndex = rawTiles.firstIndex(where: { $0.isPinned || $0.isFocused })
        let tileFrames = tileViews(rawTiles.count, isFullscreen: isFullScreen, frameSize: videoAreaSize, pinnedIndex: pinnedIndex)
        let screencastDeviceId = state.state.sources.screencast?.deviceIdKey()
        let videoTileValues: [Value] = rawTiles.enumerated().map { idx, item in
            let rect = idx < tileFrames.count ? tileFrames[idx].rect : CGRect(origin: .zero, size: videoAreaSize)
            let selfPresentation = GroupVideoView.coversLocalScreencast(
                isLocalScreencast: item.member.peer.id == item.member.accountPeerId && item.source == .screencast,
                sourceDeviceId: screencastDeviceId
            )
            let isPaused = item.member.isVideoPaused(item.endpoint) && !selfPresentation
            let mutedByYou = item.member.state?.muteState?.mutedByYou == true
            return .record([
                "key": .string("\(item.member.peer.id.toInt64())_\(item.endpoint)"),
                "endpoint": .string(item.endpoint),
                "peerId": .string("\(item.member.peer.id.toInt64())"),
                "name": item.member.peer.id == item.member.accountPeerId ? .null : .string(item.member.peer.displayTitle),
                "isMuted": .bool(item.member.state?.muteState != nil),
                "isSpeaking": .bool(item.member.isSpeaking),
                "mutedByYou": .bool(mutedByYou),
                "isFocused": .bool(item.isFocused),
                "isPinned": .bool(item.isPinned),
                "isAlone": .bool(rawTiles.count == 1),
                "isStream": .bool(item.endpoint == DominantVideo.streamEndpoint),
                "isScreencast": .bool(item.source == .screencast),
                "selfPresentation": .bool(selfPresentation),
                "isPaused": .bool(isPaused),
                "x": .double(Double(rect.minX)),
                "y": .double(Double(rect.minY)),
                "w": .double(Double(max(0, rect.width))),
                "h": .double(Double(max(0, rect.height))),
            ])
        }

        let videoAreaHeight: Double
        if !isFullScreen {
            if let last = tileFrames.last, pinnedIndex == nil {
                videoAreaHeight = Double(last.rect.maxY - videoAreaSize.height < 4 ? videoAreaSize.height : last.rect.maxY)
            } else {
                videoAreaHeight = Double(tileFrames.isEmpty ? 200 : videoAreaSize.height)
            }
        } else {
            videoAreaHeight = Double(videoAreaSize.height)
        }

        let hasVerticalPeers = state.memberDatas.contains(where: { $0.isVertical })
        var canInvite = !state.isStream && !hasVerticalPeers
        if canInvite, state.isConference, state.memberDatas.count == Int(conferenceLimit) {
            canInvite = false
        }

        var memberValues: [Value] = []
        if !state.isStream {
            for (i, member) in state.memberDatas.enumerated() {
                var drawLine = i != state.memberDatas.count - 1
                if state.isConference && canInvite {
                    drawLine = true
                }
                var entries: [(key: String, endpoint: String?)] = []
                if member.isVertical {
                    if let endpoint = member.presentationEndpoint, state.dominantSpeaker?.endpointId != endpoint {
                        entries.append(("\(member.peer.id.toInt64())_\(endpoint)", endpoint))
                    }
                    if let endpoint = member.videoEndpoint, state.dominantSpeaker?.endpointId != endpoint {
                        entries.append(("\(member.peer.id.toInt64())_\(endpoint)", endpoint))
                    }
                } else {
                    entries.append(("\(member.peer.id.toInt64())", nil))
                }
                for entry in entries {
                    memberValues.append(Self.memberRecord(
                        member: member,
                        key: entry.key,
                        baseEndpoint: entry.endpoint,
                        canManageCall: state.state.canManageCall,
                        drawLine: drawLine,
                        audioLevel: member.peer.id == member.accountPeerId ? myAudioLevel : (peerAudioLevels[member.peer.id] ?? 0)
                    ))
                }
            }
        }

        let tooltipSpeakerValue: Value
        if let speaker = state.tooltipSpeaker {
            let endpoint = speaker.hasVideo ? (speaker.videoEndpoint ?? speaker.presentationEndpoint ?? "") : ""
            tooltipSpeakerValue = .record([
                "peerId": .string("\(speaker.peer.id.toInt64())"),
                "name": .string(String(speaker.peer.compactDisplayTitle.prefix(25))),
                "avatar": .string(LoomPeerAvatars.name(speaker.peer.id)),
                "endpoint": .string(endpoint),
                "audioLevel": .double(Double(peerAudioLevels[speaker.peer.id] ?? 0.15)),
                "activityColor": .string("green"),
            ])
        } else {
            tooltipSpeakerValue = .null
        }

        let controlsTooltipString: String
        if let tooltip = state.controlsTooltip {
            controlsTooltipString = tooltip.type == .camera ? "camera" : "micro"
        } else {
            controlsTooltipString = ""
        }

        let messageValues: [Value] = state.messages.messages.map { message in
            let author = message.author?._asPeer()
            let authorId = author.map { "\($0.id.toInt64())" } ?? ""
            let authorName = (author?.compactDisplayTitle ?? "").prefixWithDots(30)
            let avatar = author.map { LoomPeerAvatars.name($0.id) } ?? ""
            let body = formattedMessageSpans(message.stableId) ?? Self.messageSpans(message.text, message.entities)
            let inlineAuthor = !authorName.isEmpty && GroupCallMessagePresentation.reactionFileID(message) == nil
            let spans: Value
            if inlineAuthor {
                let prefix: Value = .record(["text": .string(authorName + " "), "weight": .string("medium")])
                spans = .list([prefix] + (body.asList ?? []))
            } else {
                spans = body
            }
            return .record([
                "id": .string("\(message.stableId)"),
                "authorId": .string(authorId),
                "authorName": .string(authorName),
                "inlineAuthor": .bool(inlineAuthor),
                "avatar": .string(avatar),
                "text": .string(message.text),
                "spans": spans,
            ])
        }

        let captionText = Self.captionText(captionsState) { speaker in
            if speaker == 0 {
                return state.myPeer?.peer.displayTitle
            }
            return state.memberDatas.first(where: {
                $0.state?.ssrc == speaker || $0.state?.presentationDescription?.audioSsrc == speaker
            })?.peer.displayTitle
        }

        let videoLimitPlaceholder = hasMainVideo && videoTileValues.isEmpty && state.peer != nil
        let videoLimitAvatar = state.peer.map { LoomPeerAvatars.name($0.id) } ?? ""
        let conferenceKeyTitle: String
        if isFullScreen && hasMainVideo && !state.hideParticipants {
            conferenceKeyTitle = L.groupCall.endToEndTitleShort
        } else {
            conferenceKeyTitle = L.groupCall.endToEndTitle
        }
        let conferenceKeyTitleWidth = state.isConference && state.showConferenceKey
            ? (NSAttributedString(string: conferenceKeyTitle, attributes: [.font: NSFont.normal(.text)]).size().width)
            : 0
        let conferenceKeyWidth = Double(floor((conferenceKeyTitleWidth + 104) * 1.2))
        let participantCount = state.summaryState.map { Value.int($0.participantCount) } ?? .null
        let encryptionKeyEmoji = (state.encryptionKeyEmoji ?? []).map(Value.string)

        let fields: [String: Value] = [
            "ready": .bool(true),
            "title": .string(state.title),
            "participantCount": participantCount,
            "speakingNames": .string(speakingNames),
            "isRecording": .bool(state.state.recordingStartTimestamp != nil),
            "isStream": .bool(state.isStream),
            "isConference": .bool(state.isConference),
            "isScheduled": .bool(isScheduled),
            "scheduleLate": .bool(scheduleLate),
            "scheduleTimerText": .string(scheduleTimerText),
            "schedulePulse": .bool(schedulePulse),
            "scheduleDateText": .string(scheduleDateText),
            "subscribedToScheduled": .bool(state.state.subscribedToScheduled),
            "noStream": .bool(noStream),
            "noStreamTimedOut": .bool(noStreamTimedOut),
            "streamPeerName": streamPeerName.map(Value.string) ?? .null,
            "mode": .string(state.mode == .video ? "video" : "voice"),
            "networkState": .string(state.state.networkState == .connected ? "connected" : "connecting"),
            "isMuted": .bool(state.isMuted),
            "canUnmute": .bool(state.canUnmute),
            "cantUnmute": .bool(cantUnmute),
            "raisedHand": .bool(state.state.raisedHand),
            "canManageCall": .bool(state.state.canManageCall),
            "isCreator": .bool(state.summaryState?.info?.isCreator == true),
            "hasVideo": .bool(state.hasVideo),
            "hasScreencast": .bool(state.hasScreencast),
            "isVideoEnabled": .bool(state.isVideoEnabled),
            "videoLimit": .int(videoLimit),
            "presentingPeerName": .string(presentingPeerName),
            "hasMessagesSetting": .bool(state.state.messagesEnabled != nil),
            "commentsEnabled": .bool(state.commentsEnabled),
            "messageInputOpen": .bool(state.messages.input),
            "messageLimit": .int(messageLimit),
            "hasActiveVideos": .bool(!state.activeVideoViews.isEmpty),
            "hasMainVideo": .bool(hasMainVideo),
            "hasMultipleUnpinnedVideos": .bool(mainMembers.count > 1 && pinnedEndpoint == nil),
            "videoLimitPlaceholder": .bool(videoLimitPlaceholder),
            "videoLimitAvatar": .string(videoLimitAvatar),
            "videoAreaHeight": .double(videoAreaHeight),
            "isFullScreen": .bool(state.isFullScreen),
            "windowIsFullscreen": .bool(state.windowIsFullscreen),
            "windowPinned": .bool(windowPinned),
            "hideParticipants": .bool(state.hideParticipants),
            "controlsHidden": .bool(controlsHidden),
            "controlsTooltip": .string(controlsTooltipString),
            "showConferenceKey": .bool(state.showConferenceKey),
            "conferenceKeyWidth": .double(conferenceKeyWidth),
            "encryptionKeyEmoji": .list(encryptionKeyEmoji),
            "blobState": .string(blobState),
            "blobActive": .bool(blobActive),
            "myAudioLevel": .double(Double(myAudioLevel)),
            "canInvite": .bool(canInvite),
            "hasVerticalPeers": .bool(hasVerticalPeers),
            "videoMode": .bool(!state.activeVideoViews.isEmpty),
            "tooltipSpeaker": tooltipSpeakerValue,
            "videoTiles": .list(videoTileValues),
            "members": .list(memberValues),
            "messages": .list(messageValues),
            "captionText": .string(captionText),
        ]
        return .record(fields)
    }

    static func videoContainerSize(for state: GroupCallUIState, windowSize: NSSize) -> NSSize {
        let isFullScreen = state.isStream || state.isFullScreen
        if isFullScreen {
            let tableWidth = GroupCallTheme.tileTableWidth + 20
            let width = state.hideParticipants || state.isStream ? (windowSize.width - 10) : (windowSize.width - tableWidth + 5)
            let height = max(120, windowSize.height - 5 - 54)
            return NSMakeSize(max(120, width), height)
        } else {
            let width = max(120, min(windowSize.width - 40, 600))
            var height = max(200, windowSize.height - 180 - 200)
            if state.isConference {
                height = max(160, height - 40)
            }
            return NSMakeSize(width, height)
        }
    }

    private static func memberRecord(
        member: PeerGroupCallData,
        key: String,
        baseEndpoint: String?,
        canManageCall: Bool,
        drawLine: Bool,
        audioLevel: Float
    ) -> Value {
        let isActive = member.state != nil || member.peer.id == member.accountPeerId
        let (statusText, statusNSColor) = member.status
        let statusColor: String
        if statusNSColor == GroupCallTheme.blueStatusColor {
            statusColor = "accent"
        } else if statusNSColor == GroupCallTheme.speakLockedColor {
            statusColor = "red"
        } else if statusNSColor == GroupCallTheme.greenStatusColor {
            statusColor = "green"
        } else {
            statusColor = "secondary"
        }

        var volumeText = ""
        var volumeColor = statusColor
        if let volume = member.unsyncVolume ?? member.state?.volume, volume != 10000 {
            if let muteState = member.state?.muteState, !muteState.canUnmute || muteState.mutedByYou {
                volumeText = ""
            } else if member.isSpeaking {
                volumeText = "\(Int(Float(volume) / 10000 * 100))%"
                volumeColor = volume == 0 ? "secondary" : statusColor
            }
        }

        let buttonIcon: String
        if isActive {
            if member.isSpeaking {
                buttonIcon = "gc.smallSpeaking"
            } else if let muteState = member.state?.muteState {
                if !muteState.canUnmute && member.isRaisedHand {
                    buttonIcon = "gc.smallRaisedHand"
                } else if muteState.canUnmute {
                    buttonIcon = "gc.smallMuted"
                } else {
                    buttonIcon = "gc.smallMutedLocked"
                }
            } else if member.state == nil {
                buttonIcon = "gc.smallMuted"
            } else {
                buttonIcon = "gc.smallUnmuted"
            }
        } else {
            buttonIcon = member.inviteState != nil ? "gc.invited" : "gc.invite"
        }

        var statusIcons: [String] = []
        if member.hasVideo || !volumeText.isEmpty || member.videoMode, let participantState = member.state {
            if member.videoMode {
                if let muteState = participantState.muteState {
                    if muteState.mutedByYou || !muteState.canUnmute {
                        statusIcons.append("gc.videoStatusMutedRed")
                    } else {
                        statusIcons.append("gc.videoStatusMutedGray")
                    }
                } else if member.isSpeaking {
                    statusIcons.append("gc.videoStatusUnmutedGreen")
                } else if member.wantsToSpeak {
                    statusIcons.append("gc.videoStatusUnmutedAccent")
                } else {
                    statusIcons.append("gc.videoStatusUnmutedGray")
                }
            }
            if member.hasVideo {
                if let endpoint = member.videoEndpoint, baseEndpoint == nil || baseEndpoint == endpoint {
                    if participantState.muteState?.mutedByYou == true {
                        statusIcons.append("gc.statusVideoRed")
                    } else if member.isSpeaking {
                        statusIcons.append("gc.statusVideoGreen")
                    } else if member.wantsToSpeak {
                        statusIcons.append("gc.statusVideoAccent")
                    } else {
                        statusIcons.append("gc.statusVideoGray")
                    }
                }
                if let endpoint = member.presentationEndpoint, baseEndpoint == nil || baseEndpoint == endpoint {
                    if participantState.muteState?.mutedByYou == true {
                        statusIcons.append("gc.statusScreencastRed")
                    } else if member.isSpeaking {
                        statusIcons.append("gc.statusScreencastGreen")
                    } else if member.wantsToSpeak {
                        statusIcons.append("gc.statusScreencastAccent")
                    } else {
                        statusIcons.append("gc.statusScreencastGray")
                    }
                }
            } else {
                if participantState.muteState?.mutedByYou == true {
                    statusIcons.append("gc.statusMutedRed")
                } else if !member.videoMode {
                    if member.isSpeaking {
                        statusIcons.append("gc.statusUnmutedGreen")
                    } else if member.wantsToSpeak {
                        statusIcons.append("gc.statusUnmutedAccent")
                    } else {
                        statusIcons.append("gc.statusUnmutedGray")
                    }
                }
            }
        }

        var videoBoxIcons: [String] = []
        if member.inviteState != nil {
            videoBoxIcons = ["gc.videoBoxMutedLocked"]
        } else {
            if member.state?.muteState != nil || member.state == nil {
                videoBoxIcons.append("gc.videoBoxMuted")
            } else {
                videoBoxIcons.append("gc.videoBoxUnmuted")
            }
            if let endpoint = member.videoEndpoint, baseEndpoint == nil || baseEndpoint == endpoint {
                videoBoxIcons.append("gc.videoBoxVideo")
            }
            if let endpoint = member.presentationEndpoint, baseEndpoint == nil || baseEndpoint == endpoint {
                videoBoxIcons.append("gc.videoBoxScreencast")
            }
        }

        var badge = ""
        var mark = ""
        var markWidth = 16
        if GroupCallScreenUIHooks.shared.hasPremiumStatusControl(member.peer, false) {
            if member.peer.emojiStatus != nil, !member.peer.isScam, !member.peer.isFake {
                mark = "peerStatus:\(member.peer.id.toInt64())"
                markWidth = Int(GroupCallScreenUIHooks.shared.premiumStatusControlSize(member.peer, false, false)?.width ?? 16)
            } else if member.peer.isVerified {
                badge = "icon.peerVerified"
            } else if member.peer.isScam {
                badge = "gc.scam"
            } else if member.peer.isFake {
                badge = "gc.fake"
            } else if member.peer.isPremium {
                badge = "gc.premium"
            }
        }

        let mutedByYou = member.state?.muteState?.mutedByYou == true
        let activityColor: String
        if mutedByYou {
            activityColor = "red"
        } else {
            activityColor = member.isSpeaking ? "green" : "accent"
        }

        let isSelf = member.peer.id == member.accountPeerId
        let canManageAction = !isSelf && canManageCall
        let canInviteAction = !isSelf && member.inviteState == nil

        return .record([
            "key": .string(key),
            "peerId": .string("\(member.peer.id.toInt64())"),
            "title": .string(member.peer.displayTitle),
            "compactTitle": .string(member.peer.compactDisplayTitle),
            "avatar": .string(LoomPeerAvatars.name(member.peer.id)),
            "isActive": .bool(isActive),
            "isVertical": .bool(member.isVertical),
            "endpoint": .string(baseEndpoint ?? ""),
            "isSpeaking": .bool(member.isSpeaking),
            "mutedByYou": .bool(mutedByYou),
            "speakingBlob": .bool(member.isSpeaking && !mutedByYou),
            "audioLevel": .double(Double(audioLevel)),
            "activityColor": .string(activityColor),
            "statusText": .string(statusText),
            "statusColor": .string(statusColor),
            "volumeText": .string(volumeText),
            "volumeColor": .string(volumeColor),
            "statusIcons": .list(statusIcons.map { .string($0) }),
            "videoBoxIcons": .list(videoBoxIcons.map { .string($0) }),
            "buttonIcon": .string(buttonIcon),
            "canManageAction": .bool(canManageAction),
            "canInviteAction": .bool(canInviteAction),
            "badge": .string(badge),
            "mark": .string(mark),
            "markWidth": .int(markWidth),
            "drawLine": .bool(drawLine),
        ])
    }
}

private final class GroupCallImageSource: LoomImageSource {
    private let avatars: LoomPeerAvatars
    private let fallback: LoomImageSource?
    private weak var context: (any AccountContextProtocol)?
    private var reactions: AvailableReactions?
    private var reactionFiles: [Int64: TelegramMediaFile] = [:]

    init(avatars: LoomPeerAvatars, context: any AccountContextProtocol, fallback: LoomImageSource?) {
        self.avatars = avatars
        self.context = context
        self.fallback = fallback
    }

    func updateReactions(_ reactions: AvailableReactions?) {
        guard self.reactions != reactions else { return }
        self.reactions = reactions
        reactionFiles = [:]
        for reaction in reactions?.reactions ?? [] {
            let file = reaction.centerAnimation?._parse() ?? reaction.selectAnimation._parse()
            reactionFiles[file.fileId.id] = file
        }
    }

    func handles(_ name: String) -> Bool {
        name == GroupCallSpeakRim.name || avatars.handles(name)
    }

    func appliesTransforms(_ name: String) -> Bool {
        name != GroupCallSpeakRim.name && avatars.appliesTransforms(name)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name == GroupCallSpeakRim.name {
            update(GroupCallSpeakRim.image(scale: scale), false)
            return nil
        }
        return avatars.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        avatars.loadImage(name, size: size, scale: scale, options: options, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        guard let context, let fileID = Int64(id) else {
            return fallback?.inlineMedia(id, size: size, tint: tint)
        }
        let sticker = InlineStickerItemLayer(
            account: context.account,
            inlinePacksContext: context.inlinePacksContext,
            emoji: .init(fileId: fileID, file: reactionFiles[fileID], emoji: ""),
            size: size,
            playPolicy: .onceEnd,
            textColor: NSColor(cgColor: tint) ?? .white
        )
        sticker.isPlayable = false
        return GroupCallMessageEmoji(sticker)
    }
}

private final class GroupCallMessageEmoji: LoomInlineMedia {
    private let sticker: InlineStickerItemLayer
    var layer: CALayer { sticker }

    init(_ sticker: InlineStickerItemLayer) {
        self.sticker = sticker
    }

    func setPlayable(_ playable: Bool) {
        sticker.isPlayable = playable
    }

    func hosted(in view: NSView?) {
        sticker.superview = view
    }
}

private final class GroupCallPassthroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

private final class GroupCallVideoControl: LoomNativeControl {
    private let container = GroupCallPassthroughView()
    private weak var session: GroupCallLoomSession?
    private weak var attachedVideo: GroupVideoView?
    private var mode: GroupCallUIState.ActiveVideo.Mode
    private var endpointId: String

    var view: NSView { container }

    init(source: String, session: GroupCallLoomSession) {
        self.session = session
        let parts = source.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        self.mode = parts.count > 1 && parts[1] == "list" ? .list : .main
        self.endpointId = parts.count > 2 ? String(parts[2]) : ""
        container.wantsLayer = true
        container.layer?.zPosition = -1
        container.layer?.cornerRadius = 20
        container.layer?.masksToBounds = true
        container.layer?.backgroundColor = GroupCallTheme.membersColor.cgColor
        attachIfAvailable()
    }

    func attachIfAvailable() {
        guard let session else { return }
        let videoView = session.videoViewForHosting(endpointId: endpointId, mode: mode)
        if attachedVideo !== videoView {
            attachedVideo?.removeFromSuperview()
            attachedVideo = videoView
            if let videoView {
                videoView.layer?.removeAllAnimations()
                videoView.frame = container.bounds
                container.addSubview(videoView)
                videoView.updateLayout(size: container.bounds.size, transition: .immediate)
            }
        }
        if let videoView = attachedVideo {
            let isFullScreen = session.currentUIState?.isFullScreen ?? false
            videoView.gravity = mode == .list ? .resizeAspectFill : (isFullScreen ? .resizeAspect : .resizeAspectFill)
            videoView.frame = container.bounds
            videoView.updateLayout(size: container.bounds.size, transition: .immediate)
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let source = element.style.image
        let parts = source.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        mode = parts.count > 1 && parts[1] == "list" ? .list : .main
        endpointId = parts.count > 2 ? String(parts[2]) : ""
        container.layer?.zPosition = -1
        attachIfAvailable()
    }

    func frame(for rect: CGRect) -> CGRect {
        if let attachedVideo {
            attachedVideo.frame = CGRect(origin: .zero, size: rect.size)
            attachedVideo.updateLayout(size: rect.size, transition: .immediate)
        }
        return rect
    }
}

private final class GroupCallReactionsHostView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool {
        true
    }
}

private final class GroupCallReactionsControl: LoomNativeControl {
    private let container = GroupCallReactionsHostView(frame: NSMakeRect(0, 0, 350, 50))
    private let disposable = MetaDisposable()
    private weak var session: GroupCallLoomSession?

    var view: NSView { container }

    init(session: GroupCallLoomSession) {
        self.session = session
        load()
    }

    deinit {
        disposable.dispose()
    }

    private func load() {
        guard let session, let window = session.window else { return }
        let context = session.data.call.accountContext
        let builtin = GroupCallScreenUIHooks.shared.availableReactionsState(context)
        let topReactions: Signal<[RecentReactionItem], NoError> = GroupCallScreenUIHooks.shared.emojiesReactions(context, 100) |> map { view in
            var topItems: [RecentReactionItem] = []
            for orderedView in view.orderedItemListsViews where orderedView.collectionId == Namespaces.OrderedItemList.CloudTopReactions {
                for item in orderedView.items {
                    if let parsed = item.contents.get(RecentReactionItem.self) {
                        topItems.append(parsed)
                    }
                }
            }
            return topItems.filter { value in
                if context.isPremium { return true }
                if case .custom = value.content { return false }
                return true
            }
        }
        let signal = combineLatest(queue: .mainQueue(), builtin, topReactions) |> take(1)
        disposable.set(signal.start(next: { [weak self, weak session, weak window] builtin, reactions in
            guard let self, let session, let window else { return }
            let enabled = builtin?.enabled ?? []
            var available: [ContextReaction] = reactions.compactMap { value in
                switch value.content {
                case let .builtin(emoji):
                    if let generic = enabled.first(where: { reaction in
                        switch reaction.value {
                        case let .builtin(value):
                            return value == emoji
                        default:
                            return emoji.isEmpty
                        }
                    }) {
                        return .builtin(
                            value: generic.value,
                            staticFile: generic.staticIcon._parse(),
                            selectFile: generic.selectAnimation._parse(),
                            appearFile: generic.appearAnimation._parse(),
                            isSelected: false
                        )
                    }
                    return nil
                case let .custom(file):
                    let parsed = file._parse()
                    return .custom(value: .custom(parsed.fileId.id), fileId: parsed.fileId.id, parsed, isSelected: false)
                case .stars:
                    return nil
                }
            }
            guard !available.isEmpty else { return }
            available = Array(available.prefix(7))
            let width = GroupCallScreenUIHooks.shared.reactionsListWidth(available.count, 7, true)
            let rect = NSMakeRect(0, 0, width + 20, 60)
            var reacted = false
            let close: () -> Void = { [weak session] in
                if !reacted {
                    session?.setMessageInputOpen(false, call: nil)
                }
            }
            let reveal: ((NSView & StickerFramesCollector) -> Void) = { [weak session, weak window] collector in
                guard let window else { return }
                AppActions.perform(.groupCallShowReactionsWindow, context, (
                    context.peerId,
                    { sticker, fromRect in
                        let parsed = sticker.file._parse()
                        let item: UpdateMessageReaction
                        if let bundle = parsed.stickerText {
                            item = .builtin(bundle)
                        } else {
                            item = .custom(fileId: parsed.fileId.id, file: parsed)
                        }
                        reacted = true
                        session?.sendReaction(GroupCallReactionAction(item: item, fromRect: fromRect))
                    },
                    close,
                    TelegramThemeHooks.shared.darkAppearance(),
                    "",
                    window,
                    collector
                ))
            }
            guard let view = AppActions.perform(.groupCallMakeReactionsListView, context, (
                rect,
                available,
                { value, _, fromRect in
                    reacted = true
                    let update: UpdateMessageReaction
                    switch value {
                    case let .custom(fileId):
                        update = .custom(fileId: fileId, file: nil)
                    case let .builtin(emoji):
                        update = .builtin(emoji)
                    case .stars:
                        update = .stars
                    }
                    session.sendReaction(GroupCallReactionAction(item: update, fromRect: fromRect))
                },
                reveal,
                TelegramThemeHooks.shared.darkAppearance(),
                window
            )) else { return }
            self.container.addSubview(view)
            view.layer?.animateScaleSpring(from: 0.1, to: 1, duration: 0.2)
            view.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
        }))
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

public final class GroupCallLoomSession: NSObject {
    public let data: GroupCallUIController.UIData
    public var disableSounds: Bool = false

    weak var window: Window?
    private weak var originView: NSView?
    private let avatars: LoomPeerAvatars
    private let imageSource: GroupCallImageSource
    private let initialSize: NSSize
    private let screenSleep = ScreenSleepAssertion(reason: "Group Call")
    private var screenSleepDisabled = false
    private var started = false
    private var stopped = false

    private let disposable = MetaDisposable()
    private let pushToTalkDisposable = MetaDisposable()
    private let requestPermissionDisposable = MetaDisposable()
    private let actionsDisposable = DisposableSet()
    private let invitationFailureDisposable = MetaDisposable()
    private let connectingDisposable = MetaDisposable()
    private let captionsDisposable = MetaDisposable()
    private let audioLevelsDisposable = MetaDisposable()

    private var pushToTalk: PushToTalk?
    private var pushToTalkIsActive = false
    private var captions: CallCaptionsSession?
    fileprivate let captionPresentation = CallCaptionPresentation()
    private var statusBar: GroupCallStatusBar?
    private var messageEmojiPicker: LoomScreenController?
    private var messageEmojiAnchor: Control?
    private var pendingReactionFlights: [GroupCallUIState.Messages.NextMessageAction] = []
    private var messagePresentations: [Int: GroupCallMessagePresentation] = [:]
    private weak var sharing: (any GroupCallDesktopCapturerPicker)?

    private var invitationFailures = ConferenceInvitationFailureBatch()
    private var latestInvitationLink: String?
    private var acceptsInvitationErrors = true
    private var askedForSpeak = false
    private var lastMessageTimestamp: Int32?
    private var markWasScheduled: Bool? = false
    private var requestedVideoSources = Set<String>()
    private var videoViews: [(DominantVideo, GroupCallUIState.ActiveVideo.Mode, GroupVideoView)] = []

    private let sizePromise: ValuePromise<NSSize>
    private let isFullScreenPromise: ValuePromise<Bool>
    private let showConferenceKeyPromise = ValuePromise(false, ignoreRepeated: true)
    private let dominantSpeakerSignal = ValuePromise(GroupCallUIState.PinnedData(), ignoreRepeated: true)
    private let dominantSpeakerValue = Atomic(value: GroupCallUIState.PinnedData())
    private let hideParticipantsValue = Atomic(value: false)
    private let hideParticipantsPromise = Promise(false)
    private let unsyncVolumesPromise = ValuePromise<[PeerId: Int32]>([:])
    private let activeVideoViewsValue = Atomic(value: GroupCallActiveVideos(set: [], index: Int.max))
    private let activeVideoViewsPromise = Promise(GroupCallActiveVideos(set: [], index: Int.max))
    private let messagesStateValue = Atomic(value: GroupCallUIState.Messages())
    private let messagesStatePromise = ValuePromise<GroupCallUIState.Messages>(.init())
    private let displayedRaisedHandsPromise = ValuePromise<Set<PeerId>>([], ignoreRepeated: true)
    private let displayedRaisedHands = Atomic(value: Set<PeerId>())
    private var raisedHandDisplayDisposables: [PeerId: Disposable] = [:]
    private let tooltipsValue = Atomic(value: GroupCallTooltips.initialValue)
    private let tooltipsPromise = ValuePromise(GroupCallTooltips.initialValue, ignoreRepeated: true)
    private let callStatePromise = ValuePromise<GroupCallUIState>(ignoreRepeated: true)

    private var currentSize: NSSize
    private(set) var currentUIState: GroupCallUIState?
    private var windowPinned = false
    private var controlsHidden = false
    private var captionsState = CallCaptionsState(status: .off)
    private var myAudioLevel: Float = 0
    private var peerAudioLevels: [PeerId: Float] = [:]

    private var idleTimer: SwiftSignalKit.Timer?
    private var scheduleTimer: SwiftSignalKit.Timer?
    private var noStreamTimer: SwiftSignalKit.Timer?

    private var subscribers: [Int: (Value) -> Void] = [:]
    private var nextSubscriberId = 0
    private let videoControls = NSHashTable<GroupCallVideoControl>.weakObjects()
    private let speakLayers = NSHashTable<GroupCallSpeakIconLayer>.weakObjects()
    private let actionLayers = NSHashTable<GroupCallActionIconLayer>.weakObjects()

    fileprivate init(data: GroupCallUIController.UIData, initialSize: NSSize, window: Window?, avatars: LoomPeerAvatars, imageSource: GroupCallImageSource) {
        self.data = data
        self.initialSize = initialSize
        self.currentSize = initialSize
        self.window = window
        self.avatars = avatars
        self.imageSource = imageSource
        self.sizePromise = ValuePromise(initialSize, ignoreRepeated: true)
        self.isFullScreenPromise = ValuePromise(initialSize.width >= GroupCallTheme.fullScreenThreshold, ignoreRepeated: true)
        super.init()
    }

    deinit {
        stop()
    }

    func subscribe(origin: NSView?, update: @escaping (Value) -> Void) -> () -> Void {
        nextSubscriberId += 1
        let id = nextSubscriberId
        subscribers[id] = update
        if let origin {
            originView = origin
            if window == nil {
                window = origin.window as? Window
            }
        }
        startIfNeeded()
        publishCurrent()
        return { [weak self] in
            guard let self else { return }
            self.subscribers.removeValue(forKey: id)
            if self.subscribers.isEmpty {
                self.stop()
            }
        }
    }

    func makeSpeakIconLayer() -> LoomHostedLayer {
        let layer = GroupCallSpeakIconLayer()
        if let state = currentUIState {
            layer.sync(state)
        }
        speakLayers.add(layer)
        return layer
    }

    func makeActionIconLayer(_ icon: GroupCallActionIcon) -> LoomHostedLayer {
        let layer = GroupCallActionIconLayer(icon: icon)
        if let state = currentUIState {
            layer.sync(state, animated: false)
        }
        actionLayers.add(layer)
        return layer
    }

    func makeVideoControl(source: String) -> LoomNativeControl {
        let control = GroupCallVideoControl(source: source, session: self)
        videoControls.add(control)
        return control
    }

    func makeReactionsControl() -> LoomNativeControl {
        GroupCallReactionsControl(session: self)
    }

    func videoViewForHosting(endpointId: String, mode: GroupCallUIState.ActiveVideo.Mode) -> GroupVideoView? {
        guard let (video, _, view) = videoViews.first(where: { $0.0.endpointId == endpointId && $0.1 == mode }) else {
            return nil
        }
        let state = currentUIState
        let localParticipant = state?.myPeer
        let isMainVideo = mode == .main
        let isLocalScreencast = video.mode == .screencast
            && localParticipant?.peer.id == video.peerId
            && localParticipant?.presentationEndpoint == endpointId
        view.updateScreencastCoverage(
            isMainVideo: isMainVideo,
            isLocalScreencast: isLocalScreencast,
            sourceDeviceId: isMainVideo && isLocalScreencast ? state?.state.sources.screencast?.deviceIdKey() : nil
        )
        return view
    }

    private func resolvedWindow(_ call: LoomCall?) -> Window? {
        if let origin = call?.origin as? NSView, let w = origin.window as? Window {
            return w
        }
        if let w = originView?.window as? Window {
            return w
        }
        return window
    }

    private func updateTooltips(_ f: (GroupCallTooltips) -> GroupCallTooltips) {
        tooltipsPromise.set(tooltipsValue.modify(f))
    }

    private func updateDominant(_ f: (GroupCallUIState.PinnedData) -> GroupCallUIState.PinnedData) {
        dominantSpeakerSignal.set(dominantSpeakerValue.modify(f))
    }

    private func updateHideParticipants(_ f: (Bool) -> Bool) {
        hideParticipantsPromise.set(.single(hideParticipantsValue.modify(f)))
    }

    private func updateActiveVideoViews(_ f: @escaping (GroupCallActiveVideos) -> GroupCallActiveVideos) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let updated = self.activeVideoViewsValue.modify(f)
            self.activeVideoViewsPromise.set(.single(updated))
        }
    }

    private func updateMessagesState(_ f: (GroupCallUIState.Messages) -> GroupCallUIState.Messages) {
        messagesStatePromise.set(messagesStateValue.modify(f))
    }

    private func startIfNeeded() {
        guard !started, !stopped else { return }
        started = true

        setupCaptions()
        setupInvitations()
        setupVideoPipeline()
        setupStatePipeline()
        setupPushToTalkAndSounds()
        setupPermissions()
        setupStatusBar()
        setupWindowHandlers()
    }

    private func stop() {
        guard !stopped else { return }
        stopped = true
        acceptsInvitationErrors = false
        captionsDisposable.dispose()
        captions?.setEnabled(false)
        captions = nil
        captionPresentation.clear()
        invitationFailureDisposable.dispose()
        _ = invitationFailures.take()
        data.call.setSuspendVideoChannelRequests(true)
        disposable.dispose()
        pushToTalkDisposable.dispose()
        requestPermissionDisposable.dispose()
        actionsDisposable.dispose()
        connectingDisposable.dispose()
        audioLevelsDisposable.dispose()
        for (_, d) in raisedHandDisplayDisposables {
            d.dispose()
        }
        raisedHandDisplayDisposables.removeAll()
        sharing?.orderOutPicker()
        idleTimer?.invalidate()
        idleTimer = nil
        scheduleTimer?.invalidate()
        scheduleTimer = nil
        noStreamTimer?.invalidate()
        noStreamTimer = nil
        statusBar = nil
        closeMessageEmoji()
        pendingReactionFlights.removeAll()
        messagePresentations.removeAll()
        pushToTalk = nil
        if screenSleepDisabled {
            screenSleepDisabled = false
            _ = screenSleep.enableScreenSleep()
        }
        if let window {
            window.removeAllHandlers(for: self)
        }
        NotificationCenter.default.removeObserver(self)
    }

    private func setupCaptions() {
        let call = data.call
        guard CallCaptionsService.isAvailable, !call.isStream else { return }
        let captions = CallCaptionsSession(account: call.account, peerId: call.peerId, presentation: .latestBySpeaker, setAudioHandler: { [weak call] handler in
            call?.setIncomingAudioHandler(handler)
        })
        self.captions = captions
        var restored = false
        captionsDisposable.set((combineLatest(captions.isAvailable, captions.state) |> deliverOnMainQueue).start(next: { [weak self, weak captions] available, state in
            guard let self, let captions else { return }
            if available, !restored {
                restored = true
                DispatchQueue.main.async { [weak captions] in
                    captions?.restoreSaved()
                }
            }
            self.captionsState = state
            if state.status != .active || state.lines.isEmpty {
                self.captionPresentation.clear()
            }
            self.publishCurrent()
        }))
    }

    private func setupInvitations() {
        actionsDisposable.add((data.call.inviteLinks |> deliverOnMainQueue).start(next: { [weak self] links in
            self?.latestInvitationLink = links?.listenerLink
        }))
        actionsDisposable.add((data.call.invitationErrors |> deliverOnMainQueue).start(next: { [weak self] error in
            guard let self, self.acceptsInvitationErrors else { return }
            switch error {
            case let .privacy(peer):
                if let peer {
                    self.invitationFailures.append(peer)
                    self.invitationFailureDisposable.set((Signal<Void, NoError>.single(()) |> delay(0.5, queue: .mainQueue())).start(next: { [weak self] in
                        self?.presentInvitationFailures()
                    }))
                } else if let window = self.resolvedWindow(nil) {
                    alert(for: window, info: L.unscoped.unknownError)
                }
            case .generic:
                if let window = self.resolvedWindow(nil) {
                    alert(for: window, info: L.unscoped.unknownError)
                }
            }
        }))
    }

    private func presentInvitationFailures() {
        let peers = invitationFailures.take()
        guard acceptsInvitationErrors, !peers.isEmpty, let window = resolvedWindow(nil) else { return }
        let names = peers.map { $0._asPeer().compactDisplayTitle }.joined(separator: ", ")
        let information = L.call.privacyErrorMessage(names)
        guard let link = latestInvitationLink, !link.isEmpty else {
            alert(for: window, info: information)
            return
        }
        verifyAlert(
            for: window,
            information: information,
            ok: L.groupCall.inviteLinksShareLink,
            cancel: L.modal.cancel,
            successHandler: { [weak self, weak window] _ in
                guard let self, self.acceptsInvitationErrors, let window, !GroupCallScreenUIHooks.shared.isCallActionBlockedByPasscodeLock(window) else { return }
                if let controller = AppActions.perform(.groupCallMakeShareLinkModal, self.data.call.accountContext, (link, TelegramThemeHooks.shared.darkAppearance(), Set(peers.map { $0.id }))) ?? nil {
                    showModal(with: controller, for: window)
                }
            },
            presentation: TelegramThemeHooks.shared.darkAppearance()
        )
    }

    private func setupVideoPipeline() {
        let call = data.call
        call.mustStopVideo = { [weak self] in
            guard let self else { return }
            self.data.call.toggleVideoFailed(failed: true)
            self.cancelShareVideo()
            if let window = self.resolvedWindow(nil) {
                showCallTextNotice(for: window, text: L.voiceChat.tooltipVideoFailed)
            }
            delay(0.2, closure: { [weak self] in
                self?.data.call.toggleVideoFailed(failed: false)
            })
        }
        call.mustStopSharing = { [weak self] in
            guard let self else { return }
            self.data.call.toggleVideoFailed(failed: true)
            self.cancelShareScreencast()
            if let window = self.resolvedWindow(nil) {
                showCallTextNotice(for: window, text: L.voiceChat.tooltipScreencastFailed)
            }
            delay(0.2, closure: { [weak self] in
                self?.data.call.toggleVideoFailed(failed: false)
            })
        }

        let tick: Signal<Bool, NoError> = (.single(true) |> then(.single(true) |> delay(1.0, queue: .mainQueue()))) |> restart
        let videoData = combineLatest(
            queue: .mainQueue(),
            call.members,
            dominantSpeakerSignal.get(),
            isFullScreenPromise.get(),
            call.joinAsPeerIdValue,
            call.stateVersion |> filter { $0 > 0 } |> take(1),
            sizePromise.get(),
            tick,
            call.state
        )

        actionsDisposable.add(videoData.start(next: { [weak self] members, dominant, isFullScreen, accountId, _, size, _, state in
            guard let self else { return }
            let videoSources = state.sources
            var participants = members?.participants ?? []
            let types = GroupCallUIState.ActiveVideo.allModes

            if let idx = participants.firstIndex(where: { $0.id == .peer(accountId) }) {
                if let presentationEndpointId = state.presentationEndpointId, participants[idx].presentationDescription == nil {
                    participants[idx].presentationDescription = .init(endpointId: presentationEndpointId, ssrcGroups: [], audioSsrc: nil, isPaused: false)
                }
            }

            let mainMember = participants.first(where: { $0.id == .peer(accountId) })
            let videoMembers = participants.filter { $0.videoEndpointId != nil || $0.presentationEndpointId != nil }

            let videoAreaSize: NSSize
            if let currentUIState = self.currentUIState {
                videoAreaSize = GroupCallLoomLibrary.videoContainerSize(for: currentUIState, windowSize: size)
            } else {
                videoAreaSize = NSMakeSize(max(120, size.width - 40), max(200, size.height - 380))
            }
            let tiles = tileViews(videoMembers.count, isFullscreen: isFullScreen, frameSize: videoAreaSize)
            let selectBest = videoMembers.filter { $0.id != .peer(accountId) }.count == 1

            var items: [PresentationGroupCallRequestedVideo] = []
            for (i, member) in videoMembers.enumerated() {
                let tileQuality = i < tiles.count ? tiles[i].bestQuality : .medium
                var videoQuality: PresentationGroupCallRequestedVideo.Quality = selectBest ? .full : tileQuality
                var screencastQuality: PresentationGroupCallRequestedVideo.Quality = selectBest ? .full : tileQuality

                var dominantId = dominant.permanent ?? dominant.focused?.id
                let hasDominant = participants.contains(where: { $0.videoEndpointId == dominantId || $0.presentationEndpointId == dominantId })
                if !hasDominant {
                    dominantId = nil
                }
                if let dominantId {
                    if dominantId == member.videoEndpointId || dominantId == member.presentationEndpointId {
                        videoQuality = .full
                        screencastQuality = .full
                    } else {
                        videoQuality = .thumbnail
                        screencastQuality = .thumbnail
                    }
                }

                var minVideo: PresentationGroupCallRequestedVideo.Quality = .thumbnail
                if state.isStream {
                    videoQuality = .full
                    screencastQuality = .full
                    minVideo = .full
                }
                if let item = member.requestedVideoChannel(minQuality: minVideo, maxQuality: videoQuality) {
                    items.append(item)
                }

                var minScreencast: PresentationGroupCallRequestedVideo.Quality = .thumbnail
                var maxScreencast = screencastQuality
                if maxScreencast == .medium {
                    maxScreencast = .full
                }
                if maxScreencast == .full {
                    minScreencast = .full
                }
                if let item = member.requestedPresentationVideoChannel(minQuality: minScreencast, maxQuality: maxScreencast) {
                    items.append(item)
                }
            }

            var validSources = Set<String>()
            for item in items {
                let endpointId = item.endpointId
                let member = participants.first(where: { participant in
                    if participant.id == .peer(accountId), !state.isStream {
                        if participant.videoEndpointId == endpointId {
                            return videoSources.video != nil
                        }
                        if participant.presentationEndpointId == endpointId {
                            return videoSources.screencast != nil
                        }
                    }
                    return participant.videoEndpointId == endpointId || participant.presentationEndpointId == endpointId
                })
                if let member {
                    validSources.insert(endpointId)
                    if !self.requestedVideoSources.contains(endpointId) {
                        self.requestedVideoSources.insert(endpointId)
                        let isScreencast = member.presentationEndpointId == endpointId
                        let videoMode: VideoSourceMacMode = isScreencast ? .screencast : .video
                        let takeVideoMode: GroupCallVideoMode = isScreencast && member.id == .peer(accountId) ? .screencast : .video

                        for type in endpointId == DominantVideo.streamEndpoint && state.isStream ? [GroupCallUIState.ActiveVideo.Mode.main] : types {
                            self.data.call.makeVideoView(endpointId: endpointId, videoMode: takeVideoMode, completion: { [weak self] videoView in
                                guard let self, let videoView else { return }
                                let wrapped = GroupVideoView(videoView: videoView)
                                switch type {
                                case .main:
                                    videoView.setVideoContentMode(.resizeAspect)
                                case .list, .profile:
                                    videoView.setVideoContentMode(.resizeAspectFill)
                                }
                                if let peer = member.peer?._asPeer() {
                                    self.videoViews.append((DominantVideo(peer.id, endpointId, videoMode, nil), type, wrapped))
                                    self.updateActiveVideoViews { current in
                                        var current = current
                                        current.set.append(.init(endpointId: endpointId, mode: type, index: current.index))
                                        current.index -= 1
                                        return current
                                    }
                                    DispatchQueue.main.async { [weak self] in
                                        self?.reattachVideoControls()
                                    }
                                }
                            })
                        }
                    }
                }
            }

            for i in (0 ..< self.videoViews.count).reversed() {
                if !validSources.contains(self.videoViews[i].0.endpointId) {
                    let endpointId = self.videoViews[i].0.endpointId
                    self.videoViews.remove(at: i)
                    self.requestedVideoSources.remove(endpointId)
                    self.updateActiveVideoViews { current in
                        var current = current
                        current.set.removeAll(where: { $0.endpointId == endpointId })
                        return current
                    }
                }
            }

            let filteredItems = items.filter { item in
                if let mainMember {
                    if mainMember.videoEndpointId == item.endpointId || mainMember.presentationEndpointId == item.endpointId {
                        return false
                    }
                }
                return true
            }
            self.data.call.setRequestedVideoList(items: filteredItems)
        }))
    }

    private func reattachVideoControls() {
        for control in videoControls.allObjects {
            control.attachIfAvailable()
        }
    }

    private func setupStatePipeline() {
        let call = data.call
        let account = call.account
        let context = call.accountContext

        actionsDisposable.add(combineLatest(call.messagesState, GroupCallScreenUIHooks.shared.availableReactionsState(context)).start(next: { [weak self] state, reactions in
            self?.updateMessagesState { current in
                var current = current
                current.messages = state.messages.suffix(8)
                current.reactions = reactions
                return current
            }
        }))

        let visibleSignal: Signal<Bool, NoError>
        let fullScreenWindowSignal: Signal<Bool, NoError>
        if let window = resolvedWindow(nil) {
            visibleSignal = window.takeOcclusionState |> map { $0.contains(.visible) } |> distinctUntilChanged
            fullScreenWindowSignal = window.fullScreen
        } else {
            visibleSignal = .single(true)
            fullScreenWindowSignal = .single(false)
        }

        actionsDisposable.add((visibleSignal |> deliverOnMainQueue).start(next: { [weak self] visible in
            self?.data.call.setSuspendVideoChannelRequests(!visible)
            self?.captions?.setSuspended(!visible)
        }))

        let myLevelSignal = combineLatest(visibleSignal, (.single(Float(0)) |> then(call.myAudioLevel)))
            |> map { visible, value -> Float in visible ? value : 0 }
            |> mapToThrottled { value in .single(value) |> delay(0.1, queue: .mainQueue()) }
            |> distinctUntilChanged
            |> deliverOnMainQueue
        let peerLevelsSignal = combineLatest(visibleSignal, call.audioLevels)
            |> map { visible, values -> [PeerId: Float] in
                guard visible else { return [:] }
                var map: [PeerId: Float] = [:]
                for entry in values {
                    map[entry.0] = entry.2
                }
                return map
            }
            |> mapToThrottled { value in .single(value) |> delay(0.1, queue: .mainQueue()) }
            |> deliverOnMainQueue
        audioLevelsDisposable.set(combineLatest(queue: .mainQueue(), myLevelSignal, peerLevelsSignal).start(next: { [weak self] mine, others in
            guard let self else { return }
            self.myAudioLevel = mine
            self.peerAudioLevels = others
            if self.currentUIState != nil {
                self.publishCurrent()
            }
        }))

        let invited: Signal<[(Peer, PresentationGroupCallInvitedPeer)], NoError> = call.invitedPeers |> mapToSignal { invited in
            account.postbox.transaction { transaction -> [(Peer, PresentationGroupCallInvitedPeer)] in
                var peers: [(Peer, PresentationGroupCallInvitedPeer)] = []
                for item in invited {
                    if let peer = transaction.getPeer(item.id) {
                        peers.append((peer, item))
                    }
                }
                return peers
            }
        }

        let joinAsPeer: Signal<(Peer, String?), NoError> = call.joinAsPeerIdValue |> mapToSignal { id in
            account.postbox.peerView(id: id) |> map { view in
                let peer = peerViewMainPeer(view)!
                if let cached = view.cachedData as? CachedChannelData {
                    return (peer, cached.about)
                } else if let cached = view.cachedData as? CachedUserData {
                    return (peer, cached.about)
                } else {
                    return (peer, nil)
                }
            }
        }

        let peerView: Signal<PeerView?, NoError>
        if let peerId = call.peerId {
            peerView = account.postbox.peerView(id: peerId) |> map(Optional.init)
        } else {
            peerView = .single(nil)
        }

        let auxiliary = combineLatest(
            queue: .mainQueue(),
            call.isMuted,
            visibleSignal,
            joinAsPeer,
            unsyncVolumesPromise.get(),
            dominantSpeakerSignal.get(),
            activeVideoViewsPromise.get() |> distinctUntilChanged,
            isFullScreenPromise.get(),
            call.stateVersion,
            hideParticipantsPromise.get(),
            showConferenceKeyPromise.get(),
            call.e2eEncryptionKeyHash,
            messagesStatePromise.get()
        )

        let previousState = Atomic<GroupCallUIState?>(value: nil)
        let initialTimestamp = Date().timeIntervalSince1970

        let stateSignal: Signal<GroupCallUIState, NoError> = combineLatest(
            queue: .mainQueue(),
            call.state,
            call.members,
            .single(Float(0)),
            peerView,
            invited,
            call.summaryState,
            voiceCallSettings(call.sharedContext.accountManager),
            auxiliary,
            displayedRaisedHandsPromise.get(),
            tooltipsPromise.get(),
            fullScreenWindowSignal
        ) |> map { values in
            previousState.modify { previous in
                Self.makeUIState(
                    previous: previous,
                    peerView: values.3,
                    state: values.0,
                    isMuted: values.7.0,
                    invitedPeers: values.4,
                    peerStates: values.1,
                    myAudioLevel: values.2,
                    summaryState: values.5,
                    voiceSettings: values.6,
                    isWindowVisible: values.7.1,
                    accountPeer: values.7.2,
                    unsyncVolumes: values.7.3,
                    pinnedData: values.7.4,
                    hideWantsToSpeak: values.8,
                    isFullScreen: values.7.6,
                    videoSources: values.0.sources,
                    activeVideoViews: values.7.5.set,
                    hideParticipants: values.7.8,
                    tooltips: values.9,
                    version: values.7.7,
                    isStream: values.0.isStream,
                    windowIsFullscreen: values.10,
                    initialTimestamp: initialTimestamp,
                    showConferenceKey: values.7.9,
                    e2eEncryptionKeyHash: values.7.10,
                    messages: values.7.11
                )
            }!
        } |> distinctUntilChanged

        var previousApplied: GroupCallUIState?
        disposable.set((stateSignal |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self else { return }
            if let prev = previousApplied, let mark = self.markWasScheduled, !state.state.canManageCall {
                if !mark {
                    self.markWasScheduled = prev.state.scheduleState != nil && state.state.scheduleState == nil
                }
                if self.markWasScheduled == true {
                    if case .connecting = state.state.networkState {
                        return
                    }
                    self.markWasScheduled = nil
                }
            }

            if previousApplied == nil && !self.screenSleepDisabled {
                self.screenSleepDisabled = true
                _ = self.screenSleep.disableScreenSleep()
            }

            var peersToCache: [Peer] = state.memberDatas.map { $0.peer }
            if let peer = state.peer {
                peersToCache.append(peer)
            }
            for message in state.messages.messages {
                if let author = message.author?._asPeer() {
                    peersToCache.append(author)
                }
            }
            self.avatars.update(peersToCache)
            self.imageSource.updateReactions(state.messages.reactions)
            if previousApplied?.messages.messages != state.messages.messages {
                self.updateMessagePresentations(state.messages.messages)
            }

            let wasMessageInputOpen = previousApplied?.messages.input == true
            self.currentUIState = state
            if !self.controlsCanAutoHide(in: state) {
                self.controlsHidden = false
            }
            self.syncTimers(for: state)
            self.syncToolbarLayers(state, animated: previousApplied != nil)
            self.reattachVideoControls()
            self.publishCurrent()
            if wasMessageInputOpen != state.messages.input {
                if state.messages.input {
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.messagesStateValue.with({ $0.input }) else { return }
                        (self.originView as? LoomView)?.handle("focusMessageInput")
                    }
                } else {
                    self.closeMessageEmoji()
                }
            }

            self.checkRaiseHand(state)
            self.applyTooltipsAndSounds(previousApplied, state)
            self.checkVideo(previousApplied, state)
            self.pinUpdater(previousApplied, state)
            self.animateSentReactions(previousApplied, state)

            previousApplied = state
            self.callStatePromise.set(state)
        }))
    }

    private func syncTimers(for state: GroupCallUIState) {
        if state.state.scheduleTimestamp != nil {
            if scheduleTimer == nil {
                let timer = SwiftSignalKit.Timer(timeout: 0.5, repeat: true, completion: { [weak self] in
                    self?.publishCurrent()
                }, queue: .mainQueue())
                scheduleTimer = timer
                timer.start()
            }
        } else {
            scheduleTimer?.invalidate()
            scheduleTimer = nil
        }

        let needsNoStreamTimer = state.state.scheduleState == nil && state.isStream && state.videoActive(.main).isEmpty && state.peer != nil && (Date().timeIntervalSince1970 - state.initialTimestamp <= 10)
        if needsNoStreamTimer {
            if noStreamTimer == nil {
                let remaining = max(0.5, 10.2 - (Date().timeIntervalSince1970 - state.initialTimestamp))
                let timer = SwiftSignalKit.Timer(timeout: remaining, repeat: false, completion: { [weak self] in
                    self?.noStreamTimer = nil
                    self?.publishCurrent()
                }, queue: .mainQueue())
                noStreamTimer = timer
                timer.start()
            }
        } else {
            noStreamTimer?.invalidate()
            noStreamTimer = nil
        }
    }

    private func syncToolbarLayers(_ state: GroupCallUIState, animated: Bool) {
        for layer in speakLayers.allObjects {
            layer.sync(state)
        }
        for layer in actionLayers.allObjects {
            layer.sync(state, animated: animated)
        }
    }

    private func publishCurrent() {
        guard let state = currentUIState else { return }
        let config = GroupCallsConfig(data.call.accountContext.appConfiguration)
        let conferenceLimit: Int32 = data.call.accountContext.appConfiguration.getGeneralValue("conference_call_size_limit", orElse: 10)
        let messageLimit = Int(data.call.accountContext.appConfiguration.getGeneralValue("group_call_message_length_limit", orElse: 128))
        let record = GroupCallLoomLibrary.makeRecord(
            state: state,
            size: currentSize,
            videoLimit: config.videoLimit,
            conferenceLimit: conferenceLimit,
            messageLimit: messageLimit,
            windowPinned: windowPinned,
            controlsHidden: controlsHidden,
            captionsState: captionsState,
            myAudioLevel: myAudioLevel,
            peerAudioLevels: peerAudioLevels,
            formattedMessageSpans: { messagePresentations[$0]?.spans }
        )
        for (_, update) in subscribers {
            update(record)
        }
    }

    private func setupPushToTalkAndSounds() {
        guard let window = resolvedWindow(nil) else { return }
        let account = data.call.account
        pushToTalk = PushToTalk(sharedContext: data.call.sharedContext, window: window)
        var connectedMusicPlayed = false
        let connecting = connectingDisposable

        pushToTalkDisposable.set(combineLatest(queue: .mainQueue(), data.call.state, data.call.isMuted, data.call.canBeRemoved).start(next: { [weak self] state, isMuted, canBeRemoved in
            let disableSounds = self?.disableSounds ?? true
            switch state.networkState {
            case .connected:
                if !connectedMusicPlayed && !disableSounds {
                    SoundEffectPlay.play(postbox: account.postbox, name: "call up")
                    connectedMusicPlayed = true
                }
                if canBeRemoved, connectedMusicPlayed && !disableSounds {
                    SoundEffectPlay.play(postbox: account.postbox, name: "call down")
                }
                connecting.set(nil)
            case .connecting:
                if state.scheduleTimestamp == nil {
                    connecting.set((Signal<Void, NoError>.single(()) |> delay(3.0, queue: .mainQueue()) |> restart).start(next: {
                        SoundEffectPlay.play(postbox: account.postbox, name: "reconnecting")
                    }))
                } else {
                    connecting.set(nil)
                }
            }

            self?.pushToTalk?.update = { [weak self] mode in
                guard let self else { return }
                let event: PushToTalkEvent
                switch mode {
                case .speaking: event = .speaking
                case .waiting: event = .waiting
                case .toggle: event = .toggle
                }
                let transition = pushToTalkTransition(
                    event,
                    isConnected: state.networkState == .connected,
                    isMuted: isMuted,
                    canUnmute: state.muteState?.canUnmute,
                    isActive: self.pushToTalkIsActive
                )
                if let action = transition.action {
                    self.data.call.setIsMuted(action: action)
                }
                self.pushToTalkIsActive = transition.isActive
            }
        }))
    }

    private func setupPermissions() {
        let alertPermission: () -> Void = { [weak self] in
            guard let window = self?.resolvedWindow(nil) else { return }
            verifyAlert_button(
                for: window,
                information: L.voiceChat.requestAccess,
                ok: L.modal.ok,
                cancel: "",
                option: L.requestAcces.errorConirmSettings,
                successHandler: { result in
                    if result == .thrid {
                        GroupCallScreenUIHooks.shared.openMicrophoneSystemSettings()
                    }
                },
                presentation: TelegramThemeHooks.shared.darkAppearance()
            )
        }

        data.call.permissions = { [weak self] action, completion in
            switch action {
            case .unmuted, .muted(isPushToTalkActive: true):
                let hasMicroPermission: Bool
                if #available(macOS 10.14, *) {
                    hasMicroPermission = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
                } else {
                    hasMicroPermission = true
                }
                if hasMicroPermission {
                    completion(true)
                } else {
                    self?.requestPermissionDisposable.set(GroupCallScreenUIHooks.shared.requestMicrophonePermission().start(next: { permission in
                        completion(false)
                        if !permission {
                            alertPermission()
                        }
                    }))
                }
            default:
                self?.requestPermissionDisposable.set(nil)
                completion(true)
            }
        }
    }

    private func setupStatusBar() {
        let arguments = GroupCallUIArguments(
            shareSource: { [weak self] mode, takeFirst in self?.shareSource(mode, takeFirst: takeFirst, call: nil) },
            cancelShareScreencast: { [weak self] in self?.cancelShareScreencast() },
            cancelShareVideo: { [weak self] in self?.cancelShareVideo() }
        )
        statusBar = GroupCallStatusBar(callStatePromise.get() |> deliverOnMainQueue, arguments: arguments, sharedContext: data.call.sharedContext)
    }

    private func setupWindowHandlers() {
        if let originView {
            originView.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleFrameChanged(_:)),
                name: NSView.frameDidChangeNotification,
                object: originView
            )
            updateSize(originView.frame.size)
        }

        guard let window = resolvedWindow(nil) else { return }
        windowPinned = window.level == .popUpMenu

        let launchIdleTimer: () -> Void = { [weak self] in
            let timer = SwiftSignalKit.Timer(timeout: 2.0, repeat: false, completion: { [weak self] in
                self?.idleHide()
            }, queue: .mainQueue())
            self?.idleTimer?.invalidate()
            self?.idleTimer = timer
            timer.start()
        }

        window.set(mouseHandler: { [weak self] _ in
            self?.updateMouse(isReal: true)
            launchIdleTimer()
            return .rejected
        }, with: self, for: .mouseMoved, priority: .modal)

        window.set(mouseHandler: { [weak self] _ in
            self?.updateMouse(isReal: true)
            launchIdleTimer()
            return .rejected
        }, with: self, for: .mouseExited, priority: .modal)

        window.set(mouseHandler: { [weak self] event in
            guard let self, event.clickCount == 2, let window = self.resolvedWindow(nil), let contentView = window.contentView else {
                return .rejected
            }
            let location = contentView.convert(event.locationInWindow, from: nil)
            let topY = contentView.isFlipped ? location.y : (contentView.bounds.height - location.y)
            let titleButtons = ["hide-peers-btn", "pin-window-btn", "settings-btn", "recording-dot"]
            let overButton = titleButtons.contains(where: { self.containsMouse(in: $0, window: window) == true })
            if topY >= 0 && topY <= 54 && location.x >= 80 && !overButton {
                window.performZoom(nil)
            }
            return .rejected
        }, with: self, for: .leftMouseUp, priority: .modal)

        window.set(handler: { [weak self] _ in
            guard let self, !self.data.call.isStream else { return .invokeNext }
            if self.currentUIState?.videoSources.video == nil {
                self.shareSource(.video, takeFirst: true, call: nil)
            } else {
                self.cancelShareVideo()
            }
            return .invokeNext
        }, with: self, for: .E, priority: .modal, modifierFlags: [.command])

        window.set(handler: { [weak self] _ in
            guard let self else { return .invokeNext }
            if self.messagesStateValue.with({ $0.input }) {
                self.setMessageInputOpen(false, call: nil)
                return .invoked
            }
            if self.currentUIState?.showConferenceKey == true {
                self.setShowConferenceKey(false)
                return .invoked
            }
            self.focusVideo(nil)
            return .invokeNext
        }, with: self, for: .Escape, priority: .modal)

        func formatMessage(_ reason: InputViewTransformReason) -> (NSEvent) -> KeyHandlerResult {
            { [weak self, weak window] _ in
                guard let self, let window, self.messagesStateValue.with({ $0.input }),
                      let view = self.originView,
                      let input = GroupCallScreenUIHooks.shared.findRichInput(view, "message-input"),
                      window.firstResponder === input.responder else { return .rejected }
                input.applyTransform(reason)
                return .invoked
            }
        }
        window.set(handler: formatMessage(.attribute(TextInputAttributes.bold)), with: self, for: .B, priority: .modal, modifierFlags: [.command])
        window.set(handler: formatMessage(.attribute(TextInputAttributes.italic)), with: self, for: .I, priority: .modal, modifierFlags: [.command])
        window.set(handler: formatMessage(.url), with: self, for: .U, priority: .modal, modifierFlags: [.command])
        window.set(handler: formatMessage(.attribute(TextInputAttributes.underline)), with: self, for: .U, priority: .modal, modifierFlags: [.shift, .command])
        window.set(handler: formatMessage(.attribute(TextInputAttributes.strikethrough)), with: self, for: .X, priority: .modal, modifierFlags: [.shift, .command])
        window.set(handler: formatMessage(.attribute(TextInputAttributes.spoiler)), with: self, for: .P, priority: .modal, modifierFlags: [.shift, .command])
        window.set(handler: formatMessage(.clear), with: self, for: .Backslash, priority: .modal, modifierFlags: [.command])

        window.set(responder: { [weak self] in
            guard let self else { return nil }
            let inputOpen = self.messagesStateValue.with { $0.input }
            let inKey = self.currentUIState?.showConferenceKey == true
            if !inputOpen, !inKey, let state = self.currentUIState, state.state.messagesEnabled?.isEnabled != false {
                self.setMessageInputOpen(true, call: nil)
            }
            return (self.originView as? LoomView)?.textInputResponder(id: "message-input")
        }, with: self, priority: .modal)
    }

    @objc private func handleFrameChanged(_ notification: Notification) {
        guard let view = notification.object as? NSView else { return }
        updateSize(view.frame.size)
    }

    private func updateSize(_ newSize: NSSize) {
        guard newSize.width > 0 && newSize.height > 0, newSize != currentSize else { return }
        currentSize = newSize
        sizePromise.set(newSize)
        isFullScreenPromise.set(newSize.width >= GroupCallTheme.fullScreenThreshold)
        publishCurrent()
    }

    private func updateMouse(isReal: Bool) {
        let hidden = controlsHiddenForPointer(isReal: isReal)
        if hidden != controlsHidden {
            controlsHidden = hidden
            publishCurrent()
        }
    }

    func updateControlsAfterLayout() {
        guard let window = resolvedWindow(nil), originView?.window === window else { return }
        updateMouse(isReal: false)
    }

    private func controlsHiddenForPointer(isReal: Bool) -> Bool {
        guard let window = resolvedWindow(nil), let state = currentUIState, controlsCanAutoHide(in: state) else { return false }
        guard let pointerInVideo = containsMouse(in: "video-area", window: window) else { return controlsHidden }
        if pointerInVideo {
            return isReal && window.isKeyWindow ? false : controlsHidden
        }
        return true
    }

    private func controlsCanAutoHide(in state: GroupCallUIState) -> Bool {
        !state.videoActive(.main).isEmpty && state.state.networkState != .connecting && !state.messages.input && !contextMenuOnScreen()
    }

    private func idleHide() {
        guard let window = resolvedWindow(nil), let state = currentUIState else { return }
        let hidden = controlsCanAutoHide(in: state) && containsMouse(in: "controls-hit-area", window: window) == false
        if hidden != controlsHidden {
            controlsHidden = hidden
            publishCurrent()
        }
    }

    private func containsMouse(in elementID: String, window: Window) -> Bool? {
        guard let view = originView as? LoomView, view.window === window, let element = view.element(id: elementID) else { return nil }
        let location = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return view.bounds.contains(location) && view.rect(of: element).contains(location)
    }

    private func checkRaiseHand(_ state: GroupCallUIState) {
        for member in state.memberDatas {
            if member.isRaisedHand {
                let currentDisplayed = displayedRaisedHands.with { $0 }
                if !currentDisplayed.contains(member.peer.id), raisedHandDisplayDisposables[member.peer.id] == nil {
                    let signal: Signal<Never, NoError> = Signal.complete() |> delay(3.0, queue: .mainQueue())
                    raisedHandDisplayDisposables[member.peer.id] = signal.start(completed: { [weak self] in
                        guard let self else { return }
                        let updated = self.displayedRaisedHands.modify { current in
                            var current = current
                            current.insert(member.peer.id)
                            return current
                        }
                        self.raisedHandDisplayDisposables[member.peer.id] = nil
                        self.displayedRaisedHandsPromise.set(updated)
                    })
                }
            } else {
                raisedHandDisplayDisposables[member.peer.id]?.dispose()
                raisedHandDisplayDisposables[member.peer.id] = nil
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    let updated = self.displayedRaisedHands.modify { current in
                        var current = current
                        current.remove(member.peer.id)
                        return current
                    }
                    self.displayedRaisedHandsPromise.set(updated)
                }
            }
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.displayedRaisedHandsPromise.set(self.displayedRaisedHands.with { $0 })
        }
    }

    private func checkVideo(_ previous: GroupCallUIState?, _ state: GroupCallUIState) {
        if let previous, state.state.muteState?.canUnmute == false || previous.state.myPeerId != state.state.myPeerId {
            if !state.videoSources.isEmpty {
                DispatchQueue.main.async { [weak self] in
                    self?.data.call.disableVideo()
                    self?.data.call.disableScreencast()
                }
            }
        }
    }

    private func applyTooltipsAndSounds(_ previous: GroupCallUIState?, _ state: GroupCallUIState) {
        guard let window = resolvedWindow(nil), case .connected = state.state.networkState else { return }
        let account = data.call.account
        var notifyCanSpeak = false
        var notifyStartRecording = false

        if let previous {
            if previous.state.muteState != state.state.muteState {
                if askedForSpeak, let muteState = state.state.muteState, muteState.canUnmute {
                    notifyCanSpeak = true
                }
            }
            if previous.state.recordingStartTimestamp == nil && state.state.recordingStartTimestamp != nil {
                notifyStartRecording = true
            }
            if !state.videoSources.failed {
                if (previous.videoSources.screencast != nil) != (state.videoSources.screencast != nil) {
                    if state.videoSources.screencast != nil {
                        showCallTextNotice(for: window, text: L.voiceChat.tooltipShareScreen)
                    } else if previous.videoSources.screencast != nil {
                        showCallTextNotice(for: window, text: L.voiceChat.tooltipStopScreen)
                    }
                }
                if (previous.videoSources.video != nil) != (state.videoSources.video != nil) {
                    if state.videoSources.video != nil {
                        showCallTextNotice(for: window, text: L.voiceChat.tooltipShareVideo)
                    } else if previous.videoSources.video != nil {
                        showCallTextNotice(for: window, text: L.voiceChat.tooltipStopVideo)
                    }
                }
            }
        }
        if notifyCanSpeak {
            askedForSpeak = false
            SoundEffectPlay.play(postbox: account.postbox, name: "voip_group_unmuted")
            showCallTextNotice(for: window, text: L.voiceChat.toastYouCanSpeak)
        }
        if notifyStartRecording {
            SoundEffectPlay.play(postbox: account.postbox, name: "voip_group_recording_started")
            showCallTextNotice(for: window, text: L.voiceChat.alertRecording)
        }
    }

    private func pinUpdater(_ previous: GroupCallUIState?, _ state: GroupCallUIState) {
        let presenting = state.memberDatas.filter { $0.presentationEndpoint != nil && $0.peer.id != $0.accountPeerId }
        let prevPresenting = previous?.memberDatas.filter { $0.presentationEndpoint != nil && $0.peer.id != $0.accountPeerId } ?? []
        var current = previous?.dominantSpeaker

        if presenting.count != prevPresenting.count {
            var candidates: [PeerGroupCallData] = []
            if presenting.count > prevPresenting.count {
                candidates = presenting.filter { value in
                    !prevPresenting.contains(where: { $0.peer.id == value.peer.id })
                }
            } else if current != nil {
                if !presenting.contains(where: { $0.presentationEndpoint == current?.endpointId }), let first = presenting.first {
                    candidates.append(first)
                }
            }
            candidates = candidates.filter { member in
                guard let endpoint = member.presentationEndpointId else { return false }
                return !state.pinnedData.excludePins.contains(endpoint)
            }
            if let first = candidates.first, let endpoint = first.presentationEndpointId {
                current = DominantVideo(first.peer.id, endpoint, .screencast, .permanent)
            }
            if let value = current, value != previous?.dominantSpeaker {
                DispatchQueue.main.async { [weak self] in
                    self?.updateDominant { current in
                        var current = current
                        current.permanent = value.endpointId
                        current.focused = nil
                        return current
                    }
                }
            }
        } else if state.pinnedData.permanent == nil {
            let members = state.activeVideoMembers[.main] ?? []
            if let active = members.first(where: { $0.isSpeaking && $0.accountPeerId != $0.peer.id }),
               let endpointId = active.videoEndpoint ?? active.presentationEndpoint,
               let focused = state.pinnedData.focused {
                let focusedMember = members.first(where: { $0.videoEndpoint == focused.id || $0.presentationEndpoint == focused.id })
                let canSwitch = active.peer.id != focusedMember?.peer.id && focused.id != endpointId && (Date().timeIntervalSince1970 - focused.time) > 5.0
                if canSwitch {
                    DispatchQueue.main.async { [weak self] in
                        self?.updateDominant { current in
                            var current = current
                            current.permanent = nil
                            current.focused = .init(id: endpointId, time: Date().timeIntervalSince1970)
                            return current
                        }
                    }
                }
            }
        }
    }

    func leave(terminate: Bool) {
        _ = data.call.sharedContext.endGroupCall(terminate: terminate).start()
    }

    func openSettings(anchorID: String? = nil, call: LoomCall?) {
        guard let window = resolvedWindow(call), let controller = GroupCallSettingsController(
            sharedContext: data.call.sharedContext,
            context: data.call.accountContext,
            callState: callStatePromise.get(),
            call: data.call,
            captions: captions
        ) else { return }
        let morphSource: (() -> NSView?)?
        if let anchorID, let view = call?.origin as? LoomView {
            morphSource = { [weak view] in
                guard let source = view?.interactionView(id: anchorID) else { return nil }
                source.layer?.cornerRadius = min(source.bounds.width, source.bounds.height) / 2
                return source
            }
        } else {
            morphSource = nil
        }
        showModal(with: controller, for: window, morphSource: morphSource)
    }

    func toggleSpeaker() {
        if let value = currentUIState?.isMuted {
            sharing?.updateDefaultMuted(!value)
        }
        data.call.toggleIsMuted()
    }

    func raiseHand() {
        askedForSpeak = true
        data.call.raiseHand()
    }

    func toggleRaiseHand() {
        guard let state = currentUIState else { return }
        if !state.state.raisedHand {
            askedForSpeak = true
            data.call.raiseHand()
        } else {
            askedForSpeak = false
            data.call.lowerHand()
        }
    }

    func playRaiseHandAnimation() {
        for layer in speakLayers.allObjects {
            layer.playRaiseHand()
        }
    }

    func startVoiceChat() {
        data.call.startScheduled()
    }

    func toggleReminder(_ subscribe: Bool) {
        data.call.toggleScheduledSubscription(subscribe)
    }

    func toggleWindowFullScreen(call: LoomCall?) {
        guard let window = resolvedWindow(call) else { return }
        window.level = .normal
        windowPinned = false
        window.toggleFullScreen(nil)
        publishCurrent()
    }

    func zoomWindow(call: LoomCall?) {
        resolvedWindow(call)?.performZoom(nil)
    }

    func setWindowPinned(_ pinned: Bool, call: LoomCall?) {
        guard let window = resolvedWindow(call) else { return }
        window.level = pinned ? .popUpMenu : .normal
        windowPinned = pinned
        publishCurrent()
    }

    func togglePeersHidden() {
        updateHideParticipants { !$0 }
    }

    func stopRecording() {
        data.call.setShouldBeRecording(false, title: nil, videoOrientation: nil)
    }

    var hasScreencastPicker: Bool {
        sharing?.mode == .screencast
    }

    func hideSharePicker() {
        sharing?.orderOutPicker()
    }

    func shareSource(_ mode: VideoSourceMacMode, takeFirst: Bool, call: LoomCall?) {
        guard let state = currentUIState, let window = resolvedWindow(call) else { return }
        let sharedContext = data.call.sharedContext

        if takeFirst {
            if state.state.muteState?.canUnmute == false {
                alert(for: window, info: mode == .video ? L.voiceChat.shareVideoMutedError : L.voiceChat.shareScreenMutedError)
                return
            }
            if state.state.networkState == .connecting {
                NSSound.beep()
                return
            }
            if !state.isVideoEnabled {
                let config = GroupCallsConfig(data.call.accountContext.appConfiguration)
                alert(for: window, info: mode == .video ? L.voiceChat.tooltipErrorVideoUnavailable(config.videoLimit) : L.voiceChat.tooltipErrorScreenUnavailable(config.videoLimit))
                return
            }
        }

        let select: (VideoSourceMac) -> Void = { [weak self] source in
            let sourceMode: VideoSourceMacMode
            if source is DesktopCaptureSourceMac {
                sourceMode = .screencast
            } else if let device = source as? CameraCaptureDevice {
                sourceMode = device.device.hasMediaType(.muxed) ? .screencast : .video
            } else {
                sourceMode = .video
            }
            switch sourceMode {
            case .screencast:
                self?.data.call.requestScreencast(deviceId: source.deviceIdKey(), source: source)
            case .video:
                self?.data.call.requestVideo(deviceId: source.deviceIdKey(), source: source)
            }
            self?.updateTooltips { current in
                var current = current
                current.dismissed.insert(.camera)
                return current
            }
        }

        let toggleMicro: (Bool, @escaping () -> Void) -> Void = { [weak self] wantsToSpeak, completion in
            guard let self else { return }
            if !wantsToSpeak != self.currentUIState?.isMuted {
                let signal = self.data.call.state
                    |> map { ($0.muteState == nil && wantsToSpeak) || ($0.muteState != nil && !wantsToSpeak) }
                    |> filter { $0 }
                    |> take(1)
                    |> deliverOnMainQueue
                _ = signal.start(completed: completion)
                self.data.call.toggleIsMuted()
            } else {
                completion()
            }
        }

        if takeFirst {
            switch mode {
            case .video:
                let devicesContext = CallsCoreHooks.shared.devicesContext(sharedContext)
                let deviceId = devicesContext.currentCameraId
                actionsDisposable.add((devicesContext.signal |> take(1) |> deliverOnMainQueue).start(next: { devices in
                    let preselected = devices.camera.first(where: { FastSettings.defaultVideoShare() == $0.uniqueID })
                    if let device = preselected ?? devices.camera.first(where: { deviceId == $0.uniqueID }) {
                        select(CameraCaptureDevice(device))
                    }
                }))
            case .screencast:
                let screens = DesktopCaptureSourceManagerMac(_s: ())
                let windows = DesktopCaptureSourceManagerMac(_w: ())
                let sf = screens.list().first(where: { $0.uniqueKey() == FastSettings.defaultScreenShare() })
                let wf = windows.list().first(where: { $0.uniqueKey() == FastSettings.defaultScreenShare() })
                if let first = sf ?? wf ?? screens.list().first {
                    select(first)
                }
            }
            return
        }

        if let sharing, sharing.mode == mode {
            sharing.orderFrontPicker()
            return
        }
        sharing?.orderOutPicker()
        let picker = GroupCallScreenUIHooks.shared.presentDesktopCapturerWindow(
            mode,
            { source, wantsToSpeak in
                toggleMicro(wantsToSpeak) {
                    select(source)
                }
            },
            CallsCoreHooks.shared.devicesContext(sharedContext),
            currentUIState?.isMuted ?? true,
            data.call.accountContext
        )
        sharing = picker
        picker?.windowLevel = window.level
        if picker == nil && mode == .video {
            showCallTextNotice(for: window, text: L.voiceChat.tooltipNoCameraFound)
        }
    }

    func cancelShareVideo() {
        data.call.disableVideo()
    }

    func cancelShareScreencast() {
        data.call.disableScreencast()
    }

    func inviteMembers(call: LoomCall?) {
        guard let window = resolvedWindow(call), !GroupCallScreenUIHooks.shared.isCallActionBlockedByPasscodeLock(window) else { return }
        actionsDisposable.add(GroupCallAddmembers(data, window: window).start(next: { [weak self, weak window] peerIds, isVideo in
            guard let self, let window else { return }
            let ids = conferenceInvitationPeerIds(peerIds)
            var invited = false
            for peerId in ids {
                invited = self.data.call.invitePeer(peerId, isVideo: isVideo) || invited
            }
            if invited {
                if !self.data.call.isConference {
                    _ = showModalSuccess(for: window, icon: theme.icons.successModalProgress, delay: 2.0).start()
                }
            } else if !ids.isEmpty {
                showCallTextNotice(for: window, text: L.unscoped.unknownError)
            }
        }))
    }

    func shareInviteLinks(call: LoomCall?) {
        guard let window = resolvedWindow(call), !GroupCallScreenUIHooks.shared.isCallActionBlockedByPasscodeLock(window) else { return }
        let context = data.call.accountContext
        let signal = combineLatest(data.call.state, data.call.callInfo, data.call.inviteLinks) |> take(1) |> deliverOnMainQueue
        _ = signal.startStandalone(next: { [weak window] _, info, inviteLinks in
            guard let window, let info, let inviteLinks, !GroupCallScreenUIHooks.shared.isCallActionBlockedByPasscodeLock(window) else { return }
            let presentation = TelegramThemeHooks.shared.darkAppearance()
            let call = EngineCreatedGroupCall(slug: "", link: inviteLinks.listenerLink, callInfo: info)
            guard let environment = InputDataUIHooks.shared.loomEnvironment(presentation),
                  let controller = LoomScreens.controller(
                      "calls.groupinvitelink",
                      environment: environment,
                      account: context,
                      state: [
                          "link": .string(call.link),
                          "shareMode": .bool(true),
                          "canRevoke": .bool(call.callInfo.isCreator),
                      ],
                      native: ["call": call, "presentation": presentation]
                  ) as? LoomModalController else { return }
            controller.screen.analyticsScreen = AnalyticsScreen(rawValue: "group_call.share_link")
            showModal(with: controller, for: window)
        })
    }

    func invitePeer(_ peerId: PeerId) {
        _ = data.call.invitePeer(peerId, isVideo: false)
    }

    func openPeerMenu(_ peerId: PeerId, call: LoomCall?) {
        guard let state = currentUIState,
              let member = state.memberDatas.first(where: { $0.peer.id == peerId }),
              let (view, event) = menuAnchor(call) else { return }
        let items = buildPeerMenuItems(for: member)
        guard !items.isEmpty else { return }
        ContextMenu.show(items: items, view: view, event: event, presentation: .current(TelegramThemeHooks.shared.darkAppearance().colors))
    }

    private func menuAnchor(_ call: LoomCall?) -> (NSView, NSEvent)? {
        guard let view = (call?.origin as? NSView) ?? originView,
              let event = (view as? LoomView)?.menuEvent ?? NSApp.currentEvent else { return nil }
        return (view, event)
    }

    private func openPeerInfo(_ peer: Peer) {
        guard let window = resolvedWindow(nil), !GroupCallScreenUIHooks.shared.isCallActionBlockedByPasscodeLock(window) else { return }
        let accountContext = data.call.accountContext
        guard !accountContext.isExternal || (AppActions.perform(.groupCallIsExternalChatOpen, accountContext) ?? false) else { return }
        let navigation = accountContext.bindings.rootNavigation()
        AppActions.perform(.groupCallPushPeerInfo, accountContext, (navigation, peer.id))
        accountContext.window.orderFrontRegardless()
    }

    private func removePeer(_ peer: Peer) {
        guard let window = resolvedWindow(nil), let peerId = data.call.peerId else { return }
        let accountContext = data.call.accountContext
        let isChannel = data.call.peer?.isChannel == true
        verifyAlert(
            for: window,
            information: isChannel ? L.voiceChat.removePeerConfirmChannel(peer.displayTitle) : L.voiceChat.removePeerConfirm(peer.displayTitle),
            ok: L.voiceChat.removePeerConfirmOK,
            cancel: L.voiceChat.removePeerConfirmCancel,
            successHandler: { [weak self, weak window] _ in
                if peerId.namespace == Namespaces.Peer.CloudChannel {
                    _ = self?.data.peerMemberContextsManager.updateMemberBannedRights(
                        peerId: peerId,
                        memberId: peer.id,
                        bannedRights: TelegramChatBannedRights(flags: [.banReadMessages], untilDate: 0)
                    ).start()
                } else if let window {
                    _ = showModalProgress(signal: accountContext.engine.peers.removePeerMember(peerId: peerId, memberId: peer.id), for: window).start(error: { [weak window] _ in
                        if let window {
                            alert(for: window, info: L.unscoped.unknownError)
                        }
                    })
                }
            },
            presentation: TelegramThemeHooks.shared.darkAppearance()
        )
    }

    private func buildPeerMenuItems(for member: PeerGroupCallData) -> [ContextMenuItem] {
        let isStream = data.call.isStream
        let accountContext = data.call.accountContext
        var firstBlock: [ContextMenuItem] = []
        var secondBlock: [ContextMenuItem] = []
        var thirdBlock: [ContextMenuItem] = []

        if let avatarItem = GroupCallScreenUIHooks.shared.makeAvatarMenuItem(member.peer, accountContext) {
            firstBlock.append(avatarItem)
        }
        firstBlock.append(ContextMenuItem(member.peer.displayTitle, handler: { [weak self] in
            self?.openPeerInfo(member.peer)
        }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_open_profile")))

        if let about = member.about {
            firstBlock.append(ContextMenuItem(about, handler: { [weak self] in
                self?.openPeerInfo(member.peer)
            }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_bio"), removeTail: false, overrideWidth: 200))
        }

        if let participantState = member.state {
            if member.peer.id != member.accountPeerId, participantState.muteState == nil || participantState.muteState?.canUnmute == true {
                secondBlock.append(GroupCallScreenUIHooks.shared.makeVolumeMenuItem(CGFloat(participantState.volume ?? 10000) / 10000.0, { [weak self] value, sync in
                    if value == 0 {
                        _ = self?.data.call.updateMuteState(peerId: member.peer.id, isMuted: true)
                    } else {
                        let scaled = Int32(Double(value) * 10000)
                        self?.data.call.setVolume(peerId: member.peer.id, volume: scaled, sync: sync)
                        self?.unsyncVolumesPromise.set(sync ? [:] : [member.peer.id: scaled])
                    }
                }))
            }
            if member.peer.id == member.accountPeerId, member.isRaisedHand {
                secondBlock.append(ContextMenuItem(L.voiceChat.downHand, handler: { [weak self] in
                    self?.toggleRaiseHand()
                }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_unblock")))
            }

            if let endpointId = member.videoEndpoint, !isStream {
                let isPinned = currentUIState?.dominantSpeaker?.pinMode == .permanent && currentUIState?.dominantSpeaker?.peerId == member.peer.id && currentUIState?.dominantSpeaker?.mode == .video
                if !isPinned {
                    secondBlock.append(ContextMenuItem(L.voiceChat.pinVideo, handler: { [weak self] in
                        self?.pinVideo(endpointId)
                    }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_pin")))
                } else if currentUIState?.dominantSpeaker?.peerId == member.peer.id {
                    secondBlock.append(ContextMenuItem(L.voiceChat.unpinVideo, handler: { [weak self] in
                        self?.unpinVideo()
                    }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_unpin")))
                }
            }
            if let endpointId = member.presentationEndpoint, !isStream {
                let isPinned = currentUIState?.dominantSpeaker?.pinMode == .permanent && currentUIState?.dominantSpeaker?.peerId == member.peer.id && currentUIState?.dominantSpeaker?.mode == .screencast
                if !isPinned {
                    secondBlock.append(ContextMenuItem(L.voiceChat.pinScreencast, handler: { [weak self] in
                        self?.pinVideo(endpointId)
                    }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_sharescreen")))
                } else if currentUIState?.dominantSpeaker?.peerId == member.peer.id {
                    secondBlock.append(ContextMenuItem(L.voiceChat.unpinScreencast, handler: { [weak self] in
                        self?.unpinVideo()
                    }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_sharescreen_slash")))
                }
            }

            if !member.canManageCall, member.peer.id != member.accountPeerId, !isStream {
                if let muteState = participantState.muteState {
                    if muteState.mutedByYou {
                        secondBlock.append(ContextMenuItem(L.voiceChat.unmuteForMe, handler: { [weak self] in
                            _ = self?.data.call.updateMuteState(peerId: member.peer.id, isMuted: false)
                        }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_speaker")))
                    } else {
                        secondBlock.append(ContextMenuItem(L.voiceChat.muteForMe, handler: { [weak self] in
                            _ = self?.data.call.updateMuteState(peerId: member.peer.id, isMuted: true)
                        }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_speaker_muted")))
                    }
                } else {
                    secondBlock.append(ContextMenuItem(L.voiceChat.muteForMe, handler: { [weak self] in
                        _ = self?.data.call.updateMuteState(peerId: member.peer.id, isMuted: true)
                    }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_mute")))
                }
            }

            if member.canManageCall, member.peer.id != member.accountPeerId, !isStream {
                if member.adminIds.contains(member.peer.id) {
                    if participantState.muteState == nil {
                        secondBlock.append(ContextMenuItem(L.voiceChat.mutePeer, handler: { [weak self] in
                            _ = self?.data.call.updateMuteState(peerId: member.peer.id, isMuted: true)
                        }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_mute")))
                    }
                } else if let muteState = participantState.muteState, !muteState.canUnmute {
                    secondBlock.append(ContextMenuItem(L.voiceChat.unmutePeer, handler: { [weak self] in
                        _ = self?.data.call.updateMuteState(peerId: member.peer.id, isMuted: false)
                    }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_voice")))
                } else {
                    secondBlock.append(ContextMenuItem(L.voiceChat.mutePeer, handler: { [weak self] in
                        _ = self?.data.call.updateMuteState(peerId: member.peer.id, isMuted: true)
                    }, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_mute")))
                }

                if data.call.peerId != nil {
                    if !member.adminIds.contains(member.peer.id), !member.peer.isChannel {
                        thirdBlock.append(ContextMenuItem(L.voiceChat.removePeer, handler: { [weak self] in
                            self?.removePeer(member.peer)
                        }, itemMode: .destruct, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_delete")))
                    }
                } else {
                    thirdBlock.append(ContextMenuItem(L.voiceChat.removePeer, handler: { [weak self] in
                        self?.data.call.removedPeer(member.peer.id)
                    }, itemMode: .destruct, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_delete")))
                }
            }
        } else if let inviteState = member.inviteState?.state {
            switch inviteState {
            case .ringing, .requesting:
                thirdBlock.append(ContextMenuItem(L.voiceChat.conferenceStopCalling, handler: { [weak self] in
                    self?.data.call.removedPeer(member.peer.id)
                }, itemMode: .destruct, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_clear_history")))
                thirdBlock.append(ContextMenuItem(L.voiceChat.conferenceDiscardInvite, handler: { [weak self] in
                    self?.data.call.kickPeer(id: member.peer.id)
                }, itemMode: .destruct, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_delete")))
            case .connecting:
                thirdBlock.append(ContextMenuItem(L.voiceChat.removePeer, handler: { [weak self] in
                    self?.data.call.removedPeer(member.peer.id)
                }, itemMode: .destruct, itemImage: LoomAppMenuHooks.menuAnimationIcon("menu_delete")))
            }
        }

        let blocks = [firstBlock, secondBlock, thirdBlock].filter { !$0.isEmpty }
        var items: [ContextMenuItem] = []
        for (i, block) in blocks.enumerated() {
            if i != 0 {
                items.append(ContextSeparatorItem())
            }
            items.append(contentsOf: block)
        }
        return items
    }

    func focusVideo(_ endpointId: String?) {
        updateDominant { current in
            var current = current
            if current.focused?.id == endpointId && endpointId != nil {
                current.focused = nil
            } else {
                if let endpointId {
                    current.focused = .init(id: endpointId, time: Date().timeIntervalSince1970)
                } else {
                    current.focused = nil
                }
                current.permanent = nil
            }
            return current
        }
        scrollParticipantsToTop()
    }

    func pinVideo(_ endpointId: String) {
        updateDominant { current in
            var current = current
            current.permanent = endpointId
            current.focused = .init(id: endpointId, time: Date().timeIntervalSince1970)
            return current
        }
        scrollParticipantsToTop()
    }

    private func scrollParticipantsToTop() {
        guard let view = originView as? LoomView, let scroll = view.element(id: "participants-scroll") else { return }
        view.scroll(scroll, by: -scroll.scrollOffset.y)
    }

    func unpinVideo() {
        updateDominant { current in
            var current = current
            if let permanent = current.permanent {
                current.permanent = nil
                current.excludePins.insert(permanent)
            }
            return current
        }
    }

    func dismissTooltip(_ kind: String) {
        let type: GroupCallUIState.ControlsTooltip.`Type` = kind == "camera" ? .camera : .micro
        updateTooltips { current in
            var current = current
            current.dismissed.insert(type)
            return current
        }
    }

    func setShowConferenceKey(_ show: Bool) {
        showConferenceKeyPromise.set(show)
    }

    func setMessageInputOpen(_ open: Bool, call: LoomCall?) {
        let context = data.call.accountContext
        if open, let timestamp = lastMessageTimestamp, timestamp + 2 > context.timestamp {
            return
        }
        if open, let messagesEnabled = currentUIState?.state.messagesEnabled, !messagesEnabled.isEnabled {
            openSettings(call: call)
            return
        }
        updateMessagesState { current in
            var current = current
            current.input = open
            return current
        }
    }

    func openMessageEmoji(call: LoomCall) {
        guard let view = call.origin as? LoomView,
              let element = view.element(id: "message-emoji-btn"),
              let input = GroupCallScreenUIHooks.shared.findRichInput(view, "message-input") else { return }
        let anchor: Control
        if let messageEmojiAnchor {
            anchor = messageEmojiAnchor
        } else {
            anchor = Control(frame: .zero)
            anchor.isEventLess = true
            view.addSubview(anchor)
            messageEmojiAnchor = anchor
        }
        anchor.frame = view.rect(of: element)
        let picker: LoomScreenController
        if let messageEmojiPicker {
            picker = messageEmojiPicker
        } else {
            let context = data.call.accountContext
            guard let controller = GroupCallScreenUIHooks.shared.makeMessageEmojiPicker(context, { [weak input] emoji in
                input?.insertRichText(NSAttributedString(string: emoji))
            }, { [weak input] file in
                input?.insertRichText(.makeAnimated(file, text: (file.customEmojiText ?? file.stickerText ?? clown).fixed))
            }) else { return }
            picker = controller
            messageEmojiPicker = controller
        }
        showPopover(for: anchor, with: picker, static: true)
    }

    private func closeMessageEmoji() {
        messageEmojiPicker?.closePopover()
        messageEmojiPicker = nil
        messageEmojiAnchor?.removeFromSuperview()
        messageEmojiAnchor = nil
    }

    private func updateMessagePresentations(_ messages: [GroupCallMessagesContext.Message]) {
        let context = data.call.accountContext
        var presentations: [Int: GroupCallMessagePresentation] = [:]
        for message in messages {
            if let current = messagePresentations[message.stableId], current.text == message.text, current.entities == message.entities {
                presentations[message.stableId] = current
            } else {
                presentations[message.stableId] = GroupCallMessagePresentation(message: message, context: context)
            }
        }
        messagePresentations = presentations
    }

    func openMessageLink(messageID: Int, token: String, call: LoomCall) {
        guard let link = messagePresentations[messageID]?.links[token],
              let window = resolvedWindow(call),
              !GroupCallScreenUIHooks.shared.isCallActionBlockedByPasscodeLock(window) else { return }
        LinkHooks.shared.globalLinkExecutor().processURL(link)
    }

    func sendMessage(text: String, entities: Value, call: LoomCall) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        (data.call.state |> take(1) |> deliverOnMainQueue).startStandalone(next: { [weak self] state in
            guard let self, !self.stopped, self.messagesStateValue.with({ $0.input }) else { return }
            guard state.messagesEnabled?.isEnabled != false else {
                self.openSettings(anchorID: "send-message-btn", call: call)
                return
            }
            self.lastMessageTimestamp = self.data.call.accountContext.timestamp
            self.updateMessagesState { current in
                var current = current
                current.input = false
                return current
            }
            let messageEntities = LoomInputRichText.messageEntities(text, entities)
            self.data.call.sendMessage(text: text, entities: messageEntities, paidStars: nil)
        })
    }

    func sendReaction(_ action: GroupCallReactionAction) {
        let state = messagesStateValue.with { $0 }
        let nativeReaction = state.reactions?.reactions.first(where: { $0.value == action.item.reaction })
        let reactionFile: TelegramMediaFile?
        let reactionFileId: Int64?
        let effectFile: TelegramMediaFile?
        let effectFileId: Int64?
        let emojiText: String?

        if let nativeReaction {
            reactionFile = nativeReaction.centerAnimation?._parse() ?? nativeReaction.selectAnimation._parse()
            reactionFileId = reactionFile?.fileId.id
            effectFile = nativeReaction.aroundAnimation?._parse()
            effectFileId = nil
            emojiText = nativeReaction.title
        } else if case let .custom(fileId, file) = action.item {
            reactionFile = file
            reactionFileId = fileId
            effectFile = nil
            effectFileId = fileId
            emojiText = file?.customEmojiText
        } else {
            reactionFile = nil
            reactionFileId = nil
            effectFile = nil
            effectFileId = nil
            emojiText = nil
        }

        if let reactionFileId, let emojiText {
            if action.fromRect != nil {
                pendingReactionFlights.append(.init(rect: action.fromRect, fileId: reactionFileId, file: reactionFile, effectFile: effectFile, effectFileId: effectFileId))
                if pendingReactionFlights.count > 8 {
                    pendingReactionFlights.removeFirst()
                }
            }
            updateMessagesState { current in
                var current = current
                current.input = false
                return current
            }
            let entity = MessageTextEntity(range: 0 ..< emojiText.length, type: .CustomEmoji(stickerPack: nil, fileId: reactionFileId))
            data.call.sendMessage(text: emojiText, entities: [entity], paidStars: nil)
        }
    }

    private func animateSentReactions(_ previous: GroupCallUIState?, _ state: GroupCallUIState) {
        guard let previous, !pendingReactionFlights.isEmpty else { return }
        let previousIDs = Set(previous.messages.messages.map(\.stableId))
        for message in state.messages.messages where !message.isIncoming && !previousIDs.contains(message.stableId) {
            guard let fileID = GroupCallMessagePresentation.reactionFileID(message),
                  let index = pendingReactionFlights.firstIndex(where: { $0.fileId == fileID }) else { continue }
            let action = pendingReactionFlights.remove(at: index)
            DispatchQueue.main.async { [weak self] in
                self?.showReactionFlight(action, messageID: message.stableId, fileID: fileID)
            }
        }
    }

    private func showReactionFlight(_ action: GroupCallUIState.Messages.NextMessageAction, messageID: Int, fileID: Int64) {
        guard let view = originView as? LoomView, let window = view.window as? Window, window.isVisible, let fromRect = action.rect else { return }
        view.updateNow()
        guard let element = view.element(id: "message-text-\(messageID)") else { return }
        let targetRect = view.convert(view.rect(of: element), to: nil)
        let context = data.call.accountContext
        let icon = InlineStickerItemLayer(
            account: context.account,
            inlinePacksContext: context.inlinePacksContext,
            emoji: .init(fileId: fileID, file: action.file, emoji: ""),
            size: NSMakeSize(26, 26)
        )
        let target = NSPoint(x: targetRect.midX, y: targetRect.midY)
        parabollicReactionAnimation(icon, fromPoint: NSPoint(x: fromRect.midX, y: fromRect.midY), toPoint: target, window: window) { [weak self, weak view] completed in
            guard completed, let self, let view,
                  let row = view.element(id: "message-\(messageID)") else { return }
            let rect = view.rect(of: row)
            self.showReactionEffect(action, center: NSPoint(x: rect.maxX - 14, y: rect.midY), in: view)
        }
    }

    private func showReactionEffect(_ action: GroupCallUIState.Messages.NextMessageAction, center: NSPoint, in view: LoomView) {
        let context = data.call.accountContext
        if let fileID = action.effectFileId {
            GroupCallScreenUIHooks.shared.playCustomReactionEffect(
                view,
                NSRect(x: center.x - 80, y: center.y - 80, width: 160, height: 160),
                context,
                fileID
            )
        } else if let file = action.effectFile {
            let effect = InlineStickerItemLayer(account: context.account, file: file, size: NSMakeSize(80, 80), playPolicy: .playCount(1))
            let container = GroupCallPassthroughView(frame: NSRect(x: center.x - 40, y: center.y - 40, width: 80, height: 80))
            container.wantsLayer = true
            effect.superview = container
            effect.frame = container.bounds
            effect.triggerOnState = (.finished, { [weak container] _ in container?.removeFromSuperview() })
            container.layer?.addSublayer(effect)
            view.addSubview(container)
            effect.isPlayable = true
        }
    }

    func loadMore() {
        if let view = originView as? LoomView,
           let list = view.element(id: "participants-list"),
           let scroll = list.layoutParent, scroll.style.id == "participants-scroll",
           scroll.scrollOffset.y <= list.frame.minY {
            return
        }
        data.call.loadMore()
    }

    func confirm(args: [Value], call: LoomCall) {
        guard args.count >= 4, let window = resolvedWindow(call) else { return }
        let event = args[0].text
        let header = args[1].text
        let information = args[2].text
        let ok = args[3].text
        verifyAlert_button(
            for: window,
            header: header,
            information: information,
            ok: ok,
            successHandler: { _ in
                call.send(event, [])
            },
            presentation: TelegramThemeHooks.shared.darkAppearance()
        )
    }

    func confirmOption(args: [Value], call: LoomCall) {
        guard args.count >= 5, let window = resolvedWindow(call) else { return }
        let event = args[0].text
        let header = args[1].text
        let information = args[2].text
        let ok = args[3].text
        let option = args[4].text
        verifyAlert(
            for: window,
            header: header,
            information: information,
            ok: ok,
            option: option,
            optionIsSelected: false,
            successHandler: { result in
                call.send(event, [.bool(result == .thrid)])
            },
            presentation: TelegramThemeHooks.shared.darkAppearance()
        )
    }

    private static func makeUIState(
        previous: GroupCallUIState?,
        peerView: PeerView?,
        state: PresentationGroupCallState,
        isMuted: Bool,
        invitedPeers: [(Peer, PresentationGroupCallInvitedPeer)],
        peerStates: PresentationGroupCallMembers?,
        myAudioLevel: Float,
        summaryState: PresentationGroupCallSummaryState?,
        voiceSettings: VoiceCallSettings,
        isWindowVisible: Bool,
        accountPeer: (Peer, String?),
        unsyncVolumes: [PeerId: Int32],
        pinnedData: GroupCallUIState.PinnedData,
        hideWantsToSpeak: Set<PeerId>,
        isFullScreen: Bool,
        videoSources: VideoSources,
        activeVideoViews: [GroupCallUIState.ActiveVideo],
        hideParticipants: Bool,
        tooltips: GroupCallTooltips,
        version: Int,
        isStream: Bool,
        windowIsFullscreen: Bool,
        initialTimestamp: TimeInterval,
        showConferenceKey: Bool,
        e2eEncryptionKeyHash: Data?,
        messages: GroupCallUIState.Messages
    ) -> GroupCallUIState {
        var memberDatas: [PeerGroupCallData] = []
        let accountPeerId = accountPeer.0.id
        let accountPeerAbout = accountPeer.1
        let activeParticipants = peerStates?.participants ?? []
        var index = 0
        let startIndex = Int.max - 10_000_000_000

        var current: DominantVideo?
        let dominantSpeaker = pinnedData.permanent ?? pinnedData.focused?.id
        let videoExists = activeVideoViews.contains(where: { $0.endpointId == dominantSpeaker && $0.mode == .main })
        if let dominantSpeaker, videoExists {
            if let peer = activeParticipants.first(where: { $0.videoEndpointId == dominantSpeaker || $0.presentationEndpointId == dominantSpeaker }),
               let participantPeer = peer.peer {
                let pinMode: DominantVideo.PinMode = dominantSpeaker == pinnedData.permanent ? .permanent : .focused
                current = .init(participantPeer.id, dominantSpeaker, peer.videoEndpointId == dominantSpeaker ? .video : .screencast, pinMode)
            }
        }

        func hasVideo(_ peerId: PeerId) -> Bool {
            activeParticipants.first(where: { participant in
                guard participant.id == .peer(peerId) else { return false }
                if let endpointId = participant.presentationEndpointId, activeVideoViews.contains(where: { $0.endpointId == endpointId && $0.mode == .list }) {
                    return true
                }
                if let endpointId = participant.videoEndpointId, activeVideoViews.contains(where: { $0.endpointId == endpointId && $0.mode == .list }) {
                    return true
                }
                return false
            }) != nil
        }

        if !activeParticipants.contains(where: { $0.id == .peer(accountPeerId) }) {
            memberDatas.append(PeerGroupCallData(
                peer: accountPeer.0,
                state: nil,
                isSpeaking: false,
                inviteState: nil,
                unsyncVolume: unsyncVolumes[accountPeerId],
                accountPeerId: accountPeerId,
                accountAbout: accountPeerAbout,
                canManageCall: state.canManageCall,
                hideWantsToSpeak: hideWantsToSpeak.contains(accountPeerId),
                activityTimestamp: startIndex - 1 - index,
                firstTimestamp: 0,
                videoMode: !activeVideoViews.isEmpty,
                isVertical: false,
                hasVideo: hasVideo(accountPeerId),
                activeVideos: [],
                adminIds: state.adminIds,
                isFullscreen: isFullScreen,
                videoEndpointId: nil,
                presentationEndpointId: nil
            ))
            index += 1
        }

        let addMember: (GroupCallParticipantsContext.Participant, Int, Bool) -> Void = { value, activityIndex, isVertical in
            guard let participantPeer = value.peer?._asPeer() else { return }
            var isSpeaking = peerStates?.speakingParticipants.contains(participantPeer.id) ?? false
            if .peer(accountPeerId) == value.id && isMuted {
                isSpeaking = false
            }
            let activeVideos = Set(activeVideoViews.filter {
                $0.endpointId == value.presentationEndpointId || $0.endpointId == value.videoEndpointId
            }.map { PeerGroupCallData.ActiveVideo(endpoint: $0.endpointId, index: $0.index) })
            memberDatas.append(PeerGroupCallData(
                peer: participantPeer,
                state: value,
                isSpeaking: isSpeaking,
                inviteState: nil,
                unsyncVolume: unsyncVolumes[participantPeer.id],
                accountPeerId: accountPeerId,
                accountAbout: accountPeerAbout,
                canManageCall: state.canManageCall,
                hideWantsToSpeak: hideWantsToSpeak.contains(participantPeer.id),
                activityTimestamp: activityIndex,
                firstTimestamp: value.joinTimestamp,
                videoMode: !activeVideoViews.isEmpty,
                isVertical: isVertical,
                hasVideo: hasVideo(participantPeer.id),
                activeVideos: activeVideos,
                adminIds: state.adminIds,
                isFullscreen: isFullScreen,
                videoEndpointId: value.videoEndpointId,
                presentationEndpointId: value.presentationEndpointId
            ))
        }

        var indexes: [PeerId: Int] = [:]
        for value in activeParticipants {
            if let participantPeer = value.peer {
                var peerIndex = startIndex - 1 - index
                if activeVideoViews.contains(where: { $0.endpointId == value.videoEndpointId || $0.endpointId == value.presentationEndpointId }) {
                    peerIndex += 1000
                }
                indexes[participantPeer.id] = peerIndex
                index += 1
            }
        }

        let vertical = activeParticipants.filter { member in
            guard let peer = member.peer else { return false }
            var isVertical = isFullScreen && current != nil && hasVideo(peer.id)
            if isVertical, current?.peerId == peer.id {
                if member.videoEndpointId == nil || member.presentationEndpointId == nil {
                    isVertical = false
                }
            }
            return isVertical
        }
        let rest = activeParticipants.filter { member in
            !vertical.contains(where: { $0.id == member.id })
        }

        for value in vertical {
            if let peer = value.peer, var activityIndex = indexes[peer.id] {
                if let activeVideo = activeVideoViews.first(where: { $0.endpointId == value.presentationEndpointId }) {
                    activityIndex += (10_000_000 + (Int.max - activeVideo.index))
                }
                if let activeVideo = activeVideoViews.first(where: { $0.endpointId == value.videoEndpointId }) {
                    activityIndex += (1_000_000 + (Int.max - activeVideo.index))
                }
                addMember(value, activityIndex, true)
            }
        }
        for value in rest {
            if let peer = value.peer, let activityIndex = indexes[peer.id] {
                addMember(value, activityIndex, false)
            }
        }

        for invited in invitedPeers {
            if !activeParticipants.contains(where: { $0.id == .peer(invited.0.id) }) {
                memberDatas.append(PeerGroupCallData(
                    peer: invited.0,
                    state: nil,
                    isSpeaking: false,
                    inviteState: invited.1,
                    unsyncVolume: nil,
                    accountPeerId: accountPeerId,
                    accountAbout: accountPeerAbout,
                    canManageCall: state.canManageCall,
                    hideWantsToSpeak: false,
                    activityTimestamp: startIndex - 1 - index,
                    firstTimestamp: 0,
                    videoMode: !activeVideoViews.isEmpty,
                    isVertical: false,
                    hasVideo: false,
                    activeVideos: [],
                    adminIds: state.adminIds,
                    isFullscreen: isFullScreen,
                    videoEndpointId: nil,
                    presentationEndpointId: nil
                ))
                index += 1
            }
        }

        let mode: GroupCallUIState.Mode
        let isVideoEnabled = summaryState?.info?.isVideoEnabled ?? false
        let main = activeParticipants.first(where: { $0.id == .peer(accountPeerId) })
        if isStream || state.isConference {
            mode = .video
        } else {
            let cantVideo = state.muteState?.canUnmute == false && !state.canManageCall
            if main?.joinedVideo == false || cantVideo {
                mode = .voice
            } else {
                mode = (isVideoEnabled || !videoSources.isEmpty || !activeVideoViews.isEmpty) && !cantVideo ? .video : .voice
            }
        }

        var tooltipSpeaker: PeerGroupCallData?
        if !activeVideoViews.isEmpty && isFullScreen && hideParticipants {
            if current != nil {
                if let previous = previous?.tooltipSpeaker,
                   let member = memberDatas.first(where: { $0.peer.id == previous.peer.id }),
                   member.isSpeaking && member.hasVideo && current?.peerId != previous.peer.id {
                    tooltipSpeaker = previous
                }
                if tooltipSpeaker == nil {
                    tooltipSpeaker = memberDatas.first(where: { $0.isSpeaking && $0.hasVideo && $0.peer.id != $0.accountPeerId && $0.peer.id != current?.peerId })
                }
            }
            if tooltipSpeaker == nil && current == nil {
                tooltipSpeaker = memberDatas.first(where: { $0.isSpeaking && $0.hasVideo && $0.peer.id != $0.accountPeerId && $0.peer.id != current?.peerId && $0.videoEndpoint == nil && $0.presentationEndpointId == nil })
            }
        }

        var controlsTooltip = previous?.controlsTooltip
        if let currentTooltip = controlsTooltip, tooltips.dismissed.contains(currentTooltip.type) {
            controlsTooltip = nil
        }
        if controlsTooltip == nil {
            if let member = memberDatas.first(where: { $0.peer.id == $0.accountPeerId }),
               member.isSpeaking && !member.hasVideo && !activeVideoViews.isEmpty && !tooltips.dismissed.contains(.camera) {
                controlsTooltip = .init(type: .camera, timestamp: Date().timeIntervalSince1970)
            }
        }
        if controlsTooltip == nil, tooltips.speechDetected && !tooltips.dismissed.contains(.micro) {
            controlsTooltip = .init(type: .micro, timestamp: Date().timeIntervalSince1970)
        }
        if let currentTooltip = controlsTooltip, currentTooltip.timestamp + 30 < Date().timeIntervalSince1970 {
            controlsTooltip = nil
        }
        if state.networkState == .connecting {
            controlsTooltip = nil
        }

        var encryptionKeyEmoji: [String]?
        if let e2eEncryptionKeyHash, e2eEncryptionKeyHash.count >= 32 {
            encryptionKeyEmoji = ObjcUtils.callEmojies(e2eEncryptionKeyHash.prefix(32)).emojis
        }

        return GroupCallUIState(
            memberDatas: memberDatas.sorted(by: <),
            state: state,
            isMuted: isMuted,
            summaryState: summaryState,
            myAudioLevel: myAudioLevel,
            peer: peerView.flatMap { peerViewMainPeer($0) },
            cachedData: peerView?.cachedData as? CachedChannelData,
            voiceSettings: voiceSettings,
            isWindowVisible: isWindowVisible,
            dominantSpeaker: current,
            pinnedData: pinnedData,
            isFullScreen: isFullScreen,
            mode: mode,
            videoSources: videoSources,
            version: version,
            activeVideoViews: activeVideoViews.sorted(by: { $0.index < $1.index }),
            hideParticipants: hideParticipants || isStream,
            isVideoEnabled: main?.joinedVideo ?? summaryState?.info?.isVideoEnabled ?? false,
            tooltipSpeaker: tooltipSpeaker,
            controlsTooltip: controlsTooltip,
            dismissedTooltips: tooltips.dismissed,
            videoJoined: main?.joinedVideo ?? isVideoEnabled,
            isStream: isStream,
            windowIsFullscreen: windowIsFullscreen,
            initialTimestamp: initialTimestamp,
            isConference: state.isConference,
            showConferenceKey: showConferenceKey,
            encryptionKeyEmoji: encryptionKeyEmoji,
            messages: messages
        )
    }
}

private enum GroupCallSpeakRim {
    static let name = "gc.speakRim"
    private static let regular = make(scale: 1)
    private static let retina = make(scale: 2)

    static func image(scale: CGFloat) -> CGImage? {
        scale > 1 ? retina : regular
    }

    private static func make(scale: CGFloat) -> CGImage? {
        generateImage(CGSize(width: 48, height: 48), scale: scale, rotatedContext: { size, context in
            let bounds = CGRect(origin: .zero, size: size)
            context.clear(bounds)

            let maxColor = NSColor.white.withAlphaComponent(0.9).cgColor
            let minColor = NSColor.white.withAlphaComponent(0.0).cgColor
            let lineWidth: CGFloat = 0.66
            let innerShadowBlur: CGFloat = 24.0
            let rimRect = bounds.insetBy(dx: lineWidth * 0.5, dy: lineWidth * 0.5)

            let innerShades: [(CGSize, NSColor)] = [
                (CGSize(width: 10.0, height: -10.0), NSColor.black.withAlphaComponent(0.035)),
                (CGSize(width: -10.0, height: 10.0), NSColor.white.withAlphaComponent(0.035))
            ]
            for (offset, color) in innerShades {
                context.saveGState()
                context.addEllipse(in: rimRect)
                context.clip()
                context.addRect(bounds.insetBy(dx: -100.0, dy: -100.0))
                context.addEllipse(in: bounds)
                context.setFillColor(NSColor.black.cgColor)
                context.setShadow(offset: offset, blur: innerShadowBlur, color: color.cgColor)
                context.fillPath(using: .evenOdd)
                context.restoreGState()
            }

            context.setLineWidth(lineWidth)

            let rimHalves: [(CGRect, [CGFloat], [CGColor])] = [
                (CGRect(x: 0.0, y: 0.0, width: size.width * 0.5, height: size.height), [0.0, 0.5, 0.7, 0.9, 1.0], [maxColor, maxColor, minColor, minColor, maxColor]),
                (CGRect(x: size.width * 0.5, y: 0.0, width: size.width * 0.5, height: size.height), [0.0, 0.1, 0.3, 0.5, 1.0], [maxColor, minColor, minColor, maxColor, maxColor])
            ]
            for (half, locations, colors) in rimHalves {
                context.saveGState()
                context.addRect(half)
                context.clip()
                context.addEllipse(in: rimRect)
                context.replacePathWithStrokedPath()
                context.clip()
                var locations = locations
                if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: &locations) {
                    context.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 0.0), end: CGPoint(x: 0.0, y: size.height), options: CGGradientDrawingOptions())
                }
                context.restoreGState()
            }
        })
    }
}
