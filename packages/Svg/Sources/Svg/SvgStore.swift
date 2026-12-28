import Foundation

public typealias SvgPictureReader = (_ file: Data, _ allows: (_ pixels: Int) -> Bool) -> SvgRasterImage?

final class SvgStore {
    static let pixelsPerWork = 16

    let mostWork: Int
    private(set) var work = 0

    init(mostWork: Int) { self.mostWork = mostWork }

    var isFull: Bool { left < 0 }
    var left: Int { mostWork - work }
    var lines: Int { left }

    func allows(_ more: Int) -> Bool {
        if isFull { return false }
        work += more
        return !isFull
    }

    func allows(lines count: Int) -> Bool { allows(count) }
}
