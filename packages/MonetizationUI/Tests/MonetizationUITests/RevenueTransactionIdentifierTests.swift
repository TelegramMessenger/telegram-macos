import XCTest
@testable import MonetizationUI

public enum Star_TransactionType {
    public enum Source: String, CaseIterable {
        case peer
        case appstore
        case fragment
        case playmarket
        case premiumbot
        case unknown
        case ads
        case apiLimitExtension
    }
    case incoming(Source)
    case outgoing(Source)
}

final class RevenueTransactionIdentifierTests: XCTestCase {
    private let sources: [(RevenueTransactionType.Source, Star_TransactionType.Source)] = [
        (.peer, .peer),
        (.appstore, .appstore),
        (.fragment, .fragment),
        (.playmarket, .playmarket),
        (.premiumbot, .premiumbot),
        (.unknown, .unknown),
        (.ads, .ads),
        (.apiLimitExtension, .apiLimitExtension),
    ]

    private func starsUIDescription(_ type: Star_TransactionType) -> String {
        let description = "\(type)"
        let module = String(reflecting: Star_TransactionType.self).components(separatedBy: ".")[0]
        return description.replacingOccurrences(of: module + ".", with: "StarsUI.")
    }

    func testIdentifierEqualsTheDescriptionOfStarsUITransactionType() {
        XCTAssertEqual(sources.count, Star_TransactionType.Source.allCases.count)
        for (source, old) in sources {
            XCTAssertEqual(RevenueTransactionType.incoming(source).identifier, starsUIDescription(.incoming(old)))
            XCTAssertEqual(RevenueTransactionType.outgoing(source).identifier, starsUIDescription(.outgoing(old)))
        }
    }

    func testIdentifierIsTheSameText() {
        XCTAssertEqual(RevenueTransactionType.incoming(.peer).identifier, "incoming(StarsUI.Star_TransactionType.Source.peer)")
        XCTAssertEqual(RevenueTransactionType.outgoing(.apiLimitExtension).identifier, "outgoing(StarsUI.Star_TransactionType.Source.apiLimitExtension)")
        for (source, _) in sources {
            XCTAssertFalse(RevenueTransactionType.incoming(source).identifier.contains("unknown context"))
        }
    }
}
