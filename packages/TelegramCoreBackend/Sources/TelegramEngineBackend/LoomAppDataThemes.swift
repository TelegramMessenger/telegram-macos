import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
    func saveTheme(_ name: String, slug: String?, _ call: LoomCall) {
        guard let draft = hooks.themeDraft(call, slug == nil ? nil : name),
              slug == nil || (draft.cloud != nil && hooks.accountManager != nil) else { return call.fail("failed") }
        var resource: MediaResource?, temporary: URL?
        if let palette = draft.palette {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("palette")
            let data = Data(palette.utf8)
            guard (try? data.write(to: file, options: .atomic)) != nil else { return call.fail("failed") }
            resource = LocalFileReferenceMediaResource(localFilePath: file.path, randomId: Int64.random(in: Int64.min ... Int64.max), isUniquelyReferencedTemporaryFile: true, size: Int64(data.count))
            temporary = file
        }
        let request: Signal<CreateThemeResult, CreateThemeError>
        if let slug, let cloud = draft.cloud, let manager = hooks.accountManager {
            request = updateTheme(account: engine.account, accountManager: manager, theme: cloud, title: name, slug: slug, resource: resource, thumbnailData: draft.preview, settings: nil)
        } else {
            request = TelegramCore.createTheme(account: engine.account, title: name, resource: resource, thumbnailData: draft.preview, settings: nil)
        }
        let signal = request |> mapToSignal { result -> Signal<Void, CreateThemeError> in
            guard case let .result(updated) = result else { return .complete() }
            return draft.applied(updated) |> castError(CreateThemeError.self)
        } |> take(1) |> then(.fail(.generic)) |> afterDisposed { [temporary] in if let temporary { try? FileManager.default.removeItem(at: temporary) } }
        complete(call, signal, value: { _ in slug == nil ? .null : true }, error: { error in
            guard slug != nil else { return "failed" }
            switch error {
            case .slugOccupied: return "taken"
            case .slugInvalid: return "invalid"
            case .generic: return "failed"
            }
        })
    }
}
