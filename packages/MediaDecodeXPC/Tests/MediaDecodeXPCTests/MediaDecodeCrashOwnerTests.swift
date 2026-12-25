#if !os(macOS)
import Foundation
import MediaDecodeXPC
import PlatformServices
import XCTest
@testable import MediaDecodeServer

final class MediaDecodeCrashOwnerTests: XCTestCase {
    func testTheThreadOfAFilmCarriesTheRequestItWorksFor() {
        let current = IsolatedCrashOwner.current, adopt = IsolatedCrashOwner.adopt, key = "crash-owner"
        defer { (IsolatedCrashOwner.current, IsolatedCrashOwner.adopt) = (current, adopt) }
        IsolatedCrashOwner.current = { Thread.current.threadDictionary[key] as? UInt64 ?? 0 }
        IsolatedCrashOwner.adopt = { Thread.current.threadDictionary[key] = $0 }
        defer { IsolatedCrashOwner.adopt(0) }
        let lane = MediaDecodeParkingLane<Int>()
        var owners: [UInt64] = []
        IsolatedCrashOwner.adopt(7)
        _ = lane.start {
            owners.append(IsolatedCrashOwner.current())
            _ = lane.input(MediaDecodeNeed(offset: 0, count: 1), partial: nil)
            owners.append(IsolatedCrashOwner.current())
            return 0
        }
        IsolatedCrashOwner.adopt(8)
        _ = lane.supply(offset: 0, bytes: Data())
        XCTAssertEqual(owners, [7, 8])
    }
}
#endif
