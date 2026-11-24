import Cocoa
import TGUIKit
import LoomCore
import Postbox
import TelegramCore

enum ChatLoomDrawnAudioGroup {
    static func addTracks(_ tracks: [ChatLoomDrawnAudio.Track], frames: [CGRect], item: ChatHistoryMessageRow,
                          live: ChatLoomDrawnAudioLive?, to drawn: inout ChatLoomDrawnAudio) -> Bool {
        let content = drawn.content
        let stableId = drawn.stableId
        var slots: [ChatLoomDrawnAudio.Field] = []
        for (track, localFrame) in zip(tracks, frames) {
            let frame = localFrame.offsetBy(dx: content.minX, dy: content.minY)
            guard ChatLoomDrawnAudio.valid(frame) else { return false }
            let kind = track.kind
            let message = track.message
            let file = track.file
            let parameters = track.parameters
            drawn.content = frame
            drawn.stableId = message.stableId
            drawn.slotPrefix = "s\(track.slot)."
            let saved = drawn.body
            drawn.body = [:]
            let ok: Bool
            switch kind {
            case .file:
                do {
                    let presentation = parameters.presentation
                    let hasThumb = !file.previewRepresentations.isEmpty
                    let width = max(1, frame.width - (hasThumb ? 80 : 50))
                    let fileName = file.fileName ?? "Unknown.file"
                    let labels = ChatFileLayoutParameters.labels(file: file, presentation: presentation, isIncoming: item.isIncoming, isChatRelated: true, isCopyProtected: parameters.isProtected)
                    if let download = ChatCompactAttachmentItem.text(labels.download, width: width),
                       let finder = ChatCompactAttachmentItem.text(labels.finder, width: width),
                       let save = ChatCompactAttachmentItem.text(labels.save, width: width),
                       let name = ChatCompactAttachmentItem.prepareFileName(fileName, color: presentation.text, width: width) {
                        ok = drawn.addFile(item, presentation: presentation, name: .prepared(name, presentation.text), fileName: fileName, download: download,
                                           finder: finder, save: save, hasThumb: hasThumb, hasModelPreview: false, size: frame.size, file: file, message: message, live: live)
                    } else {
                        ok = false
                    }
                }
            case .music:
                ok = drawn.addMusic(item, parameters: parameters, size: frame.size, file: file, message: message, live: live)
            case .voice:
                if let voice = parameters as? ChatMediaVoiceLayoutParameters {
                    let width = max(1, frame.width - 50)
                    if voice.durationLayout.constrainedWidth != width || voice.durationLayout.layoutSize == .zero {
                        voice.durationLayout.measure(width: width)
                    }
                }
                ok = drawn.addVoice(item, parameters: parameters, size: frame.size, file: file, message: message, live: live)
            case .round:
                ok = false
            }
            guard ok else { return false }
            var slot = drawn.body
            if let live {
                slot["l"] = .record(live.initial(kind: kind, parameters: parameters, item: item, message: message, file: file))
            }
            slots.append(.record(slot))
            drawn.body = saved
            drawn.families.insert(kind.family)
        }
        drawn.content = content
        drawn.stableId = stableId
        drawn.slotPrefix = ""
        drawn.tracks = tracks
        drawn.body = ["kind": .string("group"), "slots": .list(slots)]
        return true
    }
}
