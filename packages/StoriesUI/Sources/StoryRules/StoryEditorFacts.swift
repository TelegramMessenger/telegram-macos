import LoomApp
import TelegramRust

package enum StoryEdit: UInt8 {
    case gates, videoRange, reframe, tile, moveNote, overlap, segments, fitAudio, clipAudio, hitInset, cubes, inset

    package func bytes(_ values: [Double]) -> [UInt8] {
        var input: [UInt8] = [90, rawValue]
        for value in values { input.append(littleEndian: value.bitPattern) }
        guard let reply = telegram_helper_rules(0, input, input.count).bytes else { preconditionFailure("Invalid story edit") }
        return reply
    }

    package func callAsFunction(_ values: [Double], count: Int? = nil) -> [Double] {
        var reply = TelegramRustReader(bytes(values))
        let words = reply.bytes.count / 8
        precondition(reply.bytes.count == words * 8 && (count == nil || count == words), "Invalid story edit length")
        return (0..<words).compactMap { _ in reply.f64() }
    }
}

package struct StoryEditorFacts {
    package var hasSource = false, busy = false, closing = false, confirming = false, saving = false, sharing = false, choosing = false
    package var noteCamera = false, insetGesture = false, hasCanvas = false, adjustments = false, editingSoundtrack = false, editingCollage = false
    package var editingCaption = false, framing = false, enhancing = false, editor = false, video = false, audio = false, tile = false, transition = false

    package init() {}

    package var permissions: (canEdit: Bool, showsInsetSelection: Bool, canBeginFraming: Bool, playsAnimatedPhoto: Bool, canMention: Bool) {
        let flags = [busy, noteCamera, closing, sharing, adjustments, editingSoundtrack, hasCanvas, editingCollage,
                     editor, insetGesture, enhancing, framing, editingCaption, confirming]
        let input: [UInt8] = [90, StoryEdit.gates.rawValue] + flags.map { $0 ? 1 : 0 }
        guard let reply = telegram_helper_rules(0, input, input.count).bytes, reply.count == 5, reply.allSatisfy({ $0 <= 1 }) else {
            return (false, false, false, false, false)
        }
        return (reply[0] == 1, reply[1] == 1, reply[2] == 1, reply[3] == 1, reply[4] == 1)
    }

    package var record: LoomRecord {
        ["hasSource": .bool(hasSource), "busy": .bool(busy), "closing": .bool(closing), "confirming": .bool(confirming), "saving": .bool(saving), "sharing": .bool(sharing),
         "choosing": .bool(choosing), "noteCamera": .bool(noteCamera), "insetGesture": .bool(insetGesture), "hasCanvas": .bool(hasCanvas), "adjustments": .bool(adjustments),
         "editingSoundtrack": .bool(editingSoundtrack), "editingCollage": .bool(editingCollage), "editingCaption": .bool(editingCaption), "framing": .bool(framing),
         "enhancing": .bool(enhancing), "editor": .bool(editor), "video": .bool(video), "audio": .bool(audio), "tile": .bool(tile), "transition": .bool(transition)]
    }

    package var state: LoomRecord {
        ["editorActive": .bool(editor), "adjustmentsOpen": .bool(adjustments), "busy": .bool(busy), "choosing": .bool(choosing), "closing": .bool(closing),
         "confirmingClose": .bool(confirming), "savingDraft": .bool(saving), "hasCanvas": .bool(hasCanvas), "hasSource": .bool(hasSource), "sourceIsVideo": .bool(video),
         "isEditingCaption": .bool(editingCaption), "hasActiveGesture": .bool(framing || insetGesture), "hasNoteCamera": .bool(noteCamera),
         "isEditingCollageFromEditor": .bool(editingCollage), "editingVideoTile": .bool(tile), "hasSoundtrack": .bool(audio), "editingSoundtrack": .bool(editingSoundtrack)]
    }
}
