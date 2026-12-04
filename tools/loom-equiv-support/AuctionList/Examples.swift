import LoomCore
@testable import AuctionListFixture

func auctionListExamples() -> [ScreenExample] {
    func item(_ id: Int64, _ amount: Int64, place: Int32, outbid: Bool) -> StarAuctionListLoomLibrary.Item {
        .init(gift: .init(id: id, title: "Gift \(id)", file: "gift:\(id)"), round: 2, totalRounds: 10,
              date: 150, amount: amount, place: place, outbid: outbid, bidPeerId: nil)
    }
    func example(_ name: String, _ items: [StarAuctionListLoomLibrary.Item], now: Int) -> ScreenExample {
        ScreenExample(name: name, functions: ["time.now": .int(now), "auctionList.countdown": "0:50"],
                      identifiesUnnamedTapsByPath: true, presentationFunctions: ["auctionList.info"]) { _ in
            StarAuctionListLoomLibrary.fixture(items)
        }
    }
    let items = [item(1, 0, place: 1, outbid: false), item(2, 12345, place: 8, outbid: true)]
    return [example("waiting", items, now: 0), example("ranked-and-outbid", items, now: 100),
            example("expired", items, now: 150)]
}
