import Foundation
@testable import WebProxyTransport
import XCTest

final class ClientProxyTests: XCTestCase {
    private static let key = Data(0 ..< 16)

    func testTheRelayAddressProvesTheSecretForItsHostAndPath() {
        func address(_ secret: Data, _ path: String) -> String? { WebProxyConfiguration(host: "proxy.example.com", path: path, secret: secret)?.bridgeAddress }
        XCTAssertEqual(address(Self.key, ""), "https://proxy.example.com/?bridge=MHLEY5PmW1GWqJkSrlmJpvJUiLhBH_QKy6yKg8a0JPk")
        XCTAssertEqual(address(Data([0xdd]) + Self.key, ""), "https://proxy.example.com/?bridge=IpJrt3e7sKtzPyoXy6w-Zj6GGEvsvclN66JzQEfPYLA")
        XCTAssertEqual(address(Self.key, "dobry-cola-super-app"), "https://proxy.example.com/dobry-cola-super-app/?bridge=hHz99Xs93EN1j91G9gpNepXwGNNt5YdAFkEVk_LlqdQ")
        XCTAssertEqual(address(Data([0xdd]) + Self.key, "dobry-cola-super-app"), "https://proxy.example.com/dobry-cola-super-app/?bridge=TGUkZaevsavLbHvlNWipnRoYxgzZ51ioWvbxgGT3wHo")
    }

    func testTheRelayIsWantedUntilTheLastSessionLetsGo() {
        var wanted: [Bool] = []
        let transport = WebProxyTransport { wanted.append($0) }
        for (token, holds) in [("main", true), ("media", true), ("media", true), ("main", false), ("media", false)] { transport.setCarrierDemand(token, wanted: holds) }
        XCTAssertEqual(wanted, [true, true, true, true, false])
    }
}
