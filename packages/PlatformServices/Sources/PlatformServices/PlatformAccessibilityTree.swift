import Foundation

public extension PlatformAccessibility {
    func readingOrder(_ children: [Any], header: (items: [Any], frame: CGRect)?) -> [Any] {
        let isRightToLeft = Platform.current.application.isRightToLeft
        if let header {
            let split = Dictionary(grouping: children) { child -> Bool in
                let frame = finiteFrame(of: child)
                return frame.height > 0 && frame.height <= header.frame.height + 4 && frame.midY >= header.frame.minY && frame.midY <= header.frame.maxY
            }
            guard let inline = split[true] else { return header.items + children }
            let line = header.items + inline
            return leadingFirst(Array(line.indices), line.map(finiteFrame), isRightToLeft).map { line[$0] } + (split[false] ?? [])
        }
        guard Platform.accessibilityTreeEnabled, (2...64).contains(children.count) else { return children }
        return rowsFromTop(children.map(finiteFrame), isRightToLeft).map { children[$0] }
    }

    func audit(_ root: AnyObject) -> [String] {
        let controls: Set<PlatformAccessibilityRole> = [.button, .checkBox, .incrementor, .link, .radioButton, .slider]
        let maximumVisits = 100_000
        var visits = 0, visited = [ObjectIdentifier: PlatformAccessibilityNode](), issues = [String]()
        func trimmed(_ text: String?) -> String { text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        func visit(_ node: PlatformAccessibilityNode, _ path: String, _ depth: Int) {
            visits += 1
            guard depth < 64, visited.updateValue(node, forKey: ObjectIdentifier(node)) == nil else { return }
            let role = node.role, label = trimmed(node.label)
            let name = path + String(describing: type(of: node)) + (label.isEmpty ? "" : "(\(label))")
            if node.isElement, label.isEmpty {
                if controls.contains(role) { issues.append("unlabeledControl: " + name) }
                if role == .image { issues.append("unlabeledImage: " + name) }
                if role == .staticText, trimmed(spokenText(of: node)).isEmpty { issues.append("emptyText: " + name) }
            }
            for case let child as PlatformAccessibilityNode in node.children ?? [] where visits < maximumVisits { visit(child, name + " > ", depth + 1) }
        }
        if let node = root as? PlatformAccessibilityNode { visit(node, "", 0) }
        return issues
    }

    private func finiteFrame(of element: Any) -> CGRect {
        let frame = screenFrame(of: element)
        return [frame.minX, frame.maxX, frame.minY, frame.maxY].allSatisfy(\.isFinite) ? frame : .zero
    }
}

private func leadingFirst(_ line: [Int], _ frames: [CGRect], _ isRightToLeft: Bool) -> [Int] {
    func edge(_ index: Int) -> CGFloat { isRightToLeft ? -frames[index].maxX : frames[index].minX }
    return line.sorted { (edge($0), $0) < (edge($1), $1) }
}

private func rowsFromTop(_ frames: [CGRect], _ isRightToLeft: Bool) -> [Int] {
    func isAbove(_ a: CGRect, _ b: CGRect) -> Bool {
        a.minY >= b.maxY + 2 && min(a.maxX, b.maxX) - max(a.minX, b.minX) >= min(a.width, b.width) / 2
    }
    func isBeside(_ a: CGRect, _ b: CGRect) -> Bool {
        min(a.maxY, b.maxY) - max(a.minY, b.minY) >= min(a.height, b.height) / 2
    }
    let isOutOfOrder = frames.indices.contains { index in frames[..<index].contains { isAbove(frames[index], $0) } }
    guard isOutOfOrder, frames.allSatisfy({ $0.width >= 1 && $0.height >= 1 }) else { return Array(frames.indices) }
    var remaining = frames.indices.sorted { (-frames[$0].midY, $0) < (-frames[$1].midY, $1) }
    var order = [Int]()
    while let first = remaining.first {
        let row = remaining.filter { $0 == first || isBeside(frames[$0], frames[first]) }
        order += leadingFirst(row, frames, isRightToLeft)
        remaining.removeAll(where: row.contains)
    }
    return order
}
