import AppKit
import ApplicationServices

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
        return nil
    }
    return value
}

func text(_ element: AXUIElement, _ name: String) -> String? {
    if let value = attribute(element, name) as? String {
        return value
    }
    return nil
}

func names(_ element: AXUIElement) -> [String] {
    return ["AXDescription", "AXTitle", "AXValue"].compactMap { text(element, $0) }
}

var rowOnly = false
var lastMatch = false
var contentOnly = false
var seenBack = false

func isBack(_ element: AXUIElement) -> Bool {
    guard text(element, "AXRole") == "AXButton" else {
        return false
    }
    return names(element).contains { $0 == "Back" || $0.hasPrefix("Back to ") }
}

func find(_ element: AXUIElement, matching wanted: String, role: String?, exact: Bool, parentRole: String? = nil, depth: Int = 0) -> AXUIElement? {
    guard depth < 80 else {
        return nil
    }
    let matches = names(element).contains { exact ? $0 == wanted : $0.localizedCaseInsensitiveContains(wanted) }
    if matches, role == nil || text(element, "AXRole") == role, !rowOnly || parentRole == "AXList", !contentOnly || seenBack {
        return element
    }
    if isBack(element) {
        seenBack = true
    }
    let ownRole = text(element, "AXRole")
    var children = (attribute(element, "AXChildren") as? [AXUIElement]) ?? []
    if lastMatch {
        children.reverse()
    }
    for child in children {
        if let found = find(child, matching: wanted, role: role, exact: exact, parentRole: ownRole, depth: depth + 1) {
            return found
        }
    }
    return nil
}

func dismissMenus(_ element: AXUIElement, depth: Int = 0) -> Int {
    guard depth < 6 else {
        return 0
    }
    if text(element, "AXRole") == "AXMenu" {
        return AXUIElementPerformAction(element, "AXCancel" as CFString) == .success ? 1 : 0
    }
    return ((attribute(element, "AXChildren") as? [AXUIElement]) ?? []).reduce(0) { $0 + dismissMenus($1, depth: depth + 1) }
}

var arguments = Array(CommandLine.arguments.dropFirst())
if arguments.count == 2, arguments[1] == "--dismiss", let pid = pid_t(arguments[0]) {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 5)
    let windows = (attribute(app, "AXWindows") as? [AXUIElement]) ?? []
    let closed = windows.reduce(0) { $0 + dismissMenus($1) }
    print("dismissed \(closed) menu(s)")
    exit(0)
}
let exact = arguments.contains("--exact")
let menu = arguments.contains("--menu")
let mainOnly = arguments.contains("--main")
rowOnly = arguments.contains("--row")
lastMatch = arguments.contains("--last")
contentOnly = arguments.contains("--content")
var role: String?
if let index = arguments.firstIndex(of: "--role"), index + 1 < arguments.count {
    role = arguments[index + 1]
    arguments.removeSubrange(index ... index + 1)
}
arguments.removeAll { $0.hasPrefix("--") }
guard arguments.count >= 2, let pid = pid_t(arguments[0]) else {
    FileHandle.standardError.write("usage: a11y_press <pid> <label> [--exact] [--role AXButton] [--menu] [--main] [--row] [--last] [--content] | a11y_press <pid> --dismiss\n".data(using: .utf8)!)
    exit(64)
}
let app = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(app, 5)
let windows = ((attribute(app, "AXWindows") as? [AXUIElement]) ?? []).filter { !mainOnly || text($0, "AXSubrole") == "AXStandardWindow" }
let roots: [AXUIElement] = menu ? [attribute(app, "AXMenuBar") as! AXUIElement] : windows
for root in roots {
    seenBack = false
    if let element = find(root, matching: arguments[1], role: role, exact: exact) {
        let action = arguments.count > 2 ? arguments[2] : "AXPress"
        let result = AXUIElementPerformAction(element, action as CFString)
        print("\(action) '\(names(element).first ?? "")' (\(text(element, "AXRole") ?? "?")): \(result == .success ? "ok" : "error \(result.rawValue)")")
        exit(result == .success ? 0 : 1)
    }
}
print("not found: \(arguments[1])")
exit(1)
