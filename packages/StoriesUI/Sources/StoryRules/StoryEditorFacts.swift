import LoomCore

package struct StoryEditorFacts {
    package var hasSource = false, busy = false, closing = false, confirming = false, saving = false, sharing = false, choosing = false
    package var noteCamera = false, insetGesture = false, hasCanvas = false, adjustments = false, editingSoundtrack = false, editingCollage = false
    package var editingCaption = false, framing = false, enhancing = false, editor = false, video = false, audio = false, tile = false, transition = false

    package init() {}

    package var canEdit: Bool { !busy && !noteCamera }
    package var showsInsetSelection: Bool { canEdit && !closing && !sharing && !adjustments && !editingSoundtrack && !hasCanvas && !editingCollage }
    package var canBeginFraming: Bool { editor && showsInsetSelection && !insetGesture && !enhancing && !framing }
    package var playsAnimatedPhoto: Bool { !busy && !closing && !sharing && !hasCanvas && !adjustments && !enhancing && !framing && !insetGesture }
    package var canMention: Bool { editingCaption && editor && !adjustments && !sharing && !closing && !confirming && !hasCanvas }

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
