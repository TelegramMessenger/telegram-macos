import Foundation
import LoomCore
import LoomTelegram
@testable import NetworkUsageStatsFixture

func networkUsageStatsExamples() -> [ScreenExample] {
    let loading = ScreenExample(name: "loading", makeLibrary: { _ in
        let libraries = LoomLibraries([LoomTelegramLibraries.networkUsage])
        libraries.implementSource("networkUsage.stats") { _, _, _ in {} }
        return libraries
    })
    let fixtures: [(name: String, timestamp: Int32, counts: [NetworkUsageCategory: [Int64]], revealed: [String], particles: Bool)] = [
        ("never-reset", 0, [:], [], true),
        ("one-nonzero-category", 0, [.messages: [0, 1]], [], true),
        ("cleared-with-details", 1_735_689_600, [:], ["files"], false),
        ("ties-and-size-boundaries", 1_735_689_600,
         [.messages: [999, 1], .photos: [1_000, 0], .videos: [1_024, 999_950], .audio: [1_005, 1_050], .files: [42, 58]],
         ["messages", "videos"], true),
        ("large-counters", 2_147_483_647,
         [.messages: [9_007_199_254_740_993, 9_007_199_254_740_995], .files: [9_000_000_000_000_000_000, 0]],
         ["files"], false),
        ("signed-counters", -1, [.photos: [-2_000, 1], .videos: [2_499, 500]], ["photos"], true),
    ]
    return [loading] + fixtures.map { fixture in
        ScreenExample(name: fixture.name, state: ["revealed": .list(fixture.revealed.map(Value.string)),
                                                  "chartParticles": .bool(fixture.particles)],
                      observedSlots: ["revealed"], makeLibrary: { log in
            let libraries = LoomTelegramLibraries.registry()
            var publish: ((Value) -> Void)?
            func stats(_ timestamp: Int32, _ counts: [NetworkUsageCategory: [Int64]]) -> Value {
                let previous = NSTimeZone.default
                NSTimeZone.default = log.environment.loomTimeZone
                defer { NSTimeZone.default = previous }
                return NetworkUsageStatsLoomLibrary.record(resetTimestamp: timestamp) { category in
                    let directions = counts[category] ?? [0, 0]
                    return NetworkUsageStatsDirectionsEntry(incoming: directions[0], outgoing: directions[1])
                }
            }
            libraries.implementSource("networkUsage.stats") { _, _, update in
                publish = update
                update(stats(fixture.timestamp, fixture.counts))
                return { publish = nil }
            }
            libraries.implementAction("ui.confirm") { args, call in
                log.finish = { call.send(args[0].text, []) }
            }
            libraries.implementAction("networkUsage.reset") { _, _ in
                publish?(stats(1_735_689_600, [:]))
            }
            return libraries
        })
    }
}
