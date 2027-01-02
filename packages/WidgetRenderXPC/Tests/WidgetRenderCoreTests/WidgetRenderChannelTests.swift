import PlatformServices
import WidgetRenderContract
import XCTest

final class WidgetRenderChannelTests: XCTestCase {
    private final class Client: WidgetRenderClientXPC {
        var received: [(Int, PlatformFrameSurface)] = []
        func surface(_ slot: Int, surface: PlatformFrameSurface) { received.append((slot, surface)) }
        func menu(_ data: Data, reply: @escaping (Int) -> Void) { reply(data.first.map(Int.init) ?? -1) }
        func preparedMessage(_ payload: Data, sourceBytes: Int) { XCTFail() }
        func diag(_ kind: String, detail: String) { XCTFail() }
        func reset() { XCTFail() }
        func frame(_ number: Int, slot: Int, width: Double, height: Double, top: Double, sizes: Int) { XCTFail() }
        func state(_ data: Data) { XCTFail() }
        func surfaces(_ data: Data) { XCTFail() }
    }

    func testChannelDeliversValidSurfaceAndMenuReply() {
        let helpers = HeadlessIsolatedHelpers()
        let surface = StageTestFrame(1, 1)
        let client = Client()
        let done = expectation(description: "menu reply")
        helpers.handleChannels(WidgetServiceHelper.name) {
            WidgetServiceHelper.host { role, channel in
                guard role == .renderer else { return nil }
                return IsolatedChannel.Handlers(onMessage: { message in
                    XCTAssertEqual(message.kind, 3)
                    channel.send(4, Data([1, 0, 0, 0]), attachments: IsolatedAttachments(surfaces: [NSObject()]))
                    let remote = WidgetRenderClientChannel(channel)
                    remote.surface(2, surface: surface)
                    remote.menu(Data([7])) { choice in
                        XCTAssertEqual(choice, 7)
                        done.fulfill()
                    }
                }, onEnd: {})
            }
        }
        let handled = expectation(description: "messages")
        handled.expectedFulfillmentCount = 3
        var accepted: [Bool] = []
        let service = IsolatedTransport(helper: WidgetServiceHelper.helper, backend: helpers)
        let channels = WidgetServiceHelper.channels { service }
        let channel = channels.open(.renderer, onMessage: {
            accepted.append(WidgetRenderChannel.receive($0, for: client))
            handled.fulfill()
        })
        defer { channel.close() }
        WidgetRenderServiceChannel(channel).load()
        wait(for: [handled, done], timeout: 5)
        XCTAssertEqual(accepted, [false, true, true])
        XCTAssertTrue(client.received.count == 1 && client.received[0].0 == 2 && client.received[0].1 === surface)
    }
}
