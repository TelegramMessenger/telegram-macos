import Cocoa

public struct AgentScreen {
    public struct MessageRef: Equatable {
        public let peerId: Int64
        public let namespace: Int32
        public let id: Int32

        public init(peerId: Int64, namespace: Int32, id: Int32) {
            self.peerId = peerId
            self.namespace = namespace
            self.id = id
        }
    }

    public var kind: String
    public var title: String?
    public var peerId: Int64?
    public var visibleMessages: [MessageRef]
    public var visibleText: [String]
    public var isModal: Bool

    public init(kind: String, title: String? = nil, peerId: Int64? = nil, visibleMessages: [MessageRef] = [], visibleText: [String] = [], isModal: Bool = false) {
        self.kind = kind
        self.title = title
        self.peerId = peerId
        self.visibleMessages = visibleMessages
        self.visibleText = visibleText
        self.isModal = isModal
    }

    public static func kind(of controller: AnyObject) -> String {
        let name = String(describing: type(of: controller)).components(separatedBy: "<").first ?? "screen"
        var words: [String] = []
        var current = ""
        for character in name.replacingOccurrences(of: "ViewController", with: "").replacingOccurrences(of: "Controller", with: "") {
            if character.isUppercase, !current.isEmpty, current.last?.isUppercase == false {
                words.append(current)
                current = ""
            }
            current.append(character)
        }
        words.append(current)
        return words.filter { !$0.isEmpty }.joined(separator: "_").lowercased()
    }

    static func isSecureInput(_ view: NSView) -> Bool {
        if view is NSSecureTextField {
            return true
        }
        if let field = view as? NSTextField, field.cell is NSSecureTextFieldCell {
            return true
        }
        if let input = view as? NSTextView, let owner = input.delegate as? NSView, owner !== input, isSecureInput(owner) {
            return true
        }
        return view.accessibilitySubrole() == .secureTextField
    }

    public static func visibleTexts(in root: NSView, skipping: [NSView] = [], limit: Int = 120) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        func walk(_ view: NSView) {
            guard result.count < limit, !view.isHidden, view.alphaValue > 0.01, !skipping.contains(where: { $0 === view }), view.convert(view.bounds, to: root).intersects(root.bounds) else {
                return
            }
            guard !isSecureInput(view) else {
                return
            }
            var text: String?
            if let label = view as? TextView {
                text = label.textLayout?.attributedString.string
            } else if let field = view as? NSTextField {
                text = field.stringValue
            } else if let input = view as? NSTextView {
                text = input.string
            }
            if let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty, seen.insert(text).inserted {
                result.append(String(text.prefix(400)))
            }
            view.subviews.forEach(walk)
        }
        walk(root)
        return result
    }
}

public func topModalController(for window: Window) -> ViewController? {
    return activeModalControllers(for: window).last
}
