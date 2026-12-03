import AppKit
import WebKit

struct Fixture: Decodable {
    let full: String
    let chat: String
    let json: String
    let plainFull: String
    let plainChat: String
    let plainJson: String
}

@MainActor
final class Runner: NSObject, WKNavigationDelegate, WKDownloadDelegate {
    let fixture: Fixture
    let password: String
    let shots: URL
    let downloads: URL
    let window: NSWindow
    let webView: WKWebView
    var passed = 0
    var failures: [String] = []
    var finishedDownloads: [String: URL] = [:]

    init(fixture: Fixture, password: String, shots: URL) {
        self.fixture = fixture
        self.password = password
        self.shots = shots
        self.downloads = FileManager.default.temporaryDirectory.appendingPathComponent("wk-downloads-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
        let configuration = WKWebViewConfiguration()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 860), configuration: configuration)
        window = NSWindow(contentRect: NSRect(x: -6000, y: 200, width: 1280, height: 860), styleMask: [.borderless], backing: .buffered, defer: false)
        super.init()
        webView.navigationDelegate = self
        let selector = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        if webView.responds(to: selector) {
            webView.perform(selector, with: false)
        }
        window.contentView = webView
        window.orderFrontRegardless()
    }

    func check(_ name: String, _ condition: Bool, _ detail: Any? = nil) {
        if condition {
            passed += 1
            print("  ok   \(name)")
        } else {
            failures.append(name)
            print("  FAIL \(name)\(detail.map { " — \($0)" } ?? "")")
        }
    }

    func js(_ script: String) async -> Any? {
        do {
            return try await webView.evaluateJavaScript(script)
        } catch {
            return nil
        }
    }

    func wait(_ script: String, timeout: TimeInterval = 15) async -> Any? {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if let value = await js("(function () { try { return \(script); } catch (e) { return null; } })()") {
                if let flag = value as? Bool {
                    if flag {
                        return true
                    }
                } else if let number = value as? NSNumber, number.doubleValue != 0 {
                    return number
                } else if let text = value as? String, !text.isEmpty {
                    return text
                } else if !(value is NSNull), !(value is NSNumber), !(value is String) {
                    return value
                }
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return nil
    }

    func element(_ chain: [String]) -> String {
        var expression = "document"
        for (index, selector) in chain.enumerated() {
            let quoted = "\"" + selector.replacingOccurrences(of: "\"", with: "\\\"") + "\""
            expression = "(\(expression)).querySelector(\(quoted))"
            if index < chain.count - 1 {
                expression += ".contentDocument"
            }
        }
        return expression
    }

    func click(_ chain: [String]) async {
        _ = await js("(function () { var el = \(element(chain)); el.scrollIntoView({ block: 'center' }); el.click(); return true; })()")
    }

    func shot(_ name: String) async {
        try? await Task.sleep(nanoseconds: 300_000_000)
        let configuration = WKSnapshotConfiguration()
        guard let image = try? await webView.takeSnapshot(configuration: configuration), let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff), let png = bitmap.representation(using: .png, properties: [:]) else {
            print("  info snapshot \(name) failed")
            return
        }
        try? png.write(to: shots.appendingPathComponent("\(name).png"))
    }

    func load(_ folder: String, hash: String = "") async {
        let url = URL(fileURLWithPath: folder).appendingPathComponent("Telegram Export.html")
        let target = hash.isEmpty ? url : URL(string: url.absoluteString + hash)!
        webView.loadFileURL(target, allowingReadAccessTo: URL(fileURLWithPath: folder, isDirectory: true))
        let expected = url.absoluteString.replacingOccurrences(of: "'", with: "\\'")
        _ = await wait("location.href.split('#')[0] === '\(expected)' && document.readyState === 'complete' && !!document.getElementById('password')")
    }

    func submit(_ value: String) async {
        let quoted = value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        _ = await js("(function () { var input = document.getElementById('password'); input.value = \"\(quoted)\"; input.dispatchEvent(new Event('input')); document.getElementById('open').click(); return true; })()")
    }

    func waitForDownload(_ name: String, timeout: TimeInterval = 30) async -> Data? {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if let url = finishedDownloads[name] {
                return try? Data(contentsOf: url)
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return nil
    }

    var frameDoc: String { "document.querySelector('iframe.view').contentDocument" }
    var chatDoc: String { "\(frameDoc).getElementById('chat_frame').contentDocument" }

    func run() async {
        print("webkit full export")
        await load(fixture.full)
        await shot("wk-01-lock")
        check("lock screen shows a password field", (await js("!document.getElementById('lock').hidden && document.getElementById('app').hidden")) as? Bool == true)
        let hasCrypto = (await js("!!(window.crypto && window.crypto.subtle) && window.isSecureContext")) as? Bool == true
        check("WebCrypto is available on file:// in WebKit", hasCrypto)

        await submit("Wrong-pass9")
        let wrong = await wait("document.getElementById('error').textContent", timeout: 20) as? String
        check("wrong password is rejected", wrong?.contains("Wrong password") == true, wrong ?? "nil")
        await shot("wk-02-wrong-password")

        await submit(password)
        let opened = await wait("!document.getElementById('app').hidden && !!document.querySelector('iframe.view') && !!\(frameDoc).querySelector('.page_wrap') && \(frameDoc).readyState === 'complete'", timeout: 20)
        check("right password opens the entry page", opened != nil)
        _ = await wait("Array.prototype.every.call(\(frameDoc).querySelectorAll('img'), function (img) { return img.complete && img.naturalWidth > 0; })", timeout: 10)
        await shot("wk-03-index")
        let styled = await js("(function () { var d = \(frameDoc); return d.styleSheets.length >= 1 && d.defaultView.getComputedStyle(d.body).margin === '0px'; })()") as? Bool
        check("entry page is styled", styled == true)
        check("avatar decrypted", (await js("(function () { var img = \(frameDoc).querySelector('img.userpic'); return !!img && img.src.indexOf('blob:') === 0 && img.naturalWidth === 320; })()")) as? Bool == true)

        await click(["iframe.view", "a[href='chats.html']"])
        let chats = await wait("!!\(frameDoc).querySelector('.chats_layout') && !!\(chatDoc).querySelector('.history')", timeout: 20)
        check("chats pane opens with the first chat", chats != nil)
        _ = await wait("(function () { var imgs = \(chatDoc).querySelectorAll('img.photo'); return imgs.length > 0 && Array.prototype.every.call(imgs, function (img) { return img.complete && img.naturalWidth > 0; }); })()", timeout: 15)
        await shot("wk-04-chats")
        check("chat images decrypted lazily", (await js("(function () { var imgs = \(chatDoc).querySelectorAll('img.photo'); return imgs.length > 0 && Array.prototype.some.call(imgs, function (img) { return img.src.indexOf('blob:') === 0 && img.naturalWidth > 0; }); })()")) as? Bool == true)

        await click(["iframe.view", "#chat_frame", "a.photo_wrap"])
        let photo = await wait("(function () { var img = \(chatDoc).querySelector('.lightbox.shown img.lightbox_media'); return !!img && img.complete && img.naturalWidth > 0 ? img.naturalWidth : 0; })()", timeout: 15) as? NSNumber
        check("photo opens in the lightbox", photo?.intValue == 640, photo ?? "nil")
        await shot("wk-05-lightbox-photo")
        _ = await js("\(chatDoc).querySelector('.lightbox_close').click()")

        await click(["iframe.view", "#chat_frame", "a.video_file_wrap"])
        let video = await wait("(function () { var v = \(chatDoc).querySelector('.lightbox.shown video.lightbox_media'); return !!v && v.readyState >= 2 && v.duration > 1 ? v.videoWidth : 0; })()", timeout: 15) as? NSNumber
        check("video loads in the lightbox", video?.intValue == 320, video ?? "nil")
        let playing = await wait("(function () { var v = \(chatDoc).querySelector('.lightbox.shown video.lightbox_media'); return !!v && v.currentTime > 0.2; })()", timeout: 8)
        check("video plays", playing != nil)
        await shot("wk-06-lightbox-video")
        _ = await js("\(chatDoc).querySelector('.lightbox_close').click()")

        await click(["iframe.view", "#chat_frame", ".pagination a"])
        let nextPage = await wait("!!\(chatDoc).querySelector('a.media_file')", timeout: 15)
        check("pagination inside the chat pane", nextPage != nil)
        let pdfName = "Quarterly Report Q3 — финал.pdf"
        await click(["iframe.view", "#chat_frame", "a.media_file"])
        let pdf = await waitForDownload(pdfName)
        let expected = try? Data(contentsOf: URL(fileURLWithPath: fixture.plainFull).appendingPathComponent("chats/0000_Alice Cooper/files/\(pdfName)"))
        check("file downloads with its original name and content", pdf != nil && pdf == expected, pdf?.count ?? -1)

        await click(["iframe.view", ".dialog:nth-child(2)"])
        let group = await wait("(function () { var n = \(chatDoc).querySelector('.chat_header .name'); return !!n && n.textContent.indexOf('Привет') >= 0; })()", timeout: 15)
        check("second chat opens", group != nil)
        await shot("wk-07-second-chat")

        await click(["iframe.view", "a.back_link"])
        let index = await wait("document.getElementById('title').textContent === 'Telegram Data Export' && !!\(frameDoc).querySelector('.page_wrap')", timeout: 15)
        check("back link opens the entry page", index != nil)
        _ = await js("history.back()")
        let back = await wait("!!document.querySelector('iframe.view') && !!\(frameDoc).querySelector('.chats_layout')", timeout: 15)
        check("history back returns to the chats pane", back != nil)

        await click(["#files-button"])
        let rows = await wait("!document.getElementById('files').hidden && document.querySelectorAll('#list .row').length", timeout: 10) as? NSNumber
        check("All Files lists every file", rows?.intValue == countFiles(fixture.plainFull), rows ?? "nil")
        await shot("wk-08-all-files")
        _ = await js("(function () { var f = document.getElementById('filter'); f.value = 'big_arch'; f.dispatchEvent(new Event('input')); return true; })()")
        _ = await wait("document.querySelectorAll('#list .row').length === 1", timeout: 5)
        await click(["#list .row button:last-child"])
        let big = await waitForDownload("big_archive.bin", timeout: 60)
        let bigExpected = try? Data(contentsOf: URL(fileURLWithPath: fixture.plainFull).appendingPathComponent("chats/0000_Alice Cooper/files/big_archive.bin"))
        check("multi-chunk file downloads intact", big != nil && big == bigExpected, big?.count ?? -1)

        await click(["#lock-button"])
        let locked = await wait("document.readyState === 'complete' && !document.getElementById('lock').hidden && document.getElementById('app').hidden", timeout: 10)
        check("Lock returns to the password screen", locked != nil)

        print("webkit chat export")
        await load(fixture.chat)
        await submit(password)
        let chat = await wait("document.getElementById('title').textContent === 'Alice Cooper' && !!document.querySelector('iframe.view') && !!\(frameDoc).querySelector('.history')", timeout: 20)
        check("chat export opens messages.html", chat != nil)
        let firstHash = await js("location.hash") as? String ?? ""
        await click(["iframe.view", ".pagination a"])
        _ = await wait("location.hash !== '\(firstHash)' && !!\(frameDoc).querySelector('.history')", timeout: 15)
        let secondHash = await js("location.hash") as? String ?? ""
        check("pagination opens the next page", secondHash != firstHash && secondHash.hasPrefix("#/p/"), [firstHash, secondHash])
        _ = await js("history.back()")
        check("back returns to the first page", await wait("location.hash === '\(firstHash)' && !!\(frameDoc).querySelector('a.media_voice_message')", timeout: 15) != nil)
        await shot("wk-09-chat-export")

        print("webkit json export")
        await load(fixture.json)
        await submit(password)
        let list = await wait("!document.getElementById('files').hidden && document.querySelectorAll('#list .row').length", timeout: 20) as? NSNumber
        check("JSON export opens the file list", list?.intValue == 2, list ?? "nil")
        await shot("wk-10-json-export")
    }

    func countFiles(_ root: String) -> Int {
        var count = 0
        let enumerator = FileManager.default.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: [.isRegularFileKey])
        while let url = enumerator?.nextObject() as? URL {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                count += 1
            }
        }
        return count
    }

    nonisolated func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        MainActor.assumeIsolated {
            decisionHandler(navigationAction.shouldPerformDownload ? .download : .allow)
        }
    }

    nonisolated func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        MainActor.assumeIsolated {
            download.delegate = self
        }
    }

    nonisolated func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        MainActor.assumeIsolated {
            download.delegate = self
        }
    }

    nonisolated func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping @MainActor (URL?) -> Void) {
        MainActor.assumeIsolated {
            let folder = downloads.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let destination = folder.appendingPathComponent(suggestedFilename)
            pendingNames[ObjectIdentifier(download)] = (suggestedFilename, destination)
            completionHandler(destination)
        }
    }

    var pendingNames: [ObjectIdentifier: (String, URL)] = [:]

    nonisolated func downloadDidFinish(_ download: WKDownload) {
        MainActor.assumeIsolated {
            if let entry = pendingNames[ObjectIdentifier(download)] {
                finishedDownloads[entry.0] = entry.1
            }
        }
    }

    nonisolated func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        MainActor.assumeIsolated {
            print("  info download failed: \(error)")
        }
    }
}

let arguments = CommandLine.arguments
guard arguments.count >= 4, let data = FileManager.default.contents(atPath: arguments[1]), let fixture = try? JSONDecoder().decode(Fixture.self, from: data) else {
    FileHandle.standardError.write(Data("usage: wk-viewer-test <fixture.json> <password> <screenshot dir>\n".utf8))
    exit(2)
}
let application = NSApplication.shared
application.setActivationPolicy(.accessory)
MainActor.assumeIsolated {
    let runner = Runner(fixture: fixture, password: arguments[2], shots: URL(fileURLWithPath: arguments[3], isDirectory: true))
    Task { @MainActor in
        await runner.run()
        try? FileManager.default.removeItem(at: runner.downloads)
        print("webkit: \(runner.passed) passed, \(runner.failures.count) failed")
        exit(runner.failures.isEmpty ? 0 : 1)
    }
}
application.run()
