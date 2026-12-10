import AppKit
import LocalAgent
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TGUIKit

enum DictatorLoomLibrary {
    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.dictator])
        let installer = DictatorInstaller.shared
        let service = AIAssistantService.shared
        let dataFolder = LocalAgentPermissions.defaultURL.deletingLastPathComponent()
        var prepared = false
        libraries.implementSource("dictator.status") { _, _, update in
            if !prepared {
                prepared = true
                installer.refresh()
                if case .available = installer.value.notice {
                } else if installer.value.task == .idle {
                    installer.clearNotice()
                }
            }
            let disposable = (combineLatest(installer.state, service.enabled, service.connection) |> deliverOnMainQueue).start(next: { state, enabled, connection in
                update(.record([
                    "app": state.app.map { app in
                        .record(["path": .string(app.url.path), "version": .string(app.version), "build": .int(app.build), "running": .bool(app.running)])
                    } ?? .null,
                    "task": task(state.task),
                    "notice": notice(state.notice),
                    "connection": connectionValue(connection),
                    "enabled": .bool(enabled),
                    "managesApp": .bool(DictatorInstaller.managesApp),
                    "dataPath": .string(dataFolder.path),
                    "homePath": .string(FileManager.default.homeDirectoryForCurrentUser.path),
                ]))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("dictator.install") { args, call in
            let event = args[0].text
            installer.install(account: context.account, openRelease: { link in
                call.send(event, [])
                DispatchQueue.main.async {
                    DictatorReleaseLink.open?(context, link)
                }
            })
        }
        libraries.implementAction("dictator.open") { _, _ in
            installer.open()
        }
        libraries.implementAction("dictator.check") { _, _ in
            installer.checkForUpdates(account: context.account)
        }
        libraries.implementAction("dictator.update") { args, call in
            guard case let .available(release) = installer.value.notice, release.build == args[1].asInt else { return }
            let event = args[0].text
            installer.update(to: release, account: context.account, openRelease: { link in
                call.send(event, [])
                DispatchQueue.main.async {
                    DictatorReleaseLink.open?(context, link)
                }
            })
        }
        libraries.implementAction("dictator.showInFinder") { args, _ in
            let url = args[0].isTruthy ? dataFolder : installer.value.app?.url
            if let url, FileManager.default.fileExists(atPath: url.path) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        }
        libraries.implementAction("dictator.uninstall") { _, _ in
            installer.uninstall()
        }
        return libraries
    }

    static func images(fallback: LoomImageSource?) -> LoomImageSource {
        Images(fallback: fallback)
    }

    private static func connectionValue(_ connection: AIAssistantConnection) -> Value {
        switch connection {
        case .notRunning:
            return .record(["kind": .string("notRunning")])
        case .unreachable:
            return .record(["kind": .string("unreachable")])
        case let .connected(status):
            return .record([
                "kind": .string("connected"),
                "phase": .string(status.phase.rawValue),
                "ready": .bool(status.ready),
                "paired": .bool(status.paired),
                "hasKey": .bool(status.hasKey),
                "signInEnded": .bool(status.signInEnded),
            ])
        }
    }

    private static func task(_ task: DictatorTask) -> Value {
        switch task {
        case .idle: return .record(["kind": .string("idle")])
        case .checking: return .record(["kind": .string("checking")])
        case let .downloading(percent): return .record(["kind": .string("downloading"), "progress": .int(percent)])
        case .installing: return .record(["kind": .string("installing")])
        case .quitting: return .record(["kind": .string("quitting")])
        case .removing: return .record(["kind": .string("removing")])
        }
    }

    private static func notice(_ notice: DictatorNotice?) -> Value {
        switch notice {
        case .none: return .null
        case .upToDate: return .record(["kind": .string("upToDate")])
        case .local: return .record(["kind": .string("local")])
        case .uninstalled: return .record(["kind": .string("uninstalled")])
        case let .installed(title): return .record(["kind": .string("installed"), "title": .string(title)])
        case let .updated(title): return .record(["kind": .string("updated"), "title": .string(title)])
        case let .failed(text): return .record(["kind": .string("failed"), "title": .string(text)])
        case let .available(release):
            let sizeText: Value = release.length > 0 ? .string(ByteCountFormatter.string(fromByteCount: release.length, countStyle: .file)) : .null
            return .record([
                "kind": .string("available"),
                "version": .string(release.version),
                "build": .int(release.build),
                "sizeText": sizeText,
            ])
        }
    }

    private final class Images: LoomImageSource {
        private let fallback: LoomImageSource?

        init(fallback: LoomImageSource?) {
            self.fallback = fallback
        }

        func handles(_ name: String) -> Bool {
            name == "dictator:artwork" || fallback?.handles(name) == true
        }

        func appliesTransforms(_ name: String) -> Bool {
            name != "dictator:artwork" && fallback?.appliesTransforms(name) == true
        }

        func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
            fallback?.inlineMedia(id, size: size, tint: tint)
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            guard name != "dictator:artwork", let fallback else { return loadImage(name, size: size, scale: scale, update: update) }
            return fallback.loadImage(name, size: size, scale: scale, options: options, update: update)
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            guard name == "dictator:artwork" else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
            update(DictatorArtwork.icon(size: 80), false)
            return nil
        }
    }
}
