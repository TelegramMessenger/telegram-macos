import LoomCore
import PremiumFixture

func premiumExamples() -> [ScreenExample] {
    return FixtureDomain.product(FixtureDomain.booleans, Array(FixtureDomain.strings.enumerated())).flatMap { read, peer in
        FixtureDomain.product(FixtureDomain.booleans, FixtureDomain.booleans).map { submitted, shimmer in
            ScreenExample(name: "read-\(read)-name-\(peer.offset)-submitted-\(submitted)-shimmer-\(shimmer)",
                          state: ["readTime": .bool(read), "peerName": .string(peer.element),
                                  "submitted": .bool(submitted), "animateShimmer": .bool(shimmer)]) { log in
                let (library, finish) = privacyFixture { [weak log] name, args in log?.effect(name, args) }
                log.finish = finish
                return library
            }
        }
    }
}
