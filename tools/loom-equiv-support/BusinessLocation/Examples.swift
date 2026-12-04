import BusinessLocationFixture
import LoomCore

func businessLocationExamples() -> [ScreenExample] {
    let coordinates = (51.5, -0.12)
    let address = "Main Street"
    let events: [String: [Value]] = [
        "done": [], "edited": [], "picked": [.double(51.5), .double(-0.12)],
        "removeMap": [], "geocoded": [.string(address)],
    ]
    let draft: Set<String> = ["address", "changed"]
    return [
        ScreenExample(name: "loading", events: events, identifiesUnnamedTapsByPath: true, observedSlots: draft, makeLibrary: { _ in
            locationFixture(address: nil, coordinates: nil, ready: false)
        }),
        ScreenExample(name: "missing", events: events, identifiesUnnamedTapsByPath: true, observedSlots: draft, makeLibrary: { _ in
            locationFixture(address: nil, coordinates: nil, ready: true)
        }),
        ScreenExample(name: "address-only", events: events, identifiesUnnamedTapsByPath: true, observedSlots: draft, makeLibrary: { _ in
            locationFixture(address: address, coordinates: nil, ready: true)
        }),
        ScreenExample(name: "map-only", events: events, identifiesUnnamedTapsByPath: true, observedSlots: draft, makeLibrary: { _ in
            locationFixture(address: "", coordinates: coordinates, ready: true)
        }),
        ScreenExample(name: "address-and-map", events: events, identifiesUnnamedTapsByPath: true, observedSlots: draft, makeLibrary: { _ in
            locationFixture(address: address, coordinates: coordinates, ready: true)
        }),
        ScreenExample(name: "restored-address-draft", state: ["address": .string("Edited address")], events: events,
                      identifiesUnnamedTapsByPath: true, observedSlots: draft, makeLibrary: { _ in
            locationFixture(address: address, coordinates: coordinates, ready: true)
        }),
        ScreenExample(name: "rtl-long-address-and-zero-coordinate", state: ["changed": .bool(true)], events: events,
                      identifiesUnnamedTapsByPath: true, observedSlots: draft, makeLibrary: { _ in
            locationFixture(address: FixtureDomain.strings[3] + " " + FixtureDomain.strings[2], coordinates: (0, 0), ready: true)
        }),
    ]
}
