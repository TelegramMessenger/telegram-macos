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
    func styleWrite(_ requestWrite: LoomWriteRequest, _ call: LoomCall) {
        let held = hooks.analytics(call)()
        if requestWrite.operation == .createStyle {
            complete(call, createStyle(requestWrite) |> afterDisposed { withExtendedLifetime(held) {} }, value: { $0.map { .string(String($0)) } ?? .null }, error: { $0 })
        } else if case let .editStyle(key, hash, title, prompt, display, file) = requestWrite.fields, let id = Int64(key), let accessHash = Int64(hash), let fileId = Int64(file) {
            let edit = engine.messages.editAITextStyle(id: id, accessHash: accessHash, displayAuthor: display, emojiFileId: fileId, title: title, prompt: prompt)
            complete(call, edit |> afterDisposed { withExtendedLifetime(held) {} }, error: { _ in "generic" })
        } else if requestWrite.operation == .customStyleSlugs {
            complete(call, engine.messages.composeAIMessageStyles() |> take(1) |> afterDisposed { withExtendedLifetime(held) {} }, value: { styles in
                .list(styles.compactMap { style -> Value? in
                    if case let .custom(custom) = style.content { return .string(custom.slug) }
                    return nil
                })
            })
        } else if case let .styleExample(slug, index) = requestWrite.fields {
            complete(call, engine.messages.getAIComposeToneExample(slug: slug, num: Int32(clamping: index)) |> take(1) |> afterDisposed { withExtendedLifetime(held) {} }, value: { example in
                example.map { .record(["before": .string($0.from.text), "after": .string($0.to.text)]) } ?? .null
            })
        }
    }
    func deleteStyle(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        guard case .deleteStyle(let inputId, let inputAccessHash, let inputForAll) = requestAction.fields else { return }
        guard let id = Int64(inputId), let accessHash = Int64(inputAccessHash) else { return }
        let held = hooks.analytics(call)()
        let signal = inputForAll ? engine.messages.deleteAITextStyle(id: id, accessHash: accessHash) : engine.messages.unsaveAITextStyle(id: id, accessHash: accessHash)
        _ = (signal |> afterDisposed { withExtendedLifetime(held) {} }).startStandalone()
    }
    private func createStyle(_ requestWrite: LoomWriteRequest) -> Signal<Int64?, String> {
        guard case .createStyle(let inputName, let inputPrompt, let inputDisplayAuthor, let inputFileId, let savedLimit) = requestWrite.fields else { return .fail("invalid") }
        guard let fileId = Int64(inputFileId) else { return .fail("generic") }
        return engine.messages.composeAIMessageStyles() |> take(1) |> castError(String.self) |> mapToSignal { [engine] cloudStyles -> Signal<Int64?, String> in
            if cloudStyles.filter({ if case .custom = $0.content { return true } else { return false } }).count >= savedLimit { return .fail("savedLimit") }
            return engine.messages.createAITextStyle(displayAuthor: inputDisplayAuthor, emojiFileId: fileId, title: inputName, prompt: inputPrompt)
            |> map { cloudStyle -> Int64? in
                if case let .custom(custom) = cloudStyle.content { return custom.id }
                return nil
            } |> mapError { error -> String in
                if case .premiumRequired = error { return "savedLimit" }
                return "generic"
            }
        }
    }
}
