struct IndexTable {
    let seed = UInt64.random(in: 0 ... .max)
    private var slots = [(hash: UInt32, index: Int32)](repeating: (0, -1), count: 64)

    @inline(__always)
    static func hash(_ seed: UInt64, _ first: UInt64, _ second: UInt64, _ third: UInt64 = 0) -> UInt32 {
        let mixed = folded(folded(first ^ seed, second ^ 0x9e37_79b9_7f4a_7c15) ^ third, seed | 1)
        return UInt32(truncatingIfNeeded: mixed ^ mixed >> 32)
    }

    @inline(__always)
    private static func folded(_ left: UInt64, _ right: UInt64) -> UInt64 {
        let product = left.multipliedFullWidth(by: right)
        return product.high ^ product.low
    }

    @inline(__always)
    mutating func index(_ hash: UInt32, next: Int, isSame: (Int) -> Bool) -> Int {
        if next * 2 >= slots.count { grow() }
        let mask = slots.count - 1
        var place = Int(hash) & mask
        while slots[place].index >= 0 {
            if slots[place].hash == hash, isSame(Int(slots[place].index)) { return Int(slots[place].index) }
            place = (place + 1) & mask
        }
        slots[place] = (hash, Int32(next))
        return next
    }

    private mutating func grow() {
        let old = slots, mask = old.count * 2 - 1
        slots = [(hash: UInt32, index: Int32)](repeating: (0, -1), count: old.count * 2)
        for slot in old where slot.index >= 0 {
            var place = Int(slot.hash) & mask
            while slots[place].index >= 0 { place = (place + 1) & mask }
            slots[place] = slot
        }
    }
}
