import LoomCore
import LoomTelegram
@testable import SelectColorFixture

func selectcolorExamples() -> [ScreenExample] {
    let swatches = SwatchFixture(palette: [
        .init("Red"), .init("Blue", "Blue"), .init("Blue", "Green"),
        .init("Red", "Blue", "Green"), .init("Blue", "Blue", "Green"),
        .init("Red"), .init("Red", "Red", "Red"), .init("Orange"), .init("Red"),
    ])
    let gifts = ["Plush Pepe", "", "SelectColor.MyGifts"].enumerated().map { index, title in
        SelectColorState.Collection.collection(value: .init(id: Int64(index + 1), title: title, file: .init(fileId: .init(id: Int64(40 + index)))))
    }
    func example(_ source: String, _ destination: String, _ selected: Int, subscribers: Value = .null) -> ScreenExample {
        ScreenExample(name: "\(source)-\(destination)-\(selected)", events: ["done": [], "saved": [], "saveFailed": [], "removed": []]) { _ in
            let libraries = LoomLibraries([LoomTelegramLibraries.selectColor])
            libraries.implementSource("selectColor.state") { _, _, update in
                let order = swatches.palette.indices.map(Int32.init)
                update(.record([
                    "ready": true, "source": .string(source), "destination": .string(destination),
                    "isPremium": .bool(selected == 0), "saving": false, "changed": true,
                    "peerTitle": "Alex", "subscribers": subscribers, "bubbled": true,
                    "nameColors": .list(swatches.swatchRecords(order: order, type: .name)),
                    "profileColors": .list(swatches.swatchRecords(order: order.reversed(), type: .profile)),
                    "selectedNameColor": "0", "selectedProfileColor": "1",
                    "canResetName": true, "canResetProfile": true,
                    "showGifts": .bool(source == "account"), "hasCollections": true,
                    "collections": .list(giftTabs([.all] + gifts)), "selectedCollection": .int(selected),
                    "selectedCollectionId": .int(selected == 0 ? -1 : selected), "giftRows": .list([]),
                    "resaleEmpty": .bool(selected == 1), "resaleLoading": .bool(selected == 2),
                    "buyPrice": .string(selected == 1 ? "500 Stars" : ""),
                ]))
                return {}
            }
            return libraries
        }
    }
    return [
        ScreenExample(name: "loading", functions: ["selectColor.state": .record(["ready": false])]),
        example("account", "all", 0), example("account", "name", 1), example("account", "profile", 2),
        example("group", "profile", 0, subscribers: .int(2)), example("channel", "all", 0, subscribers: .int(1)),
    ]
}
