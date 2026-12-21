import Foundation
import ChatCore
import ChatDrawnRows

public enum ChatLoomDrawnAudioGroup {
    public static func addTracks(_ tracks: [ChatLoomDrawnAudio.Track], frames: [CGRect], item: ChatHistoryMessageRow,
                          to drawn: inout ChatLoomDrawnAudio) -> Bool {
        let content = drawn.content
        var slots: [ChatLoomDrawnAudio.Field] = []
        for (track, localFrame) in zip(tracks, frames) {
            let frame = localFrame.offsetBy(dx: content.minX, dy: content.minY)
            guard ChatLoomDrawnRecord.validRect(frame) else { return false }
            let kind = track.kind
            let message = track.message
            let file = track.file
            let parameters = track.parameters
            drawn.content = frame
            drawn.slotPrefix = "s\(track.slot)."
            drawn.body = [:]
            let ok: Bool
            switch kind {
            case .file:
                let presentation = parameters.presentation
                let hasThumb = !file.previewRepresentations.isEmpty
                let width = max(1, frame.width - (hasThumb ? ChatLoomDrawnAudio.thumbLeftInset : ChatLoomDrawnAudio.leftInset))
                let labels = ChatFileLayoutParameters.labels(file: file, presentation: presentation, isIncoming: item.isIncoming, isChatRelated: true, isCopyProtected: parameters.isProtected)
                guard let text = ChatCompactAttachmentItem.FileLabels(file: file, width: width, download: labels.download, finder: labels.finder, color: presentation.text) else { return false }
                ok = drawn.addFile(item, presentation: presentation, name: text.name, download: text.download, finder: text.finder,
                                   hasThumb: hasThumb, size: frame.size, file: file, message: message)
            case .music:
                ok = drawn.addMusic(item, parameters: parameters, size: frame.size, file: file, message: message)
            case .voice:
                ok = drawn.addVoice(item, parameters: parameters, size: frame.size, message: message)
            case .round:
                ok = false
            }
            guard ok else { return false }
            var slot = drawn.body
            if let live = drawn.live {
                slot["l"] = .record(live.initial(kind: kind, parameters: parameters, item: item, message: message, file: file))
            }
            slots.append(.record(slot))
            drawn.families.insert(kind.family)
        }
        drawn.content = content
        drawn.slotPrefix = ""
        drawn.tracks = tracks
        drawn.body = ["kind": .string("group"), "slots": .list(slots)]
        return true
    }
}
