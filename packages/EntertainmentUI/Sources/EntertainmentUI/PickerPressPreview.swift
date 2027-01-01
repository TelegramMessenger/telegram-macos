import InputDataUI
import PlatformServices
import LoomUI
import PickerHitTest
import TelegramCore
import TelegramMedia

final class PickerPressPreview: QuickPreviewSource {
    enum Picker: String {
        case emoji, gif, pack, grid
    }

    private typealias Plan = PickerPreviewPlan<QuickPreviewMedia.Kind>

    private static let plans: [Picker: Plan] = {
        let document = try? LoomScreenSource.bundled(id: "entertainment.picker.press-preview", bundle: .module).bundledDocument()
        let records = document?.state.first { $0.name == "pickerPlans" }?.initial.asList ?? []
        return Dictionary(uniqueKeysWithValues: records.compactMap { record in
            guard case let .record(fields) = record, let name = fields["picker"]?.asString,
                  let picker = Picker(rawValue: name), let referenceName = fields["reference"]?.asString,
                  let reference = Plan.Reference(rawValue: referenceName),
                  let players = fields["players"]?.asList,
                  let plan = Plan(reference: reference, requiresPack: fields["requiresPack"]?.isTruthy == true,
                                  cellAnchor: fields["cellAnchor"]?.isTruthy == true,
                                  players: players.map { $0.asString.flatMap(QuickPreviewMedia.Kind.init(rawValue:)) }) else { return nil }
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
        let point = view.convert(point, from: nil)
        for media in view.elements(where: { $0.kind == .media }, limit: .max) {
            if let found = pickerHit(
                at: point, visible: view.visibleRect, root: media, cellPrefix: plan.cellAnchor ? stickerCellPrefix : nil,
                mediaKey: { element in
                    let id = element.style.id
                    if plan.cellAnchor, id.hasPrefix("cell."), let end = id.lastIndex(of: "."), end > id.index(id.startIndex, offsetBy: 4) {
                        return stickerCellPrefix + id[..<end].dropFirst(5) + ":" + id[id.index(after: end)...]
                    }
                    return id.hasPrefix("emojiesFile:") || id.hasPrefix("packFile:") ? id : element.style.image
                }, frame: view.rect(of:), children: { _ in [] }, resolve: resolve
            ) { return found }
        }
        return nil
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
        guard let target = plan.target(videoSticker: file.isVideoSticker, webm: file.isWebm, animated: file.isAnimatedSticker,
                                       customEmoji: file.isCustomEmoji, staticSticker: file.isStaticSticker,
                                       emojiPack: file.emojiReference, stickerPack: file.stickerReference) else { return nil }
        let reference: FileMediaReference = plan.reference == .savedGif ? .savedGif(media: file)
            : target.pack.map { .stickerPack(stickerPack: $0, media: file) } ?? .standalone(media: file)
        return (.file(reference, target.player), anchor.map { QuickPreviewAnchor(view: $0) })
    }
}
