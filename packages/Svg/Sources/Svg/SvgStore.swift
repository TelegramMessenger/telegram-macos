import Foundation

public typealias SvgPictureReader = (_ file: Data, _ allows: (_ pixels: Int) -> Bool) -> SvgRasterImage?

private final class SvgRoom {
    var left: Int

    init(_ bytes: Int) { left = bytes }
}

final class SvgHold {
    private let room: SvgRoom, bytes: Int

    fileprivate init?(_ room: SvgRoom, _ bytes: Int) {
        guard bytes <= room.left else { return nil }
        (self.room, self.bytes) = (room, bytes)
        room.left -= bytes
    }

    deinit { room.left += bytes }
}

final class SvgStore {
    static let pixelsPerWork = 16
    private static let bytesOfAReader = 16, shareOfEffects = 3

    let mostWork: Int, mostAside: Int, mostEffects: Int
    var reader: SvgPictureReader?
    var tiles: [SvgTile: SvgTexture] = [:], pictures: [Int: [SvgTexture]] = [:]
    private(set) var work = 0, aside = 0, effects = 0
    private var isAside = false, isEffect = false, isShort = false
    private var pixels = 1 << 24
    private let plainRoom = SvgRoom(1 << 27), room: SvgRoom

    init(mostWork: Int, mostBytes: Int) { (self.mostWork, mostAside, mostEffects, room) = (mostWork, mostWork / 4 * 3, mostWork * Self.shareOfEffects, SvgRoom(mostBytes)) }

    var hasEffects: Bool { effects <= mostEffects }
    var hasRoomAside: Bool { isEffect ? !isFull : aside <= mostAside / 3 * 2 }
    var isFull: Bool { left < 0 || isEffect && isShort }
    var left: Int { isEffect ? mostEffects - effects : isAside ? mostAside - aside : mostWork - work }
    var lines: Int { isEffect ? left / Self.shareOfEffects : left }

    func refuse() { if isEffect { isShort = true } else if isAside { aside = mostAside + 1 } else { work = mostWork + 1 } }

    func allows(_ more: Int) -> Bool {
        if isFull { return false }
        if isEffect { effects += more } else if isAside { aside += more } else { work += more }
        return !isFull
    }

    func allows(lines count: Int) -> Bool { allows(isEffect ? count * Self.shareOfEffects : count) }

    func allows(pixels count: Int) -> Bool { allows(1 + count / Self.pixelsPerWork) }

    func attempt<Result>(_ draw: () -> Result?) -> Result? {
        guard !isFull, hasEffects else { return nil }
        let outer = (isEffect, isShort)
        (isEffect, isShort) = (true, false)
        defer { (isEffect, isShort) = outer }
        let result = draw()
        return isFull ? nil : result
    }

    func aside<Result>(_ draw: () -> Result?) -> Result? {
        if isAside || isEffect { return draw() }
        guard !isFull, aside <= mostAside else { return nil }
        isAside = true
        defer { isAside = false }
        return draw()
    }

    func hasRoom(for bytes: Int) -> Bool { bytes <= (isEffect ? room : plainRoom).left }

    func hold(_ bytes: Int) -> SvgHold? {
        if let hold = SvgHold(isEffect ? room : plainRoom, bytes) { return hold }
        if isEffect { tiles = [:] }
        guard isEffect, let hold = SvgHold(room, bytes) else {
            refuse()
            return nil
        }
        return hold
    }

    func picture(_ file: Data) -> SvgTexture? {
        var hold: SvgHold?
        let image = reader?(file) { count in
            guard count <= pixels, allows(pixels: count * 4) else { return false }
            hold = self.hold(count * Self.bytesOfAReader)
            pixels -= hold == nil ? 0 : count
            return hold != nil
        }
        hold = nil
        return image.flatMap { SvgTexture($0, store: self) }
    }
}
