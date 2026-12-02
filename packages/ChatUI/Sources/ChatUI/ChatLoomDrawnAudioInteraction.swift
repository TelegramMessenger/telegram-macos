import Cocoa

extension ChatLoomDrawnAudio {
    func withInteractiveTexts(_ registered: ChatLoomTextBubble.Registered) -> ChatLoomTextBubble.Registered {
        var registered = registered
        registered.texts = interactiveTexts()
        return registered
    }

    func interactiveTexts() -> [ChatLoomDrawnText] {
        func base(_ suffix: String) -> String {
            suffix.split(separator: ".").last.map(String.init) ?? suffix
        }
        func frame(_ entry: Entry) -> CGRect {
            CGRect(origin: entry.text.origin, size: entry.text.fold?.size ?? entry.text.drawingSize)
        }
        let order: [(String) -> Bool] = [
            { $0 == "n" }, { $0 == "b" }, { $0 == "f" }, { $0.hasPrefix("t") && $0 != "tr" }, { $0 == "tr" }
        ]
        var result: [ChatLoomDrawnText] = []
        var used = Set<String>()
        for matches in order {
            for entry in entries where !used.contains(entry.suffix) && matches(base(entry.suffix)) {
                used.insert(entry.suffix)
                let role: ChatLoomDrawnText.Role
                switch base(entry.suffix) {
                case "n": role = .name
                case "b": role = .badge
                case "f": role = .forward
                case "tr": role = .body
                default: role = .caption
                }
                result.append(ChatLoomDrawnText(frame: frame(entry), layout: entry.text.layout, role: role))
            }
        }
        for entry in entries where !used.contains(entry.suffix) && base(entry.suffix) != "d" && !entry.isFileAction {
            result.append(ChatLoomDrawnText(frame: frame(entry), layout: entry.text.layout, role: .other, selectable: false))
        }
        let chromeTexts = chrome?.texts ?? []
        result += chromeTexts.filter { $0.role != .time }.map { ChatLoomDrawnText(frame: $0.frame, layout: $0.layout, role: .init($0.role), selectable: $0.selectable) }
        if let time = entries.first(where: { base($0.suffix) == "d" }) {
            result.append(ChatLoomDrawnText(frame: stampFrame ?? frame(time), layout: time.text.layout, role: .time, selectable: false))
        } else if let date = chromeTexts.last(where: { $0.role == .time }) {
            result.append(ChatLoomDrawnText(frame: date.frame, layout: date.layout, role: .time, selectable: false))
        }
        return result
    }
}
