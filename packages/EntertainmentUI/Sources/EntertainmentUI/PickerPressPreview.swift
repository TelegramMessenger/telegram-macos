import InputDataUI
import PlatformServices
import LoomCore
import LoomUI
import PickerHitTest
import TelegramCore
import TelegramMedia

final class PickerPressPreview: QuickPreviewSource {
    enum Picker: String {
        case emoji, gif, pack, grid
    }

    private enum Reference: String {
        case savedGif, stickerPack, emojiOrStickerPack
    }

    private struct Plan {
        let reference: Reference
        let requiresPack: Bool
        let cellAnchor: Bool
        let players: [QuickPreviewMedia.Kind?]
    }

    private static let plans: [Picker: Plan] = {
        let document = try? LoomScreenSource.bundled(id: "entertainment.picker.press-preview", bundle: .module).bundledDocument()
        let records = document?.state.first { $0.name == "pickerPlans" }?.initial.asList ?? []
        return Dictionary(uniqueKeysWithValues: records.compactMap { record in
            guard case let .record(fields) = record, let name = fields["picker"]?.asString,
                  let picker = Picker(rawValue: name), let referenceName = fields["reference"]?.asString,
                  let reference = Reference(rawValue: referenceName),
                  let players = fields["players"]?.asList, players.count == 32 else { return nil }
            let plan = Plan(reference: reference, requiresPack: fields["requiresPack"]?.isTruthy == true,
                            cellAnchor: fields["cellAnchor"]?.isTruthy == true,
                            players: players.map { $0.asString.flatMap(QuickPreviewMedia.Kind.init(rawValue:)) })
            return (picker, plan)
        })
    }()

    private weak var view: LoomView?
    private let plan: Plan?
    private let file: (String) -> TelegramMediaFile?
    private let cell: (String) -> PlatformHost?

    init(view: LoomView, picker: Picker, cell: @escaping (String) -> PlatformHost? = { _ in nil }, file: @escaping (String) -> TelegramMediaFile?) {
        self.view = view
        self.plan = Self.plans[picker]
        self.file = file
        self.cell = cell
    }

    func media(at point: NSPoint) -> String? { hit(at: point) { $0 } }

    private func hit<T>(at point: NSPoint, resolve: (String) -> T?) -> T? {
        guard let view, let plan else { return nil }
        return pickerHit(
            at: view.convert(point, from: nil), visible: view.visibleRect, root: view.runtime.root,
            cellPrefix: plan.cellAnchor ? StickerGridMedia.mediaPrefix + "c:" : nil,
            mediaKey: { $0.kind == .media ? $0.style.image : nil }, frame: view.rect(of:),
            children: \.children, resolve: resolve
        )
    }

    func previewTarget(atWindowPoint point: NSPoint) -> QuickPreviewTarget? {
        guard let plan else { return nil }
        let file: TelegramMediaFile
        let anchor: PlatformHost?
        if plan.cellAnchor {
            guard let name = media(at: point), let resolved = self.file(name) else { return nil }
            file = resolved
            anchor = cell(name)
        } else {
            guard let resolved = hit(at: point, resolve: self.file) else { return nil }
            file = resolved
            anchor = nil
        }
        let flags = (file.isVideoSticker ? 1 : 0) | (file.isWebm ? 2 : 0) | (file.isAnimatedSticker ? 4 : 0)
            | (file.isCustomEmoji ? 8 : 0) | (file.isStaticSticker ? 16 : 0)
        guard let player = plan.players[flags] else { return nil }

        let reference: FileMediaReference
        if plan.reference == .savedGif {
            reference = .savedGif(media: file)
        } else {
            let emojiPack = plan.reference == .emojiOrStickerPack ? file.emojiReference : nil
            let pack = emojiPack ?? file.stickerReference
            guard !plan.requiresPack || pack != nil else { return nil }
            reference = pack.map { .stickerPack(stickerPack: $0, media: file) } ?? .standalone(media: file)
        }
        return (.file(reference, player), anchor.map { QuickPreviewAnchor(view: $0) })
    }
}
