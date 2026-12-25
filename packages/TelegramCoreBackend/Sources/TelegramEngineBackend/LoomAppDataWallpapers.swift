import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
import ThemeSettings

extension LoomAppDataAccountHooks {
    public typealias WallpapersHost = (
        channelInit: (LoomCall) -> (peerId: PeerId, selected: (Bool, TelegramWallpaper?))?,
        channelObserve: (LoomCall, Signal<TelegramWallpaper?, NoError>, @escaping (Value) -> Void) -> () -> Void,
        channelImport: (LoomCall, String, String) -> Void,
        channelCancelImport: (LoomCall) -> Void,
        pickerInit: (LoomCall) -> (selected: Wallpaper, chatPeerId: PeerId?)?,
        pickerAppearance: () -> Signal<(isDark: Bool, accentRgb: UInt32, basicAccentRgb: UInt32, lighterAccentRgb: UInt32, phase: Int), NoError>,
        pickerUpdateThumbs: (LoomCall, [String: Wallpaper]) -> Void,
        pickerPreview: (LoomCall, Wallpaper, TelegramWallpaper?) -> Void,
        pickerImport: (LoomCall, String) -> Void,
        pickerCancelImport: (LoomCall) -> Void,
        previewInit: (LoomCall) -> (wallpaper: Wallpaper, isChat: Bool, chatPeerId: PeerId?, chatPeerName: String?, chatPeerIsUser: Bool, messageId: MessageId?, isCustom: Bool, isLink: Bool, cloudToInstall: (Wallpaper) -> TelegramWallpaper?, onComplete: (TelegramWallpaper?) -> Void)?,
        previewAppearance: () -> Signal<(isDark: Bool, revision: Int), NoError>,
        previewStartMedia: (LoomCall, Wallpaper, Bool, Bool, @escaping (Bool) -> Void) -> MediaResource?,
        previewSetPatterns: (LoomCall, [Wallpaper], [String: Wallpaper], [UInt32]) -> Void,
        previewTints: (LoomCall, Wallpaper) -> (tint: String, tintAlpha: Double, selected: String, selectedAlpha: Double, forBoth: String, forBothAlpha: Double),
        cloudWallpaper: (Wallpaper) -> TelegramWallpaper?,
        previewCropAndCache: (LoomCall, Wallpaper) -> Signal<Wallpaper, NoError>,
        isPremium: () -> Bool
    )
}

private extension Wallpaper {
    var apiGalleryKind: String {
        switch self {
        case .none: "default"
        case .builtin: "builtin"
        case .color: "color"
        case .gradient: "gradient"
        case let .file(_, _, _, pattern, _): pattern ? "pattern" : "photo"
        case .image: "photo"
        case .custom: "custom"
        case .emoticon: "emoticon"
        }
    }
}

final class LoomAppDataWallpapersStore {
    struct PickerItem {
        let id: String, wallpaper: Wallpaper, cloudWallpaper: TelegramWallpaper?, selected, isDark: Bool
        var kind: String { wallpaper.apiGalleryKind }
        var canPreview: Bool { ["photo", "pattern", "color", "gradient"].contains(kind) }
        var colors: [Int] { kind == "color" || kind == "gradient" ? wallpaper.settings.colors.map(Int.init) : [] }
        var rotation: Int { kind == "gradient" ? Int(wallpaper.settings.rotation ?? 0) : 0 }
        var thumb: String {
            switch wallpaper {
            case .builtin: return "wallpaperPicker:builtin"
            case let .image(representations, _):
                guard let largest = representations.max(by: { Int64($0.dimensions.width) * Int64($0.dimensions.height) < Int64($1.dimensions.width) * Int64($1.dimensions.height) }) else { return "" }
                return "wallpaperPicker:image-\(largest.resource.id.stringRepresentation)"
            case let .file(_, file, settings, isPattern, _):
                let colors = settings.colors.map(String.init).joined(separator: ",")
                let tone = isPattern ? "-\(isDark ? "d" : "l")" : ""
                return "wallpaperPicker:file-\(file.fileId.id)-\(isPattern ? 1 : 0)-\(settings.intensity ?? -1)-\(settings.rotation ?? 0)-\(colors)\(tone)"
            default: return ""
            }
        }
        var value: Value {
            var fields: [String: Value] = [
                "id": .string(id), "kind": .string(kind), "cloud": .bool(cloudWallpaper != nil),
                "selected": .bool(selected), "colors": .list(colors.map(Value.int)), "rotation": .int(rotation), "thumb": .string(thumb),
            ]
            if case let .emoticon(emoticon) = wallpaper { fields["emoticon"] = .string(emoticon) }
            return .record(fields)
        }
    }

    var pickerItems: [ObjectIdentifier: [String: PickerItem]] = [:]
    var previews: [ObjectIdentifier: WallpaperPreviewSession] = [:]
}

final class WallpaperPreviewSession {
    private struct PreviewState: Equatable {
        var wallpaper: Wallpaper, intensity: Int32, patternRevision: Int, fetching: Bool
        var fetchProgress: Double, imageRevision: Int, themeRevision: Int, hasLoadedImage: Bool
    }

    private let engine: TelegramEngine, hooks: LoomAppDataAccountHooks, host: LoomAppDataAccountHooks.WallpapersHost
    private let initialWallpaper: Wallpaper, isChat: Bool, chatPeerId: PeerId?, chatPeerName: String?, chatPeerIsUser: Bool
    private let messageId: MessageId?, isCustom: Bool, isLink: Bool
    private let cloudToInstall: (Wallpaper) -> TelegramWallpaper?, onComplete: (TelegramWallpaper?) -> Void
    private var state: PreviewState, isDark = false
    private let statePromise: ValuePromise<PreviewState>
    private var patterns: [Wallpaper] = [], patternById: [String: Wallpaper] = [:]
    private let patternsDisposable = MetaDisposable(), statusDisposable = MetaDisposable(), appearanceDisposable = MetaDisposable()

    init(engine: TelegramEngine, hooks: LoomAppDataAccountHooks, host: LoomAppDataAccountHooks.WallpapersHost,
         wallpaper: Wallpaper, isChat: Bool, chatPeerId: PeerId?, chatPeerName: String?, chatPeerIsUser: Bool,
         messageId: MessageId?, isCustom: Bool, isLink: Bool,
         cloudToInstall: @escaping (Wallpaper) -> TelegramWallpaper?, onComplete: @escaping (TelegramWallpaper?) -> Void) {
        (self.engine, self.hooks, self.host) = (engine, hooks, host)
        (self.initialWallpaper, self.isChat, self.chatPeerId, self.chatPeerName, self.chatPeerIsUser) = (wallpaper, isChat, chatPeerId, chatPeerName, chatPeerIsUser)
        (self.messageId, self.isCustom, self.isLink, self.cloudToInstall, self.onComplete) = (messageId, isCustom, isLink, cloudToInstall, onComplete)
        let initial = PreviewState(wallpaper: wallpaper, intensity: wallpaper.settings.intensity ?? 80, patternRevision: 0, fetching: false, fetchProgress: 0, imageRevision: 0, themeRevision: 0, hasLoadedImage: false)
        self.state = initial
        self.statePromise = ValuePromise(initial, ignoreRepeated: true)
    }
    deinit { patternsDisposable.dispose(); statusDisposable.dispose(); appearanceDisposable.dispose() }

    private func mutate(_ f: (inout PreviewState) -> Void) { f(&state); statePromise.set(state) }
    private static func colorSettings(_ wallpaper: Wallpaper) -> WallpaperSettings {
        if case .image = wallpaper { return WallpaperSettings() }
        return wallpaper.settings
    }
    private static func patternId(_ wallpaper: Wallpaper) -> String? {
        if case let .file(_, file, _, _, _) = wallpaper, let id = file.id?.id { return String(id) }
        return nil
    }
    private static func updatingColors(_ wallpaper: Wallpaper, colors: [UInt32], rotation: Int32?) -> Wallpaper {
        switch wallpaper {
        case let .file(_, _, settings, _, _):
            return wallpaper.withUpdatedSettings(WallpaperSettings(blur: settings.blur, motion: settings.motion, colors: colors, intensity: settings.intensity, rotation: rotation))
        default:
            if colors.count == 1, let first = colors.first { return .color(first) }
            return .gradient(nil, colors, rotation)
        }
    }

    func start(call: LoomCall, emit: @escaping (Value) -> Void) -> () -> Void {
        refreshMedia(call: call, synchronous: true, force: false)
        let patternSignal = engine.themes.wallpapers() |> map { wallpapers -> [Wallpaper] in
            var seen = Set<Int64>(), result: [Wallpaper] = []
            for wp in wallpapers {
                if case let .file(file) = wp, file.isPattern {
                    let converted = Wallpaper(wp)
                    if case let .file(_, mediaFile, _, _, _) = converted, let id = mediaFile.id?.id, !seen.contains(id) {
                        seen.insert(id); result.append(converted)
                    }
                }
            }
            return result
        } |> deliverOnMainQueue
        patternsDisposable.set(patternSignal.start(next: { [weak self] list in
            guard let self else { return }
            self.patterns = list
            var map: [String: Wallpaper] = [:]
            for wp in list { if let key = Self.patternId(wp) { map[key] = wp } }
            self.patternById = map
            self.host.previewSetPatterns(call, list, map, Self.colorSettings(self.state.wallpaper).colors)
            self.mutate { $0.patternRevision += 1 }
        }))
        appearanceDisposable.set((host.previewAppearance() |> deliverOnMainQueue).start(next: { [weak self] dark, rev in
            guard let self else { return }
            let changed = self.isDark != dark
            self.isDark = dark
            self.mutate { $0.themeRevision = rev }
            if changed { self.refreshMedia(call: call, synchronous: false, force: true) }
        }))
        let stateDisp = (statePromise.get() |> deliverOnMainQueue).start(next: { [weak self] current in
            guard let self else { return }
            emit(self.record(current, call: call))
        })
        return { [weak self] in
            stateDisp.dispose()
            self?.patternsDisposable.dispose()
            self?.appearanceDisposable.dispose()
        }
    }

    private func refreshMedia(call: LoomCall, synchronous: Bool, force: Bool) {
        host.previewSetPatterns(call, patterns, patternById, Self.colorSettings(state.wallpaper).colors)
        let resource = host.previewStartMedia(call, state.wallpaper, synchronous, force) { [weak self] hasImage in
            self?.mutate { s in s.hasLoadedImage = hasImage; s.imageRevision += 1 }
        }
        guard let resource else {
            statusDisposable.set(nil)
            mutate { s in s.fetching = false; s.fetchProgress = 0 }
            return
        }
        let signal = engine.account.postbox.mediaBox.resourceStatus(resource, approximateSynchronousValue: synchronous) |> deliverOnMainQueue
        statusDisposable.set(signal.start(next: { [weak self] status in
            guard let self else { return }
            switch status {
            case let .Fetching(_, progress), let .Paused(progress):
                self.mutate { s in s.fetching = true; s.fetchProgress = Double(progress) }
            case .Local:
                self.mutate { s in s.fetching = false; s.fetchProgress = 1.0 }
            case .Remote: break
            }
        }))
    }

    func toggleBlur(_ call: LoomCall) {
        mutate { $0.wallpaper = $0.wallpaper.withUpdatedBlurrred(!$0.wallpaper.isBlurred) }
        refreshMedia(call: call, synchronous: false, force: false)
    }
    func setColors(_ colors: [UInt32], rotation: Int32?, _ call: LoomCall) {
        mutate { $0.wallpaper = Self.updatingColors($0.wallpaper, colors: colors, rotation: rotation) }
        refreshMedia(call: call, synchronous: false, force: false)
    }
    func rotate(_ degrees: Int32?, _ call: LoomCall) {
        let colors = Self.colorSettings(state.wallpaper).colors
        guard !colors.isEmpty else { return }
        mutate { $0.wallpaper = Self.updatingColors($0.wallpaper, colors: colors, rotation: degrees) }
    }
    func selectPattern(_ id: String, _ call: LoomCall) {
        let settings = state.wallpaper.settings
        let updated: Wallpaper
        if id.isEmpty || id == "none" {
            guard case .file = state.wallpaper, let first = settings.colors.first else { return }
            updated = settings.colors.count == 1 ? .color(first) : .gradient(nil, settings.colors, nil)
        } else if let pattern = patternById[id] {
            let colors: [UInt32]
            switch state.wallpaper {
            case .gradient: colors = settings.colors.map { $0 | 0xff000000 }
            case .color, .file: colors = settings.colors
            default: return
            }
            updated = pattern.withUpdatedSettings(WallpaperSettings(colors: colors, intensity: state.intensity, rotation: settings.rotation))
        } else { return }
        mutate { $0.wallpaper = updated }
        refreshMedia(call: call, synchronous: false, force: false)
    }
    func setIntensity(_ value: Int32, _ call: LoomCall) {
        guard value != state.intensity else { return }
        mutate { s in
            s.intensity = value
            if case let .file(_, _, settings, isPattern, _) = s.wallpaper, isPattern {
                s.wallpaper = s.wallpaper.withUpdatedSettings(WallpaperSettings(blur: settings.blur, motion: settings.motion, colors: settings.colors, intensity: value, rotation: settings.rotation))
            }
        }
        refreshMedia(call: call, synchronous: false, force: false)
    }
    func apply(bothPeer: Bool, _ call: LoomCall) {
        let current = state.wallpaper, engine = engine, accountManager = hooks.accountManager
        let cloud = host.cloudWallpaper, cloudToInstall = self.cloudToInstall, onComplete = self.onComplete, isLink = self.isLink
        if isCustom {
            _ = host.previewCropAndCache(call, current).start(next: { onComplete(cloud($0)) })
            return
        }
        if isChat || messageId != nil {
            let bump: Signal<Void, NoError> = accountManager.map { updateThemeInteractivetly(accountManager: $0, f: { $0.withUpdatedBubbled(true) }) } ?? .single(())
            _ = (bump |> deliverOnMainQueue).start(completed: { [chatPeerId, messageId] in
                let complete: Signal<Never, NoError>
                switch current {
                case let .image(representations, settings):
                    if let peerId = chatPeerId {
                        engine.account.pendingPeerMediaUploadManager.add(peerId: peerId, content: .wallpaper(wallpaper: .image(representations, settings), forBoth: bothPeer))
                    }
                    complete = .complete()
                default:
                    if let peerId = chatPeerId {
                        complete = engine.themes.setChatWallpaper(peerId: peerId, wallpaper: cloud(current), forBoth: bothPeer) |> `catch` { _ in .complete() }
                    } else if let messageId {
                        complete = engine.themes.setExistingChatWallpaper(messageId: messageId, settings: current.settings, forBoth: bothPeer) |> `catch` { _ in .complete() } |> ignoreValues
                    } else { complete = .complete() }
                }
                _ = complete.start()
                onComplete(cloud(current))
            })
            return
        }
        _ = host.previewCropAndCache(call, current).start(next: { wallpaper in
            let save: Signal<Void, NoError> = accountManager.map {
                updateThemeInteractivetly(accountManager: $0, f: { $0.updateWallpaper { $0.withUpdatedWallpaper(wallpaper) }.saveDefaultWallpaper().withSavedAssociatedTheme().withUpdatedBubbled(true) })
            } ?? .single(())
            _ = (save |> deliverOnMainQueue).start(completed: {
                var stats: [Signal<Void, NoError>] = []
                if let cloud = cloudToInstall(current) {
                    stats.append(installWallpaper(account: engine.account, wallpaper: cloud))
                    if isLink { stats.append(saveWallpaper(account: engine.account, wallpaper: cloud)) }
                }
                _ = combineLatest(stats).start()
                onComplete(cloud(wallpaper))
            })
        })
    }

    private func record(_ s: PreviewState, call: LoomCall) -> Value {
        let kind = s.wallpaper.apiGalleryKind
        let wallpaperKind = ["color", "gradient", "photo", "pattern"].contains(kind) ? kind : "builtin"
        let hasPattern = kind == "pattern"
        let slug: String = if case let .file(value, _, _, _, _) = s.wallpaper { value } else { "" }
        let initialKind: String = switch initialWallpaper {
        case .file: "file"
        case .image: "image"
        case .color, .gradient: initialWallpaper.apiGalleryKind
        default: "builtin"
        }
        let tints = host.previewTints(call, s.wallpaper)
        let patternRecords: [Value] = patterns.enumerated().compactMap { idx, pattern in
            Self.patternId(pattern).map { pid in .record(["id": .string(pid), "selected": .bool(hasPattern && pattern.isSemanticallyEqual(to: s.wallpaper)), "index": .int(idx)]) }
        }
        return .record([
            "ready": true, "wallpaperKind": .string(wallpaperKind),
            "argb": .list(Self.colorSettings(s.wallpaper).colors.map { .int(Int($0)) }),
            "rotation": Self.colorSettings(s.wallpaper).rotation.map { .int(Int($0)) } ?? .null,
            "wallpaperIntensity": s.wallpaper.settings.intensity.map { .int(Int($0)) } ?? .null, "slug": .string(slug),
            "linkPrefix": .string(hooks.context?.meUrlPrefix ?? "https://t.me/"), "patternImage": .string(s.hasLoadedImage ? "wpLoaded:\(s.imageRevision)" : ""),
            "invert": .bool(isDark), "previewKey": .string("\(s.themeRevision)"),
            "isBlurred": .bool(s.wallpaper.isBlurred), "hasPattern": .bool(hasPattern), "initialKind": .string(initialKind),
            "initialPattern": .bool(initialWallpaper.apiGalleryKind == "pattern"),
            "chatPeerName": chatPeerName.map(Value.string) ?? .null, "chatPeerIsUser": .bool(chatPeerIsUser),
            "premium": .bool(host.isPremium()), "custom": .bool(isCustom), "fetching": .bool(s.fetching),
            "fetchProgress": .double(s.fetchProgress), "pillTint": .string(tints.tint), "pillTintAlpha": .double(tints.tintAlpha),
            "pillTintSelected": .string(tints.selected), "pillTintSelectedAlpha": .double(tints.selectedAlpha),
            "forBothTintSelected": .string(tints.forBoth), "forBothTintSelectedAlpha": .double(tints.forBothAlpha),
            "patterns": .list(patternRecords), "intensity": .int(Int(s.intensity)),
        ])
    }
}

extension LoomAppDataAccountBackend {
    func startChannelWallpapers(_ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
        guard let host = hooks.wallpapersHost(), let info = host.channelInit(call) else { emit(.null); return {} }
        let installed: Signal<TelegramWallpaper?, NoError> = info.selected.0
            ? .single(info.selected.1)
            : (engine.data.get(EngineItem.Peer.CachedData(id: info.peerId)) |> map { ($0 as? CachedChannelData)?.wallpaper })
        return host.channelObserve(call, installed, emit)
    }

    func startWallpaperPicker(_ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
        guard let host = hooks.wallpapersHost(), let info = host.pickerInit(call), let origin = call.origin else { emit(.null); return {} }
        let key = ObjectIdentifier(origin), store = wallpapersStore, selected = info.selected
        let signal = combineLatest(engine.themes.wallpapers(), host.pickerAppearance()) |> deliverOnMainQueue
        let disposable = signal.start(next: { wallpapers, app in
            let fallback = Wallpaper.color(app.accentRgb != app.basicAccentRgb ? app.basicAccentRgb : app.lighterAccentRgb)
            let primary: Wallpaper = if case .gradient = selected { selected } else { fallback }
            var items = [
                LoomAppDataWallpapersStore.PickerItem(id: "default", wallpaper: .none, cloudWallpaper: nil, selected: selected.isSemanticallyEqual(to: .none), isDark: app.isDark),
                LoomAppDataWallpapersStore.PickerItem(id: "accent", wallpaper: primary, cloudWallpaper: nil, selected: selected.isSemanticallyEqual(to: primary), isDark: app.isDark),
            ]
            switch selected {
            case .none, .color, .gradient: break
            default:
                let cloud = wallpapers.first { Wallpaper($0).isSemanticallyEqual(to: selected) }
                items.append(.init(id: "selection", wallpaper: selected, cloudWallpaper: cloud, selected: true, isDark: app.isDark))
            }
            var seen: [String: Int] = [:]
            for cloud in wallpapers {
                let wallpaper = Wallpaper(cloud)
                let baseId: String
                switch cloud {
                case let .file(file):
                    guard !file.isPattern || !file.settings.colors.isEmpty else { continue }
                    baseId = "file-\(file.id)"
                case let .builtin(settings): baseId = "builtin-\(settings.colors.map(String.init).joined(separator: "-"))"
                case let .color(color): baseId = "color-\(color)"
                case let .gradient(gradient): baseId = "gradient-\(gradient.id ?? 0)-\(gradient.colors.map(String.init).joined(separator: "-"))"
                case let .image(images, _): baseId = "image-\(images.last?.resource.id.stringRepresentation ?? "")"
                case let .emoticon(emoticon): baseId = "emoji-\(emoticon)"
                }
                guard !selected.isSemanticallyEqual(to: wallpaper) else { continue }
                let occurrence = seen[baseId, default: 0]
                seen[baseId] = occurrence + 1
                items.append(.init(id: "cloud-\(baseId)-\(occurrence)", wallpaper: wallpaper, cloudWallpaper: cloud, selected: false, isDark: app.isDark))
            }
            let thumbs = Dictionary(items.compactMap { $0.thumb.isEmpty ? nil : ($0.thumb, $0.wallpaper) }, uniquingKeysWith: { _, latest in latest })
            host.pickerUpdateThumbs(call, thumbs)
            store.pickerItems[key] = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
            emit(.record(["ready": true, "items": .list(items.map(\.value)), "phase": .int(app.phase)]))
        })
        return { disposable.dispose(); store.pickerItems[key] = nil }
    }

    func startWallpaperPreview(_ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
        guard let host = hooks.wallpapersHost(), let info = host.previewInit(call), let origin = call.origin else { emit(.null); return {} }
        let key = ObjectIdentifier(origin), store = wallpapersStore
        let session = WallpaperPreviewSession(engine: engine, hooks: hooks, host: host, wallpaper: info.wallpaper, isChat: info.isChat, chatPeerId: info.chatPeerId, chatPeerName: info.chatPeerName, chatPeerIsUser: info.chatPeerIsUser, messageId: info.messageId, isCustom: info.isCustom, isLink: info.isLink, cloudToInstall: info.cloudToInstall, onComplete: info.onComplete)
        store.previews[key] = session
        let stop = session.start(call: call, emit: emit)
        return { stop(); if store.previews[key] === session { store.previews[key] = nil } }
    }

    func performWallpapersAction(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        guard let host = hooks.wallpapersHost() else { return }
        let key = call.origin.map(ObjectIdentifier.init)
        let preview = key.flatMap { wallpapersStore.previews[$0] }
        switch requestAction.fields {
        case .channelWallpapersImportFile(let inputSelected, let inputEvent): host.channelImport(call, inputSelected, inputEvent)
        case .channelWallpapersCancelImport: host.channelCancelImport(call)
        case .importWallpaper(let inputEvent): host.pickerImport(call, inputEvent)
        case .cancelWallpaperImport: host.pickerCancelImport(call)
        case .previewWallpaper(let inputId):
            guard let key, let item = wallpapersStore.pickerItems[key]?[inputId], item.canPreview else { return }
            host.pickerPreview(call, item.wallpaper, item.cloudWallpaper)
        case .applyWallpaper(let inputId):
            guard let key, let item = wallpapersStore.pickerItems[key]?[inputId], !item.canPreview else { return }
            if let peerId = host.pickerInit(call)?.chatPeerId {
                _ = engine.themes.setChatWallpaper(peerId: peerId, wallpaper: nil, forBoth: false).start()
            } else if let accountManager = hooks.accountManager {
                _ = updateThemeInteractivetly(accountManager: accountManager, f: { $0.updateWallpaper { $0.withUpdatedWallpaper(item.wallpaper) }.saveDefaultWallpaper() }).start()
            }
        case .deleteWallpaper(let inputId):
            guard let key, let item = wallpapersStore.pickerItems[key]?[inputId], let cloud = item.cloudWallpaper,
                  !item.selected, item.kind != "default", item.kind != "builtin" else { return }
            _ = deleteWallpaper(account: engine.account, wallpaper: cloud).start()
        case .wallpaperPreviewToggleBlur: preview?.toggleBlur(call)
        case .wallpaperPreviewSetColors(let values, let inputDegrees):
            let colors = values.compactMap { $0.asInt.flatMap(UInt32.init(exactly:)) }
            guard colors.count == values.count else { return }
            preview?.setColors(colors, rotation: inputDegrees.flatMap(Int32.init(exactly:)), call)
        case .wallpaperPreviewRotate(let inputDegrees): preview?.rotate(inputDegrees.map { Int32(clamping: $0) }, call)
        case .wallpaperPreviewSelectPattern(let inputId): preview?.selectPattern(inputId, call)
        case .wallpaperPreviewSetIntensity(let inputValue): if let v = Int32(exactly: inputValue) { preview?.setIntensity(v, call) }
        case .wallpaperPreviewApply(let inputForBoth): preview?.apply(bothPeer: inputForBoth, call)
        default: break
        }
    }
}
