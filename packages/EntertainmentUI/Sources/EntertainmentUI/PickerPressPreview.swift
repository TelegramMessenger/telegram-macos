import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import TelegramCore
import TelegramMedia

final class PickerPressPreview: ModalPreviewProtocol {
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
    private let cell: (String) -> NSView?

    init(view: LoomView, picker: Picker, cell: @escaping (String) -> NSView? = { _ in nil }, file: @escaping (String) -> TelegramMediaFile?) {
        self.view = view
        self.plan = Self.plans[picker]
        self.file = file
        self.cell = cell
    }

    func media(at point: NSPoint) -> String? {
        hit(at: point) { $0 }
    }

    private func hit<T>(at point: NSPoint, resolve: (String) -> T?) -> T? {
        guard let view, let plan else { return nil }
        let location = view.convert(point, from: nil)
        guard view.visibleRect.contains(location) else { return nil }
        func find(_ element: Element) -> T? {
            let name = element.style.image
            if element.kind == .media,
               !plan.cellAnchor || name.hasPrefix(StickerGridMedia.mediaPrefix + "c:"),
               view.rect(of: element).contains(location) {
                return resolve(name)
            }
            for child in element.children {
                if let result = find(child) { return result }
            }
            return nil
        }
        return find(view.runtime.root)
    }

    func fileAtLocationInWindow(_ point: NSPoint) -> (QuickPreviewMedia, NSView?)? {
        guard let plan else { return nil }
        let file: TelegramMediaFile
        let anchor: NSView?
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
        return (.file(reference, player), anchor)
    }
}
