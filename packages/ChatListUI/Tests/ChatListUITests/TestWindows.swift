#if canImport(AppKit)
import LoomAppKit
#endif
@_exported import UITestSupport
import Foundation
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices
import XCTest

class ChatListTestCase: XCTestCase {
    override func setUp() {
        super.setUp()
        TestTheme.scaledOnce
    }

    func field(_ value: Value, _ key: String) -> Value? { if case let .record(r) = value { return r[key] }; return nil }
}

extension TestWindow {
    func mount(_ host: LoomHost) {
        #if canImport(AppKit)
        host.appKitView.map { contentView?.addSubview($0) }
        #else
        (host as? LoomHostView).map(root.addSubview)
        #endif
    }
}
