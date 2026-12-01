final class FixtureFeedProtocol: URLProtocol {
    private let stopped = Atomic(value: false)
    override class func canInit(with request: URLRequest) -> Bool {
        return request.url?.host == "feed.test"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        return request
    }

    override func startLoading() {
        if let mode = ProcessInfo.processInfo.environment["FEED_STREAM"] {
            var headers: [String: String] = [:]
            if mode == "declared" {
                headers["Content-Length"] = String(32 << 20)
            } else if mode == "false-small" {
                headers["Content-Length"] = "1"
            }
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!, cacheStoragePolicy: .notAllowed)
            DispatchQueue.global().async {
                let chunk = Data(repeating: 120, count: 256 << 10)
                for _ in 0 ..< 128 {
                    if self.stopped.with({ $0 }) {
                        return
                    }
                    self.client?.urlProtocol(self, didLoad: chunk)
                    Thread.sleep(forTimeInterval: 0.002)
                }
                print("stream completed")
                self.client?.urlProtocolDidFinishLoading(self)
            }
            return
        }
        let path = ProcessInfo.processInfo.environment["FEED_FILE"]!
        let data = try! Data(contentsOf: URL(fileURLWithPath: path))
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Int(ProcessInfo.processInfo.environment["HTTP_STATUS"] ?? "200")!, httpVersion: "HTTP/1.1", headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {
        _ = stopped.swap(true)
    }
}

URLProtocol.registerClass(FixtureFeedProtocol.self)
UpdateFeedDownload.labProtocols = [FixtureFeedProtocol.self]
let environment = ProcessInfo.processInfo.environment
SignedUpdateFeed.labPublicKey = environment["TG_UPDATE_ARCH_LAB_FEED_PUBLIC_KEY"]
let labHost = UpdateHost(bundle: Bundle(path: environment["TG_UPDATE_ARCH_LAB_HOST"]!)!)
private let labDriver = ExternalUpdateDriver(updater: updater)
driver = labDriver
let observer = appUpdateStateSignal.start(next: { state in
    if let item = state.items.first {
        print("item \(item.versionString ?? "-")")
        exit(0)
    }
    if case .uptodate = state.loadingState {
        print("uptodate")
        exit(3)
    }
    if case let .failed(error) = state.loadingState {
        print(error.localizedDescription)
        exit(2)
    }
})
DispatchQueue.main.async {
    let url = URL(string: environment["TG_UPDATE_ARCH_LAB_FEED"]!)!
    let mode = environment["INGRESS_MODE"] ?? "http"
    if mode == "channel-driver" {
        setenv("TG_UPDATE_ARCH_LAB_CHANNEL_FEED", environment["FEED_FILE"]!, 1)
        UpdateArchive.labReport = { print($0) }
        let channelDriver = InternalUpdateDriver(updater: updater, context: AccountContext())
        driver = channelDriver
        channelDriver.checkForUpdates(at: url, host: labHost, domain: nil)
    } else if mode == "transport-lifetime" {
        var download: UpdateFeedDownload? = UpdateFeedDownload(request: URLRequest(url: url)) { _ in
            print("cancelled transport delivered a result")
            exit(2)
        }
        weak var observed = download
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) {
            download?.cancel()
            download = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                print(observed == nil ? "released cancelled transport" : "retained cancelled transport")
                exit(observed == nil ? 0 : 2)
            }
        }
    } else if mode == "http" {
        labDriver.checkForUpdates(at: url, host: labHost, domain: nil)
    } else {
        let data = try! Data(contentsOf: URL(fileURLWithPath: environment["FEED_FILE"]!))
        let first = labDriver.prepareFeed(at: url, host: labHost, domain: nil)!
        if mode == "stale" {
            labDriver.receiveFeed(Data("unsigned".utf8), generation: first)
            let second = labDriver.prepareFeed(at: url, host: labHost, domain: nil)!
            labDriver.receiveFeed(data, generation: second)
            labDriver.failFeed(NSError(domain: "stale-error", code: 1), generation: first)
        } else {
            labDriver.receiveFeed(data, generation: first)
            if mode == "cancel" {
                labDriver.abortUpdate()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    print("cancelled")
                    exit(0)
                }
            }
        }
    }
}
RunLoop.main.run()
