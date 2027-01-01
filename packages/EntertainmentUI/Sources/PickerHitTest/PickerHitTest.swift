import Foundation

package struct PickerAxisLock {
    private var horizontal: Bool?

    package init() {}

    package mutating func swallows(dx: CGFloat, dy: CGFloat, starts: Bool, ends: Bool) -> Bool {
        if starts { horizontal = nil }
        if horizontal == nil, dx != 0 || dy != 0 { horizontal = abs(dx) > abs(dy) }
        defer { if ends { horizontal = nil } }
        return horizontal == true
    }
}
