import Foundation

public extension PlatformAccessibility {
    func readingOrder(_ children: [Any], header: (items: [Any], frame: CGRect)?) -> [Any] {
        let isRightToLeft = Platform.current.application.isRightToLeft
        if let header { return readingOrder(children, alongside: header, isRightToLeft: isRightToLeft) }
        guard Platform.accessibilityTreeEnabled, (2...64).contains(children.count) else { return children }
        return accessibilityRowsFromTop(children, frames: children.map(finiteFrame), isRightToLeft: isRightToLeft)
    }

    func readingOrder(_ children: [Any], alongside header: (items: [Any], frame: CGRect), isRightToLeft: Bool) -> [Any] {
        let headerFrame = header.frame.normalized
        let split = Dictionary(grouping: children) { child -> Bool in
            let frame = finiteFrame(of: child)
            return NSHeight(frame) > 0 && NSHeight(frame) <= NSHeight(headerFrame) + 4 && NSMidY(frame) >= NSMinY(headerFrame) && NSMidY(frame) <= NSMaxY(headerFrame)
        }
        guard let inline = split[true] else { return header.items + children }
        let line = header.items + inline
        return leadingFirst(Array(line.indices), line.map(finiteFrame), isRightToLeft).map { line[$0] } + (split[false] ?? [])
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
        let frame = screenFrame(of: element).normalized
        return [NSMinX(frame), NSMaxX(frame), NSMinY(frame), NSMaxY(frame)].allSatisfy(\.isFinite) ? frame : CGRect()
    }
}

private func leadingFirst(_ line: [Int], _ frames: [CGRect], _ isRightToLeft: Bool) -> [Int] {
    func edge(_ index: Int) -> CGFloat { isRightToLeft ? -NSMaxX(frames[index]) : NSMinX(frames[index]) }
    return line.sorted { (edge($0), $0) < (edge($1), $1) }
}

public func accessibilityRowsFromTop(_ children: [Any], frames: [CGRect], isRightToLeft: Bool) -> [Any] {
    func isAbove(_ a: CGRect, _ b: CGRect) -> Bool {
        NSMinY(a) >= NSMaxY(b) + 2 && min(NSMaxX(a), NSMaxX(b)) - max(NSMinX(a), NSMinX(b)) >= min(NSWidth(a), NSWidth(b)) / 2
    }
    func isBeside(_ a: CGRect, _ b: CGRect) -> Bool {
        min(NSMaxY(a), NSMaxY(b)) - max(NSMinY(a), NSMinY(b)) >= min(NSHeight(a), NSHeight(b)) / 2
    }
    guard frames.count == children.count, frames.allSatisfy({ NSWidth($0) >= 1 && NSHeight($0) >= 1 }) else { return children }
    let isOutOfOrder = frames.indices.contains { index in frames[..<index].contains { isAbove(frames[index], $0) } }
    guard isOutOfOrder else { return children }
    var remaining = frames.indices.sorted { (-NSMidY(frames[$0]), $0) < (-NSMidY(frames[$1]), $1) }
    var order = [Int]()
    while let first = remaining.first {
        let row = remaining.filter { $0 == first || isBeside(frames[$0], frames[first]) }
        order += leadingFirst(row, frames, isRightToLeft)
        remaining.removeAll(where: row.contains)
    }
    return order.map { children[$0] }
}
