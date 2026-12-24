@testable import WidgetRenderCore
import XCTest

final class WeakOwnersTests: XCTestCase {
    private final class Token {}

    func testAnOwnerIsFoundByItsKeyOnly() {
        let owners = WeakOwners<Token>()
        let key = Token(), other = Token(), owner = Token(), next = Token()
        owners.set(owner, for: key)
        XCTAssertTrue(owners.owner(of: key) === owner)
        XCTAssertNil(owners.owner(of: other))
        owners.set(next, for: key)
        XCTAssertTrue(owners.owner(of: key) === next)
    }

    func testNeitherSideIsKeptAlive() {
        let owners = WeakOwners<Token>()
        let key = Token()
        var owner: Token? = Token(), shortKey: Token? = Token()
        let kept = Token()
        weak var weakOwner = owner, weakKey = shortKey
        owners.set(owner!, for: key)
        owners.set(kept, for: shortKey!)
        XCTAssertEqual(owners.count, 2)
        (owner, shortKey) = (nil, nil)
        XCTAssertNil(weakOwner)
        XCTAssertNil(weakKey)
        XCTAssertNil(owners.owner(of: key))
        owners.set(kept, for: kept)
        XCTAssertEqual(owners.count, 1)
    }

    func testAKeyAtAReusedAddressFindsNoOldOwner() {
        let owners = WeakOwners<Token>()
        let owner = Token()
        for _ in 0 ..< 200 {
            let key = Token()
            XCTAssertNil(owners.owner(of: key))
            owners.set(owner, for: key)
        }
    }
}
