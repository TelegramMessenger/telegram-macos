func makeDamageTestRandom(seed: UInt64) -> (Int) -> Int {
    var state = seed
    return { limit in
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int(state >> 33) % limit
    }
}
