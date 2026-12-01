import XCTest
@testable import HarnessCore

final class WebToolsTests: XCTestCase {
    func testSearchResultsParseDirectAndRedirectLinks() {
        let html = """
        <div class="result"><a rel="nofollow" class="result__a" href="https://macos.telegram.org/?setln=en">Telegram for <b>macOS</b></a>
        <a class="result__snippet" href="x">Experience <b>Telegram</b> &amp; more</a></div>
        <div class="result"><a rel="nofollow" class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Fa%3Fb%3D1&amp;rut=abc">Example</a></div>
        """
        let results = WebText.searchResults(html: html, limit: 10)
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(results[0]["title"], "Telegram for macOS")
        XCTAssertEqual(results[0]["url"], "https://macos.telegram.org/?setln=en")
        XCTAssertEqual(results[0]["snippet"], "Experience Telegram & more")
        XCTAssertEqual(results[1]["url"], "https://example.com/a?b=1")
    }

    func testBingResultsDecodeRedirectLinks() {
        let html = """
        <li class="b_algo" data-id><h2><a href="https://www.bing.com/ck/a?!&amp;&amp;p=x&amp;u=a1aHR0cHM6Ly9kZXNrdG9wLnRlbGVncmFtLm9yZy8&amp;ntb=1">Telegram <strong>Desktop</strong></a></h2><div><p class="b_lineclamp2">Get Telegram for macOS</p></div></li>
        """
        let results = WebText.bingResults(html: html, limit: 5)
        XCTAssertEqual(results.first?["url"], "https://desktop.telegram.org/")
        XCTAssertEqual(results.first?["title"], "Telegram Desktop")
        XCTAssertEqual(results.first?["snippet"], "Get Telegram for macOS")
    }

    func testPageExtractsReadableTextAndMeta() {
        let html = """
        <html><head><title>Hello &mdash; World</title><meta property="og:description" content="A &quot;test&quot; page"><style>p{}</style></head>
        <body><nav>Menu</nav><script>var x = 1;</script><h1>Header</h1><p>First   paragraph&nbsp;here.</p><p>Second <a href="/next">link</a>.</p></body></html>
        """
        let page = WebText.page(html: html, base: URL(string: "https://site.test/dir/"), links: true)
        XCTAssertEqual(page.title, "Hello — World")
        XCTAssertEqual(page.description, "A \"test\" page")
        XCTAssertEqual(page.text, "Header\nFirst paragraph here.\nSecond link.")
        XCTAssertEqual(page.links.first?["url"], "https://site.test/next")
    }

    func testFetchURLRejectsLocalAndEmbedsTelegramPosts() {
        XCTAssertNil(WebToolHandler.url("http://localhost:8080/x"))
        XCTAssertNil(WebToolHandler.url("file:///etc/passwd"))
        XCTAssertEqual(WebToolHandler.url("t.me/durov/123")?.absoluteString, "https://t.me/durov/123?embed=1")
        XCTAssertEqual(WebToolHandler.url("https://example.com/a")?.absoluteString, "https://example.com/a")
    }

    func testWebToolsAndTelegramReadsRunInParallel() {
        let script = GuestScripts.bootstrap(config: .default, agentAPIKey: "k")
        XCTAssertTrue(script.contains("mcp_servers.web.supports_parallel_tool_calls true"))
        XCTAssertTrue(script.contains("harness_mcp.py\", \"web\", \"parallel\"]"))
        XCTAssertTrue(script.contains("mcp_servers.telegram.supports_parallel_tool_calls true"))
        XCTAssertTrue(script.contains("\"telegram\", \"parallel=read_messages,"))
        XCTAssertFalse(script.contains("\"telegram\", \"parallel\""), "only reads: sends and edits keep their order")
        XCTAssertFalse(ToolCatalog.telegramParallelReads.contains("send_message"))
        let catalog = Dictionary(uniqueKeysWithValues: TelegramCatalog.tools.map { ($0.name, $0.rule) })
        for name in ToolCatalog.telegramParallelReads {
            XCTAssertEqual(catalog[name], "allow", name)
        }
    }

    func testHermesBuiltInWebToolsUseTheHarnessProviderOnlyWithInternet() {
        var config = HarnessConfig.default
        config.internet = true
        let script = GuestScripts.bootstrap(config: config, agentAPIKey: "k")
        XCTAssertTrue(script.contains("fetch harness-web/__init__.py"))
        XCTAssertTrue(script.contains("hermes config set web.backend harness"))
        XCTAssertTrue(GuestScripts.toolsets(config).contains("web"))
        XCTAssertNotNil(GuestFiles.file(named: "harness-web/plugin.yaml", config: config))
        XCTAssertTrue(GuestFiles.file(named: "harness-web/__init__.py", config: config)?.contains("register_web_search_provider") == true)

        config.internet = false
        XCTAssertFalse(GuestScripts.toolsets(config).contains("web"))
        XCTAssertNil(GuestFiles.file(named: "harness-web/plugin.yaml", config: config))
        XCTAssertTrue(GuestScripts.bootstrap(config: config, agentAPIKey: "k").contains("config unset web.backend"))
    }

    func testToolboxSignatureFollowsExtrasAndNamesAreValidated() {
        let base = HarnessPlugins.toolbox()
        let extended = HarnessPlugins.toolbox(extras: ToolboxExtras(apt: ["graphviz"], pip: ["httpx==0.27.2"]))
        XCTAssertNotEqual(HarnessPlugins.signature(base), HarnessPlugins.signature(extended))
        XCTAssertTrue(extended.installScript.contains("graphviz"))
        XCTAssertTrue(ToolboxExtras.valid("httpx==0.27.2", pip: true))
        XCTAssertTrue(ToolboxExtras.valid("uvicorn[standard]", pip: true))
        XCTAssertFalse(ToolboxExtras.valid("x; rm -rf /", pip: true))
        XCTAssertFalse(ToolboxExtras.valid("Graphviz", pip: false))
    }
}

final class WebToolsPrivateAddressTests: XCTestCase {
    func testOnlyPublicHostsCanBeFetched() {
        let refused = ["http://127.1/", "http://0.0.0.0:3000/", "http://2130706433/", "http://0x7f000001/", "http://017700000001/", "http://127.0.0.1./", "http://localhost./", "http://admin.localhost/", "http://LOCALHOST/", "http://[::1]/", "http://[::]/", "http://[::ffff:127.0.0.1]/", "http://[::ffff:7f00:1]/", "http://[64:ff9b::a00:1]/", "http://[fd00::1]/", "http://[fe80::1]/", "http://[fec0::1]/", "http://10.0.0.1/", "http://172.16.5.4/", "http://172.31.255.255/", "http://192.168.64.1/", "http://169.254.169.254/latest/meta-data/", "http://100.100.100.100/", "http://224.0.0.1/", "http://255.255.255.255/", "ftp://example.com/", "file:///etc/passwd"]
        for raw in refused {
            XCTAssertNil(WebToolHandler.url(raw), raw)
        }
        let allowed = ["https://example.com/a", "http://8.8.8.8/", "http://172.32.0.1/", "http://11.0.0.1/", "http://[2606:4700:4700::1111]/", "https://10.example.com/", "https://localhost.example.com/", "https://0x7f.example.com/", "http://198.18.0.1/"]
        for raw in allowed {
            XCTAssertNotNil(WebToolHandler.url(raw), raw)
        }
        XCTAssertEqual(WebToolHandler.url("t.me/durov/123")?.absoluteString, "https://t.me/durov/123?embed=1")
        XCTAssertEqual(WebToolHandler.url("https://t.me/durov/123?embed=1")?.absoluteString, "https://t.me/durov/123?embed=1")
    }

    func testHostsAreReadTheWayTheNetworkStackReadsThem() {
        XCTAssertFalse(WebToolHandler.isPublicHost("１２７.０.０.１"))
        XCTAssertFalse(WebToolHandler.isPublicHost("127。0。0。1"))
        XCTAssertFalse(WebToolHandler.isPublicHost("ⓛⓞⓒⓐⓛⓗⓞⓢⓣ"))
        XCTAssertFalse(WebToolHandler.isPublicHost("LocalHost.."))
        XCTAssertTrue(WebToolHandler.isPublicHost("пример.рф"))
        XCTAssertTrue(WebToolHandler.interfaceAddresses().contains([127, 0, 0, 1]))
        XCTAssertTrue(WebToolHandler.isAllowed([8, 8, 8, 8], mac: []))
        XCTAssertFalse(WebToolHandler.isAllowed([8, 8, 8, 8], mac: [[8, 8, 8, 8]]))
        XCTAssertFalse(WebToolHandler.isAllowed([1, 2, 3], mac: []))
    }

    func testNamesThatResolveToThisMacAreRefused() {
        XCTAssertFalse(WebToolHandler.resolvesPublicly("localhost"))
        XCTAssertFalse(WebToolHandler.resolvesPublicly("127.0.0.1"))
        XCTAssertFalse(WebToolHandler.resolvesPublicly("::1"))
        XCTAssertTrue(WebToolHandler.resolvesPublicly("8.8.8.8"))
        XCTAssertTrue(WebToolHandler.resolvesPublicly("2606:4700:4700::1111"))
    }

    func testAPageServedFromAPrivateAddressIsRefusedWhateverTheNameResolvedTo() {
        func endpoint(_ address: String?, proxied: Bool = false) -> WebToolHandler.Endpoint {
            return WebToolHandler.Endpoint(address: address, proxied: proxied)
        }
        XCTAssertFalse(WebToolHandler.reachedPrivately([endpoint("93.184.216.34"), endpoint("2606:4700:4700::1111")], mac: []))
        for address in ["192.168.1.1", "10.0.0.7", "127.0.0.1", "169.254.169.254", "::1", "fe80::1%en0", "fd00::5", "::ffff:192.168.0.1", "not an address"] {
            XCTAssertTrue(WebToolHandler.reachedPrivately([endpoint("93.184.216.34"), endpoint(address)], mac: []), address)
        }
        XCTAssertTrue(WebToolHandler.reachedPrivately([endpoint("8.8.8.8")], mac: [[8, 8, 8, 8]]), "this Mac's own address counts as private")
        XCTAssertFalse(WebToolHandler.reachedPrivately([endpoint("10.0.0.2", proxied: true)], mac: []), "a connection to the user's proxy is the proxy's business")
        XCTAssertTrue(WebToolHandler.reachedPrivately([endpoint(nil)], mac: []), "an unknown address fails closed")
        XCTAssertFalse(WebToolHandler.reachedPrivately([endpoint(nil, proxied: true)], mac: []))
        XCTAssertTrue(WebToolHandler.reachedPrivately([endpoint("64:ff9b:1:a00:1::")], mac: []), "the local-use NAT64 prefix")
        XCTAssertFalse(WebToolHandler.isPublic(v6: [0x00, 0x64, 0xff, 0x9b, 0x00, 0x01, 0, 0, 0, 0, 0, 0, 8, 8, 8, 8]))
    }

    func testRedirectsToPrivateAddressesAreNotFollowed() {
        let redirects = PublicRedirects()
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: URL(string: "https://example.com/")!)
        func follow(_ location: String) -> URLRequest? {
            let response = HTTPURLResponse(url: URL(string: "https://example.com/")!, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: ["Location": location])!
            let decided = expectation(description: location)
            var followed: URLRequest?
            redirects.urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: URLRequest(url: URL(string: location)!)) {
                followed = $0
                decided.fulfill()
            }
            wait(for: [decided], timeout: 10)
            return followed
        }
        XCTAssertNil(follow("http://127.0.0.1:8080/admin"))
        XCTAssertNil(follow("http://localhost/"))
        XCTAssertNil(follow("http://192.168.1.1/"))
        XCTAssertNil(follow("http://[::1]/"))
        XCTAssertEqual(follow("http://8.8.8.8/")?.url?.absoluteString, "http://8.8.8.8/")

        func refusedRedirect(_ location: String, status: Int = 302) -> Bool {
            WebToolHandler.redirectsPrivately(HTTPURLResponse(url: URL(string: "https://example.com/a/b")!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Location": location])!)
        }
        XCTAssertTrue(refusedRedirect("http://127.0.0.1/"))
        XCTAssertTrue(refusedRedirect("http://localhost:3000/x", status: 307))
        XCTAssertFalse(refusedRedirect("http://8.8.8.8/"))
        XCTAssertFalse(refusedRedirect("/relative/path"))
        XCTAssertFalse(refusedRedirect("mailto:a@b.c"))
        XCTAssertFalse(WebToolHandler.redirectsPrivately(HTTPURLResponse(url: URL(string: "https://example.com/")!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Location": "http://127.0.0.1/"])!))
    }

    func testWebToolsCheckTheirArgumentsBeforeAnyRequest() {
        let handler = WebToolHandler(journal: Journal(url: nil), images: nil)
        func error(_ tool: String, _ arguments: [String: Any]) -> String? {
            handler.call(tool, body: try! JSONSerialization.data(withJSONObject: arguments)).body["error"] as? String
        }
        XCTAssertEqual(error("web_search", ["query": "  "]), "query is required")
        XCTAssertEqual(error("web_fetch", ["url": "http://127.1:8080/"]), "url must be a public http(s) address")
        XCTAssertEqual(error("web_download", ["url": "http://[::1]/file.zip"]), "url must be a public http(s) address")
        XCTAssertEqual(error("generate_image", ["prompt": ""]), "prompt is required")
        XCTAssertEqual(error("generate_image", ["prompt": "a cat"]), "image generation is not available in this mode")
        XCTAssertEqual(error("web_teleport", [:]), "unknown web action")
        let failing = WebToolHandler(journal: Journal(url: nil), images: { .failure(HarnessFailure("sign in to ChatGPT to draw pictures")) })
        XCTAssertEqual(failing.call("generate_image", body: Data(#"{"prompt":"a cat"}"#.utf8)).body["error"] as? String, "sign in to ChatGPT to draw pictures")
    }

    func testPagesDecodeWithTheirDeclaredOrEmbeddedCharset() {
        let latin = "Café crème".data(using: .isoLatin1)!
        let declared = HTTPURLResponse(url: URL(string: "https://example.com/")!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/html; charset=iso-8859-1"])!
        XCTAssertEqual(WebToolHandler.decode(latin, response: declared), "Café crème")
        let bare = HTTPURLResponse(url: URL(string: "https://example.com/")!, statusCode: 200, httpVersion: nil, headerFields: [:])!
        XCTAssertEqual(WebToolHandler.decode(Data("Привет".utf8), response: bare), "Привет")
        let cyrillic = "<meta charset=\"windows-1251\"><p>Привет</p>".data(using: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.windowsCyrillic.rawValue))))!
        XCTAssertTrue(WebToolHandler.decode(cyrillic, response: bare).contains("Привет"))
        XCTAssertEqual(WebText.decodeEntities("&#x41;&#66;&AMP;&unknown; & &#xZZ; tail&"), "AB&&unknown; & &#xZZ; tail&")
        let events = WebToolHandler.events(Data("event: x\ndata: {\"type\":\"a\"}\ndata: not json\n\ndata:{\"type\":\"b\"}\n".utf8))
        XCTAssertEqual(events.compactMap { $0["type"] as? String }, ["a", "b"])
    }
}
