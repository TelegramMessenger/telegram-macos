import AppKit
import ApplicationServices

struct Node {
    let element: AXUIElement
    let role: String
    let subrole: String?
    let label: String?
    let value: String?
    let help: String?
    let actions: [String]
    let frame: CGRect?
    let enabled: Bool
}

struct Issue: Encodable {
    let kind: String
    let path: String
    let frame: String
}

let interactiveRoles: Set<String> = ["AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXLink", "AXSlider", "AXIncrementor", "AXDisclosureTriangle", "AXSwitch", "AXComboBox"]
let systemNamedSubroles: Set<String> = ["AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton", "AXIncrementPage", "AXDecrementPage", "AXIncrementArrow", "AXDecrementArrow", "AXToolbarButton"]
let textInputRoles: Set<String> = ["AXTextField", "AXTextArea", "AXSearchField", "AXSecureTextField"]

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
        return nil
    }
    return value
}

func string(_ element: AXUIElement, _ name: String) -> String? {
    guard let value = attribute(element, name) else {
        return nil
    }
    if let text = value as? String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
    if let attributed = value as? NSAttributedString {
        let trimmed = attributed.string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
    if let number = value as? NSNumber {
        return number.stringValue
    }
    return nil
}

func frame(_ element: AXUIElement) -> CGRect? {
    guard let positionValue = attribute(element, "AXPosition"), let sizeValue = attribute(element, "AXSize") else {
        return nil
    }
    var point = CGPoint.zero
    var size = CGSize.zero
    AXValueGetValue(positionValue as! AXValue, .cgPoint, &point)
    AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
    return CGRect(origin: point, size: size)
}

func actions(_ element: AXUIElement) -> [String] {
    var names: CFArray?
    guard AXUIElementCopyActionNames(element, &names) == .success, let list = names as? [String] else {
        return []
    }
    return list
}

func children(_ element: AXUIElement) -> [AXUIElement] {
    return (attribute(element, "AXChildren") as? [AXUIElement]) ?? []
}

func node(_ element: AXUIElement) -> Node {
    let label = string(element, "AXDescription") ?? string(element, "AXTitle") ?? string(element, "AXLabel") ?? string(element, "AXPlaceholderValue")
    let titleElement = attribute(element, "AXTitleUIElement").flatMap { string($0 as! AXUIElement, "AXValue") }
    return Node(
        element: element,
        role: string(element, "AXRole") ?? "AXUnknown",
        subrole: string(element, "AXSubrole"),
        label: label ?? titleElement,
        value: string(element, "AXValue"),
        help: string(element, "AXHelp"),
        actions: actions(element),
        frame: frame(element),
        enabled: (attribute(element, "AXEnabled") as? Bool) ?? true
    )
}

func describe(_ node: Node) -> String {
    var text = node.role
    if let subrole = node.subrole {
        text += "(\(subrole))"
    }
    if let label = node.label {
        text += " '\(label.prefix(40))'"
    } else if let value = node.value {
        text += " ='\(value.prefix(40))'"
    }
    return text
}

func onScreen(_ frame: CGRect?, in window: CGRect?) -> Bool {
    guard let frame, frame.width >= 1, frame.height >= 1 else {
        return false
    }
    guard let window else {
        return true
    }
    return frame.intersects(window)
}

var issues: [Issue] = []
var counts: [String: Int] = [:]
var total = 0
var visited = Set<CFHashCode>()
let dumpTree = CommandLine.arguments.contains("--tree")

func walk(_ element: AXUIElement, path: [String], window: CGRect?, depth: Int) {
    guard depth < 80, visited.insert(CFHash(element)).inserted else {
        return
    }
    let current = node(element)
    let windowFrame = current.role == "AXWindow" ? current.frame : window
    let here = path + [describe(current)]
    let visible = onScreen(current.frame, in: windowFrame)
    if visible {
        total += 1
        counts[current.role, default: 0] += 1
        if dumpTree {
            print(String(repeating: "  ", count: depth) + describe(current) + (current.actions.isEmpty ? "" : " " + current.actions.filter { $0 != "AXScrollToVisible" && $0 != "AXShowMenu" }.joined(separator: ",")))
        }
        func report(_ kind: String) {
            let rect = current.frame.map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "?"
            issues.append(Issue(kind: kind, path: here.suffix(4).joined(separator: " > "), frame: rect))
        }
        let named = current.label != nil || current.help != nil || current.subrole.map(systemNamedSubroles.contains) == true
        let stateRoles: Set<String> = ["AXButton", "AXCheckBox", "AXRadioButton", "AXSwitch"]
        if interactiveRoles.contains(current.role), !named, current.value == nil || stateRoles.contains(current.role) {
            report("unlabeled-control")
        }
        if textInputRoles.contains(current.role), !named {
            report("unlabeled-text-input")
        }
        if current.role == "AXImage", !named {
            report("unlabeled-image")
        }
        if current.role == "AXUnknown" {
            report("unknown-role")
        }
        if current.role == "AXStaticText", current.value == nil, current.label == nil {
            report("empty-text")
        }
        if current.role == "AXGroup" || current.role == "AXUnknown", current.actions.contains("AXPress"), !named {
            report("unnamed-pressable-group")
        }
        if [current.label, current.value].contains(where: { text in
            guard let text, text.contains("\u{1F921}") else { return false }
            return text != "\u{1F921}" && !text.hasPrefix("\u{1F921},")
        }) {
            report("placeholder-text")
        }
        if current.role == "AXScrollArea", children(element).isEmpty {
            report("empty-scroll-area")
        }
    }
    let kids = children(element)
    var seenButtons: [String: Int] = [:]
    for child in kids where current.role == "AXWindow" {
        let info = node(child)
        guard info.role == "AXButton", let label = info.label, onScreen(info.frame, in: windowFrame) else {
            continue
        }
        seenButtons[label, default: 0] += 1
        if seenButtons[label] == 2 {
            let rect = info.frame.map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "?"
            issues.append(Issue(kind: "ambiguous-sibling-buttons", path: (here + [describe(info)]).suffix(4).joined(separator: " > "), frame: rect))
        }
    }
    if visible, current.role != "AXScrollBar", current.subrole != "AXMapArea" {
        let chrome: Set<String> = ["AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton", "AXToolbarButton"]
        let placed = kids.map { node($0) }.filter { onScreen($0.frame, in: windowFrame) && $0.role != "AXScrollBar" && !chrome.contains($0.subrole ?? "") }
        outer: for (index, earlier) in placed.enumerated() {
            guard let a = earlier.frame else { continue }
            for later in placed[(index + 1)...] {
                guard let b = later.frame else { continue }
                let overlap = min(a.maxX, b.maxX) - max(a.minX, b.minX)
                let rowOverlap = min(a.maxY, b.maxY) - max(a.minY, b.minY)
                let sameRowBackwards = rowOverlap >= min(a.height, b.height) * 0.6 && b.maxX <= a.minX + 2 && a.height > 0 && b.height > 0
                if (b.maxY <= a.minY - 2 && overlap >= min(a.width, b.width) * 0.5) || sameRowBackwards {
                    let rect = "\(Int(b.minX)),\(Int(b.minY)) \(Int(b.width))x\(Int(b.height))"
                    issues.append(Issue(kind: "reading-order", path: (here + [describe(earlier) + " before " + describe(later)]).suffix(4).joined(separator: " > "), frame: rect))
                    break outer
                }
            }
        }
    }
    guard current.subrole != "AXMapArea" else {
        return
    }
    for child in kids {
        walk(child, path: here, window: windowFrame, depth: depth + 1)
    }
}

let arguments = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("--") }
guard AXIsProcessTrusted() else {
    FileHandle.standardError.write("this process needs Accessibility access (System Settings > Privacy & Security > Accessibility)\n".data(using: .utf8)!)
    exit(2)
}
guard let pidText = arguments.first, let pid = pid_t(pidText) else {
    FileHandle.standardError.write("usage: a11y_live_audit <pid> [--tree] [--json]\n".data(using: .utf8)!)
    exit(64)
}
let app = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(app, 5)
let windows = (attribute(app, "AXWindows") as? [AXUIElement]) ?? []
for window in windows {
    walk(window, path: [], window: nil, depth: 0)
}
if CommandLine.arguments.contains("--json") {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    print(String(data: try! encoder.encode(issues), encoding: .utf8)!)
} else {
    for issue in issues {
        print("\(issue.kind): \(issue.path) [\(issue.frame)]")
    }
    let kinds = Dictionary(grouping: issues, by: \.kind).map { "\($0.key) \($0.value.count)" }.sorted().joined(separator: ", ")
    print("a11y live audit: \(windows.count) window(s), \(total) visible element(s), \(issues.count) issue(s)\(kinds.isEmpty ? "" : ": " + kinds)")
}
exit(issues.isEmpty ? 0 : 1)
