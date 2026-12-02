import AppKit
import CallVideoLayer
import ColorPalette
import Localization
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI

private final class PeerCallElapsedSource {
    private let referenceTime: TimeInterval
    private let update: (Value) -> Void
    private var timer: Foundation.Timer?
    private var previousSeconds: Double?

    init(referenceTime: TimeInterval, update: @escaping (Value) -> Void) {
        self.referenceTime = referenceTime
        self.update = update
    }

    func start() {
        let seconds = elapsed(at: Date())
        let nextBoundary = Date(timeIntervalSince1970: referenceTime + seconds + 1)
        let timer = Foundation.Timer(fire: nextBoundary, interval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.publish(self.elapsed(at: Date()))
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        publish(seconds)
    }

    private func elapsed(at now: Date) -> Double {
        max(0, floor(now.timeIntervalSince1970 - referenceTime))
    }

    private func publish(_ seconds: Double) {
        guard seconds != previousSeconds else { return }
        previousSeconds = seconds
        update(.double(seconds))
    }

    func invalidate() {
        timer?.invalidate()
        timer = nil
    }

    deinit {
        timer?.invalidate()
    }
}

public protocol PeerCallParticipantAvatars: LoomImageSource {
    func update(_ peers: [Peer])
    func imageName(_ peerId: PeerId, clipped: Bool) -> String
}

func generateSecretKey(_ key: String) -> Signal<CGImage?, NoError> {
    let emoji = NSAttributedString.initialize(string: key, font: .normal(50))
    return Signal { subscriber in
        let node = TextNode.layoutText(maybeNode: nil, emoji, nil, 1, .end, NSMakeSize(.greatestFiniteMagnitude, .greatestFiniteMagnitude), nil, false, .center)

        if node.0.size == .zero {
            subscriber.putCompletion()
            return EmptyDisposable
        }

        let image = generateImage(node.0.size, scale: System.backingScale, rotatedContext: { size, ctx in
            ctx.clear(size.bounds)
            node.1.draw(size.bounds, in: ctx, backingScaleFactor: System.backingScale, backgroundColor: .clear)
        })

        subscriber.putNext(image)
        subscriber.putCompletion()

        return ActionDisposable {
        }
    } |> runOn(.concurrentBackgroundQueue())
}

final class PeerCallChromeImages: LoomImageSource {
    fileprivate var images: [String: CGImage] = [:]
    fileprivate let participantAvatars: (any PeerCallParticipantAvatars)?
    fileprivate let callAvatar: PeerCallAvatarImageSource
    private var actionArtwork: [PeerCallActionType: String] = [:]
    private var animatedArtwork: Set<String> = []
    private var secretKey: String?
    private var secretKeyImage = ValuePromise<CGImage?>()
    private let secretKeyDisposable = MetaDisposable()

    init(participantAvatars: (any PeerCallParticipantAvatars)? = nil, callAvatar: PeerCallAvatarImageSource = PeerCallAvatarImageSource(source: nil)) {
        self.participantAvatars = participantAvatars
        self.callAvatar = callAvatar
    }

    func updateActions(_ actions: [PeerCallAction], animated: Bool) {
        var artwork: [PeerCallActionType: String] = [:]
        for action in actions {
            let key = PeerCallChromeLoomLibrary.actionImageKey(action)
            let normal = "peerCall:action:\(key):normal"
            let active = "peerCall:action:\(key):active"
            images[normal] = action.normal
            if let activeImage = action.activeImage {
                images[active] = activeImage
                images["peerCall:actionMask:\(key)"] = activeImage
            }
            let name = action.active && action.interactive && action.activeImage != nil ? active : normal
            artwork[action.stableId] = name
            if let previous = actionArtwork[action.stableId], previous != name, animated {
                animatedArtwork.insert(name)
            }
        }
        animatedArtwork.formIntersection(artwork.values)
        actionArtwork = artwork
    }

    func updateSecretKey(_ key: String?) {
        guard secretKey != key else { return }
        secretKey = key
        let image = ValuePromise<CGImage?>()
        secretKeyImage = image
        secretKeyDisposable.set(key.map { key in
            (generateSecretKey(key) |> deliverOnMainQueue).start(next: { [weak image] in
                image?.set($0)
            })
        })
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix("peerCall:") || participantAvatars?.handles(name) == true || callAvatar.handles(name)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (_ image: CGImage?, _ animated: Bool) -> Void) -> LoomImageRequest? {
        if callAvatar.handles(name) {
            return callAvatar.loadImage(name, size: size, scale: scale, update: update)
        }
        if !name.hasPrefix("peerCall:"), let participantAvatars, participantAvatars.handles(name) {
            return participantAvatars.loadImage(name, size: size, scale: scale, update: update)
        }
        if let secretKey, name == "peerCall:secretKey:\(secretKey)" {
            let disposable = secretKeyImage.get().start(next: { update($0, false) })
            return LoomImageRequest { disposable.dispose() }
        }
        update(images[name], animatedArtwork.remove(name) != nil)
        return nil
    }

    deinit {
        secretKeyDisposable.dispose()
    }
}

private final class PeerCallMicrophonePresentation {
    private let retiringTooltips = NSHashTable<CALayer>.weakObjects()

    func render(in view: LoomView) {
        let before = liveTooltipLayers(in: view)
        view.updateNow()
        for layer in before where layer.animation(forKey: "retireScale") != nil {
            retiringTooltips.add(layer)
        }
        for layer in liveTooltipLayers(in: view) {
            guard let host = layer.superlayer, let siblings = host.sublayers,
                  let index = siblings.firstIndex(where: { $0 === layer }) else { continue }
            for outgoing in siblings.dropFirst(index + 1) where retiringTooltips.contains(outgoing) {
                host.insertSublayer(outgoing, below: layer)
            }
        }
    }

    private func liveTooltipLayers(in view: LoomView) -> [CALayer] {
        [0, 1].compactMap { view.element(withId: "tooltip_\($0)")?.renderObject as? CALayer }
    }
}

struct PeerCallSurfaceAppearance: Equatable {
    var metal: Bool
    var stateIndex: Int
    var avatar: String

    var colors: [NSColor] {
        colorSets_fallback[max(0, min(colorSets_fallback.count - 1, stateIndex))]
    }
}

final class PeerCallChromeLoomLibrary {
    private let state = ValuePromise<Value>(ignoreRepeated: true)
    private let captions = ValuePromise<String>("", ignoreRepeated: true)
    private let captionLayout = CallCaptionPresentation()
    private let images: PeerCallChromeImages
    private var actions: [String: () -> Void] = [:]
    private var attractionStarts: [String: Double] = [:]
    private var microphoneMasks: [Int: MicrophoneMask] = [:]
    private var settledPresentation: LoomRecord?
    private lazy var microphonePresentation = PeerCallMicrophonePresentation()
    private var openSettings: (() -> Void)?
    private var addMembers: (() -> Void)?
    private var toggleSecretKey: (() -> Void)?
    private var canPressSecretKey = false

    private struct Assets {
        let settings: CGImage
        let invite: CGImage
        let micro: CGImage
        let settingsSize: NSSize
        let inviteSize: NSSize
    }

    private static var cachedAssets: Assets?

    private static var assets: Assets {
        if let cachedAssets {
            return cachedAssets
        }
        let settings = NSImage(resource: .icSettings)
        let invite = NSImage(resource: .icAddPeople)
        let assets = Assets(settings: settings.precomposed(.white), invite: invite.precomposed(.white), micro: NSImage(resource: .icMicrophoneoff).precomposed(.white), settingsSize: settings.size, inviteSize: invite.size)
        cachedAssets = assets
        return assets
    }

    static func prewarmAssets() {
        _ = assets
    }

    static var settingsSize: NSSize {
        assets.settingsSize
    }

    private let settingsSize: NSSize
    private let inviteSize: NSSize

    init(participantAvatars: (any PeerCallParticipantAvatars)? = nil, callAvatar: PeerCallAvatarImageSource = PeerCallAvatarImageSource(source: nil)) {
        let assets = PeerCallChromeLoomLibrary.assets
        settingsSize = assets.settingsSize
        inviteSize = assets.inviteSize
        images = PeerCallChromeImages(participantAvatars: participantAvatars, callAvatar: callAvatar)
        images.images["peerCall:settings"] = assets.settings
        images.images["peerCall:invite"] = assets.invite
        images.images["peerCall:micro"] = assets.micro
    }

    var imageSource: LoomImageSource {
        images
    }

    func install(into libraries: LoomLibraries) {
        libraries.implementSource("peerCallChrome.state") { [weak self] _, _, update in
            guard let self else { return {} }
            let disposable = self.state.get().start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementSource("peerCallChrome.captions") { [weak self] _, _, update in
            guard let self else { return {} }
            let disposable = self.captions.get().start(next: { update(.string($0)) })
            return { disposable.dispose() }
        }
        libraries.implement("peerCallChrome.captionLayout") { [weak self] args in
            guard let text = args.first?.asString, args.count == 3,
                  let width = args[1].asDouble, let height = args[2].asDouble else { return .null }
            return self?.captionLayout.value(text, width: width, height: height) ?? .null
        }
        libraries.implementSource("peerCallChrome.elapsed") { args, _, update in
            guard let referenceTime = args.first?.asDouble, referenceTime.isFinite else { return {} }
            let source = PeerCallElapsedSource(referenceTime: referenceTime, update: update)
            source.start()
            return { source.invalidate() }
        }
        libraries.implement("peerCallChrome.duration") { args in
            .string(String.durationTransformed(elapsed: Int(args.first?.asDouble ?? 0)))
        }
        libraries.implementAction("peerCallChrome.action") { [weak self] args, _ in
            self?.actions[args.first?.text ?? ""]?()
        }
        libraries.implementAction("peerCallChrome.settings") { [weak self] _, _ in
            self?.openSettings?()
        }
        libraries.implementAction("peerCallChrome.invite") { [weak self] _, _ in
            self?.addMembers?()
        }
        libraries.implementAction("peerCallChrome.toggleSecretKey") { [weak self] args, _ in
            guard let self, args.first?.isTruthy != true || self.canPressSecretKey else { return }
            self.toggleSecretKey?()
        }
    }

    func setCaptionText(_ text: String) {
        if text.isEmpty {
            captionLayout.clear()
        }
        captions.set(text)
    }

    func update(_ state: PeerCallState, arguments: Arguments, size: NSSize, hideOutside: Bool, largeVideo: Bool, keyAnimationDuration: Double, appearance: PeerCallSurfaceAppearance, loomView: LoomView? = nil) {
        let updateTime = CACurrentMediaTime()
        let controlsEnabled = state.isActive && !hideOutside && state.externalState.conferenceReference == nil
        openSettings = controlsEnabled ? arguments.openSettings : nil
        addMembers = controlsEnabled && state.externalState.supportsConferenceCalls ? arguments.addMembers : nil
        let secretKey = state.secretKey.flatMap { $0.isEmpty ? nil : $0 }
        toggleSecretKey = secretKey != nil ? arguments.toggleSecretKey : nil
        canPressSecretKey = secretKey != nil && !hideOutside
        images.updateSecretKey(secretKey)
        images.updateActions(state.actions, animated: keyAnimationDuration > 0)
        var record = PeerCallChromeLoomLibrary.record(state, size: size, hideOutside: hideOutside, largeVideo: largeVideo, keyAnimationDuration: keyAnimationDuration, appearance: appearance, participantAvatars: images.participantAvatars, actions: &actions, attractionStarts: &attractionStarts, updateTime: updateTime)
        record["settingsWidth"] = .double(Double(settingsSize.width))
        record["settingsHeight"] = .double(Double(settingsSize.height))
        record["inviteWidth"] = .double(Double(inviteSize.width))
        record["inviteHeight"] = .double(Double(inviteSize.height))
        let microSize = PeerCallChromeLoomLibrary.assets.micro.backingSize
        record["microWidth"] = .double(Double(microSize.width))
        record["microHeight"] = .double(Double(microSize.height))
        publishPresentation(record, microphoneWidth: microSize.width, animated: keyAnimationDuration > 0, in: loomView)
    }

    private struct MicrophoneMask {
        let size: CGSize
        let collapsedPath: String
        let expandedPath: String

        init(size: CGSize, microphoneWidth: CGFloat) {
            self.size = size
            let collapsedWidth = microphoneWidth + 10
            collapsedPath = Self.path(width: collapsedWidth, fullSize: size)
            expandedPath = Self.path(width: size.width, fullSize: size)
        }

        private static func path(width: CGFloat, fullSize: CGSize) -> String {
            let path = CGMutablePath()
            let radius = min(width, fullSize.height) / 2
            path.addRoundedRect(in: CGRect(x: 0, y: 0, width: width, height: fullSize.height),
                                cornerWidth: radius, cornerHeight: radius)
            var commands: [String] = []
            path.applyWithBlock { entry in
                let element = entry.pointee
                let prefix: String
                let pointCount: Int
                switch element.type {
                case .moveToPoint: (prefix, pointCount) = ("M", 1)
                case .addLineToPoint: (prefix, pointCount) = ("L", 1)
                case .addQuadCurveToPoint: (prefix, pointCount) = ("Q", 2)
                case .addCurveToPoint: (prefix, pointCount) = ("C", 3)
                case .closeSubpath: (prefix, pointCount) = ("Z", 0)
                @unknown default: return
                }
                let points = (0..<pointCount).map { index in
                    let point = element.points[index]
                    return "\(point.x) \(point.y)"
                }
                commands.append(([prefix] + points).joined(separator: " "))
            }
            commands.append("M \(fullSize.width) \(fullSize.height) L \(fullSize.width) \(fullSize.height)")
            return commands.joined(separator: " ")
        }
    }

    private func publishPresentation(_ record: LoomRecord, microphoneWidth: CGFloat, animated: Bool, in view: LoomView?) {
        let tooltips = record["tooltips"]?.asList ?? []
        let actions = record["actions"]?.asList ?? []
        let previousPresentation = settledPresentation
        let previousTooltips = previousPresentation?["tooltips"]?.asList ?? []
        let previousActions = previousPresentation?["actions"]?.asList ?? []
        let supportsShadow = view?.runtime.document.meta["drawsVideoShadow"]?.isTruthy == true
        let windowed = view?.window != nil ? view : nil
        let animateChrome = animated && windowed != nil
        func actionId(_ value: Value) -> String? {
            guard case let .record(action) = value else { return nil }
            return action["id"]?.asString
        }
        let currentActionIds = Set(actions.compactMap(actionId))
        let previousActionIds = Set(previousActions.compactMap(actionId))
        let insertsActions = animateChrome && !currentActionIds.isSubset(of: previousActionIds)
        let retiresActions = animateChrome && !previousActionIds.isSubset(of: currentActionIds)
        let hasParticipants = record["participants"]?.isTruthy == true
        let hadParticipants = previousPresentation?["participants"]?.isTruthy == true
        let insertsParticipants = animateChrome && hasParticipants && !hadParticipants
        let retiresParticipants = animateChrome && hadParticipants && !hasParticipants
        let insertsAvatar = animateChrome && record["avatarVisible"]?.isTruthy == true && previousPresentation?["avatarVisible"]?.isTruthy != true
        let drawsShadow = supportsShadow && record["largeVideo"]?.isTruthy == true
        let retiresShadow = animated && supportsShadow && !drawsShadow && previousPresentation?["largeVideo"]?.isTruthy == true
        if tooltips.isEmpty, previousTooltips.isEmpty, !retiresShadow, !insertsActions, !retiresActions,
           !insertsParticipants, !retiresParticipants, !insertsAvatar {
            settledPresentation = record
            state.set(.record(record))
            return
        }
        var nextMasks: [Int: MicrophoneMask] = [:]
        var startingTooltips: [Value] = []
        var settledTooltips: [Value] = []
        var reveals = false
        for value in tooltips {
            guard case .record(var tooltip) = value, case let .int(id)? = tooltip["id"],
                  let textWidth = tooltip["textWidth"]?.asDouble, let textHeight = tooltip["textHeight"]?.asDouble else { continue }
            let size = CGSize(width: CGFloat(textWidth) + microphoneWidth + 20, height: CGFloat(textHeight) + 10)
            let previous = microphoneMasks[id]
            let mask: MicrophoneMask
            if let previous, previous.size == size {
                mask = previous
            } else {
                mask = MicrophoneMask(size: size, microphoneWidth: microphoneWidth)
            }
            nextMasks[id] = mask
            tooltip["maskPath"] = .string(mask.expandedPath)
            if previous == nil, windowed != nil {
                reveals = true
                var collapsed = tooltip
                collapsed["maskPath"] = .string(mask.collapsedPath)
                collapsed["collapsed"] = .bool(true)
                startingTooltips.append(.record(collapsed))
                tooltip["revealing"] = .bool(true)
            } else {
                startingTooltips.append(.record(tooltip))
            }
            settledTooltips.append(.record(tooltip))
        }

        var retiresTooltip = false
        let retiringTooltips: [Value] = animated && windowed != nil ? previousTooltips.map { value in
            guard case .record(var tooltip) = value, case let .int(id)? = tooltip["id"], nextMasks[id] == nil else { return value }
            retiresTooltip = true
            tooltip["retiring"] = .bool(true)
            return .record(tooltip)
        } : []
        microphoneMasks = nextMasks
        var settled = record
        settled["tooltips"] = .list(settledTooltips)
        settledPresentation = settled

        let hasRetirements = retiresTooltip || retiresShadow || retiresActions || retiresParticipants
        let hasInsertions = reveals || insertsActions || insertsParticipants || insertsAvatar
        if let view = windowed, hasRetirements || hasInsertions {
            CATransaction.begin()
            if hasRetirements, var retiring = previousPresentation {
                retiring["tooltips"] = .list(retiringTooltips)
                retiring["retiringVideoShadow"] = .bool(retiresShadow)
                retiring["retiringParticipants"] = .bool(retiresParticipants)
                if retiresActions {
                    retiring["actions"] = .list(previousActions.map { value in
                        guard case .record(var action) = value, let id = action["id"]?.text,
                              !currentActionIds.contains(id) else { return value }
                        action["retiring"] = .bool(true)
                        return .record(action)
                    })
                }
                state.set(.record(retiring))
                microphonePresentation.render(in: view)
            }
            if hasInsertions {
                var starting = record
                starting["tooltips"] = .list(startingTooltips)
                starting["insertingParticipants"] = .bool(insertsParticipants)
                starting["insertingAvatar"] = .bool(insertsAvatar)
                if insertsActions {
                    starting["actions"] = .list(actions.map { value in
                        guard case .record(var action) = value, let id = action["id"]?.text,
                              !previousActionIds.contains(id) else { return value }
                        action["inserting"] = .bool(true)
                        return .record(action)
                    })
                }
                state.set(.record(starting))
                microphonePresentation.render(in: view)
            }
            state.set(.record(settled))
            microphonePresentation.render(in: view)
            CATransaction.commit()
        } else {
            state.set(.record(settled))
        }
    }

    static func actionId(_ type: PeerCallActionType) -> String {
        switch type {
        case .end: return "end"
        case .redial: return "redial"
        case .accept: return "accept"
        case .mute: return "mute"
        case .screencast: return "screencast"
        case .video: return "video"
        }
    }

    fileprivate static func actionImageKey(_ action: PeerCallAction) -> String {
        "\(actionId(action.stableId)):\(action.interactive ? 1 : 0)"
    }

    private static func record(_ state: PeerCallState, size: NSSize, hideOutside: Bool, largeVideo: Bool, keyAnimationDuration: Double, appearance: PeerCallSurfaceAppearance, participantAvatars: (any PeerCallParticipantAvatars)? = nil, actions: inout [String: () -> Void], attractionStarts: inout [String: Double], updateTime: Double) -> LoomRecord {
        var statusKind = "text"
        var statusText = ""
        var timerStart: Double = 0
        var timerRowX: CGFloat = 0
        var timerTextHeight: CGFloat = 0
        var reception: Int32 = 4
        switch state.status {
        case let .text(text, _):
            statusText = text
        case let .timer(referenceTime, value):
            statusKind = "timer"
            timerStart = referenceTime + NSTimeIntervalSince1970
            let elapsed = timerStart.isFinite ? max(0, CFAbsoluteTimeGetCurrent() - referenceTime) : 0
            let duration = String.durationTransformed(elapsed: elapsed)
            let durationSize = textSize(duration, font: .roundTimer(.text))
            let timerRowWidth = 24 + 4 + durationSize.width
            timerRowX = CGFloat(roundf(Float((300 - timerRowWidth) / 2)))
            timerTextHeight = durationSize.height
            reception = value ?? 4
        }
        actions.removeAll()
        var items: [Value] = []
        var nextAttractionStarts: [String: Double] = [:]
        for action in state.actions {
            let id = actionId(action.stableId)
            if action.enabled && !action.loading && !hideOutside {
                actions[id] = action.action
            }
            if action.attract {
                nextAttractionStarts[id] = attractionStarts[id] ?? updateTime
            }
            let titleWidth = textSize(action.text, font: .roundTimer(12), width: 100, maximumNumberOfLines: 1).width
            items.append(.record([
                "id": .string(id),
                "key": .string(actionImageKey(action)),
                "title": .string(action.text ?? ""),
                "titleWidth": .double(Double(titleWidth)),
                "active": .bool(action.active),
                "interactive": .bool(action.interactive && action.activeImage != nil),
                "enabled": .bool(action.enabled),
                "loading": .bool(action.loading),
                "attract": .bool(action.attract),
                "attractSince": nextAttractionStarts[id].map(Value.double) ?? .null,
            ]))
        }
        attractionStarts = nextAttractionStarts
        let tooltipFont = NSFont.medium(.text)
        let tooltips: [Value] = peerCallMicroTooltips(state).map { tooltip in
            let text = tooltip.text
            let size = textSize(text, font: tooltipFont, alignment: .center)
            return .record(["id": .int(tooltip.index), "text": .string(text), "textWidth": .double(Double(size.width)), "textHeight": .double(Double(size.height))])
        }
        let statusTooltipSize = textSize(state.statusTooltip, font: tooltipFont, alignment: .center)
        let secretKey = state.secretKey ?? ""
        let secretKeyRevealed = !secretKey.isEmpty && state.secretKeyViewState == .revealed
        return [
            "width": .double(Double(size.width)),
            "height": .double(Double(size.height)),
            "backingScale": .double(Double(System.backingScale)),
            "title": .string(state.title ?? ""),
            "titleHeight": .double(Double(textSize(state.title, font: .medium(26), width: 300).height)),
            "statusKind": .string(statusKind),
            "statusText": .string(statusText),
            "statusTextHeight": .double(Double(textSize(statusText, font: .roundTimer(.header)).height)),
            "timerStart": .double(timerStart),
            "timerRowX": .double(Double(timerRowX)),
            "timerTextHeight": .double(Double(timerTextHeight)),
            "reception": .int(Int(reception)),
            "statusTooltip": .string(state.statusTooltip ?? ""),
            "statusTooltipWidth": .double(Double(statusTooltipSize.width)),
            "statusTooltipHeight": .double(Double(statusTooltipSize.height)),
            "participants": participantsRecord(state.externalState.participants, avatars: participantAvatars),
            "tooltips": .list(tooltips),
            "actions": .list(items),
            "declines": .bool(state.actions.contains(where: { $0.stableId == .accept })),
            "settingsVisible": .bool(state.externalState.conferenceReference == nil),
            "inviteVisible": .bool(state.externalState.conferenceReference == nil && state.externalState.supportsConferenceCalls),
            "controlsEnabled": .bool(state.isActive),
            "hideOutside": .bool(hideOutside),
            "secretKey": .string(secretKey),
            "secretKeyRevealed": .bool(secretKeyRevealed),
            "largeVideo": .bool(largeVideo),
            "avatarVisible": .bool(!largeVideo),
            "insertingAvatar": .bool(false),
            "metal": .bool(appearance.metal),
            "backgroundColors": .list(appearance.colors.map { .string($0.hexString) }),
            "blobColor": .string(appearance.colors[0].hexString),
            "avatar": .string(appearance.avatar),
            "keyAnimationDuration": .double(keyAnimationDuration),
            "secretKeyInfo": .list(secretKeyRevealed ? secretKeyInfo(state.compactTitle) : []),
            "secretKeyOKColor": .string(secretKeyRevealed ? darkPalette.grayIcon.hexString : "clear"),
        ]
    }

    private static func participantsRecord(_ participants: [EnginePeer], avatars: (any PeerCallParticipantAvatars)?) -> Value {
        let peers = participants.prefix(3).map { $0._asPeer() }
        avatars?.update(peers)
        guard !peers.isEmpty else { return .null }
        let images: [Value] = peers.enumerated().map { index, peer in
            .record([
                "id": .string(String(peer.id.toInt64())),
                "image": .string(avatars?.imageName(peer.id, clipped: index > 0) ?? ""),
            ])
        }
        let title = L.chat.groupCallMembers(participants.count)
        let size = textSize(title, font: .medium(.text))
        return .record([
            "title": .string(title),
            "textWidth": .double(Double(size.width)),
            "textHeight": .double(Double(size.height)),
            "avatars": .list(images),
        ])
    }

    private static func textSize(_ text: String?, font: NSFont, width: CGFloat = .greatestFiniteMagnitude, maximumNumberOfLines: Int? = nil, alignment: TextSystem.AttributedTextAlignment = .natural) -> CGSize {
        guard let text, !text.isEmpty else { return .zero }
        let attributed = NSAttributedString.initialize(string: text, color: .white, font: font)
        return TextSystem.shapeAttributedText(attributed, maxWidth: width, alignment: alignment, lineLimit: maximumNumberOfLines)?.size ?? .zero
    }

    private static func secretKeyInfo(_ title: String) -> [Value] {
        let medium = NSFont.medium(.text)
        let text = NSAttributedString.initialize(string: L.peerCall.screenE2EInfo(title, "100%"), font: .normal(.text)).detectBold(with: medium)
        let string = text.string as NSString
        var spans: [Value] = []
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { font, range, _ in
            var span: [String: Value] = ["text": .string(string.substring(with: range))]
            if font as? NSFont == medium {
                span["weight"] = .string("medium")
            }
            spans.append(.record(span))
        }
        return spans
    }
}

