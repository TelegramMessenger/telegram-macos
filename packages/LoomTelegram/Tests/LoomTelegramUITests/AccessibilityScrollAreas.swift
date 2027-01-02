@testable import LoomUI

extension LoomPageView {
    func accessibilityChildrenThroughScrollAreas() -> [Any] {
        func flatten(_ items: [Any]) -> [Any] {
            items.flatMap { item -> [Any] in
                if let area = item as? LoomAccessibilityElement, area.accessibilityRole() == .scrollArea { return flatten(area.accessibilityChildren() ?? []) }
                return [item]
            }
        }
        return flatten(accessibilityChildren() ?? [])
    }
}
