import Foundation

struct ChatInputGlassSlots {
    let attach: NSRect?
    let text: NSRect
    let voice: NSRect?

    func converted(in frame: NSRect) -> Self {
        func local(_ rect: NSRect) -> NSRect { NSRect(x: frame.minX + rect.minX, y: frame.maxY - rect.maxY, width: rect.width, height: rect.height) }
        return Self(attach: attach.map(local), text: local(text), voice: voice.map(local))
    }
}

protocol ChatInputMorphPanel: AnyObject {
    var morphSlots: ChatInputGlassSlots? { get }
    func setMorphGlassHidden(_ hidden: Bool)
}
