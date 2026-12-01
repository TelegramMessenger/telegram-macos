import XCTest
@testable import HarnessCore

final class GmailTests: XCTestCase {
    private final class FakeGoogle {
        var stored: String?
        private let lock = NSLock()
        private var received: [URLRequest] = []
        var token: (URLRequest) -> (status: Int, body: Data)? = { _ in nil }
        var gmail: (URLRequest) -> (status: Int, body: Data)? = { _ in (200, Data("{}".utf8)) }

        var requests: [URLRequest] {
            lock.lock()
            defer { lock.unlock() }
            return received
        }

        func fetch(_ request: URLRequest) -> (status: Int, body: Data)? {
            lock.lock()
            received.append(request)
            lock.unlock()
            if request.url?.host == "oauth2.googleapis.com" {
                return token(request)
            }
            return gmail(request)
        }

        func account(now: @escaping () -> Date = Date.init, client: GoogleOAuthClient? = GoogleOAuthClient(clientId: "client.apps.googleusercontent.com", clientSecret: "desktop-secret")) -> GoogleAccount {
            return GoogleAccount(service: "gmail", title: "Gmail", scopes: GmailAPI.scopes, client: { client }, read: { self.stored }, write: { self.stored = $0 }, fetch: { self.fetch($0) }, now: now)
        }

        func form(_ request: URLRequest) -> [String: String] {
            return ChatGPTLoopback.parse(query: String(decoding: request.httpBody ?? Data(), as: UTF8.self))
        }
    }

    private static func json(_ object: Any, status: Int = 200) -> (status: Int, body: Data)? {
        return (status, try! JSONSerialization.data(withJSONObject: object))
    }

    private static func idToken(email: String) -> String {
        let payload = ChatGPTAccount.base64URL(try! JSONSerialization.data(withJSONObject: ["email": email, "sub": "1"]))
        return "eyJhbGciOiJSUzI1NiJ9.\(payload).signature"
    }

    private func signedIn(_ google: FakeGoogle, now: @escaping () -> Date = Date.init) throws -> GoogleAccount {
        let account = google.account(now: now)
        let authorization = try account.beginSignIn(redirectURI: "http://127.0.0.1:5555/callback").get()
        google.token = { _ in GmailTests.json(["access_token": "access-1", "refresh_token": "refresh-1", "expires_in": 3600, "id_token": GmailTests.idToken(email: "anna@gmail.com"), "scope": (["openid", "https://www.googleapis.com/auth/userinfo.email"] + GmailAPI.scopes).joined(separator: " ")]) }
        _ = try account.completeSignIn(authorization, callback: ["state": authorization.state, "code": "code-1"]).get()
        return account
    }

    func testTheSignInURLUsesPKCEOfflineAccessAndTheGmailScopes() throws {
        let google = FakeGoogle()
        let authorization = try google.account().beginSignIn(redirectURI: "http://127.0.0.1:5555/callback").get()
        let query = ChatGPTLoopback.parse(query: authorization.url.query ?? "")
        XCTAssertEqual(authorization.url.host, "accounts.google.com")
        XCTAssertEqual(query["client_id"], "client.apps.googleusercontent.com")
        XCTAssertEqual(query["redirect_uri"], "http://127.0.0.1:5555/callback")
        XCTAssertEqual(query["response_type"], "code")
        XCTAssertEqual(query["code_challenge_method"], "S256")
        XCTAssertEqual(query["code_challenge"], GoogleAccount.challenge(authorization.verifier))
        XCTAssertNotEqual(query["code_challenge"], authorization.verifier)
        XCTAssertEqual(query["access_type"], "offline")
        XCTAssertEqual(query["prompt"], "consent")
        XCTAssertEqual(query["state"], authorization.state)
        let scopes = Set((query["scope"] ?? "").split(separator: " ").map(String.init))
        XCTAssertTrue(scopes.isSuperset(of: ["openid", "email"] + GmailAPI.scopes), "\(scopes)")
        XCTAssertNil(query["login_hint"])
        XCTAssertEqual(GoogleAccount.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM", "RFC 7636 appendix B")
    }

    func testAKnownAccountIsSuggestedOnTheNextSignIn() throws {
        let google = FakeGoogle()
        let account = try signedIn(google)
        let query = ChatGPTLoopback.parse(query: try account.beginSignIn(redirectURI: "http://127.0.0.1:1/callback").get().url.query ?? "")
        XCTAssertEqual(query["login_hint"], "anna@gmail.com")
    }

    func testAForeignOrCancelledCallbackIsRefused() throws {
        let google = FakeGoogle()
        let account = google.account()
        let authorization = try account.beginSignIn(redirectURI: "http://127.0.0.1:5555/callback").get()
        guard case let .failure(mismatch) = account.completeSignIn(authorization, callback: ["state": "other", "code": "x"]) else {
            return XCTFail("a different state must be refused")
        }
        XCTAssertTrue(mismatch.message.contains("didn't match"))
        guard case let .failure(denied) = account.completeSignIn(authorization, callback: ["state": authorization.state, "error": "access_denied"]) else {
            return XCTFail("a denied sign-in fails")
        }
        XCTAssertTrue(denied.message.contains("cancelled"))
        XCTAssertTrue(google.requests.isEmpty, "nothing is exchanged for a refused callback")
        XCTAssertFalse(account.isSignedIn)
    }

    func testTheCodeIsExchangedWithTheVerifierAndTheGrantIsKeptOnlyInTheStore() throws {
        let google = FakeGoogle()
        let account = try signedIn(google)
        let exchange = google.form(try XCTUnwrap(google.requests.last))
        XCTAssertEqual(exchange["grant_type"], "authorization_code")
        XCTAssertEqual(exchange["code"], "code-1")
        XCTAssertEqual(exchange["client_secret"], "desktop-secret")
        XCTAssertEqual(exchange["redirect_uri"], "http://127.0.0.1:5555/callback")
        XCTAssertEqual(exchange["code_verifier"]?.count ?? 0, 64)
        XCTAssertEqual(account.credentials?.email, "anna@gmail.com")
        XCTAssertEqual(account.credentials?.refreshToken, "refresh-1")
        XCTAssertTrue(google.stored?.contains("refresh-1") ?? false)
        XCTAssertEqual(try account.accessToken().get(), "access-1")
        XCTAssertEqual(google.requests.count, 1, "a fresh token is used without a refresh")
    }

    func testAMissingPermissionFailsTheSignIn() throws {
        let google = FakeGoogle()
        let account = google.account()
        let authorization = try account.beginSignIn(redirectURI: "http://127.0.0.1:5555/callback").get()
        google.token = { _ in GmailTests.json(["access_token": "a", "refresh_token": "r", "scope": "openid email https://www.googleapis.com/auth/gmail.readonly"]) }
        guard case let .failure(error) = account.completeSignIn(authorization, callback: ["state": authorization.state, "code": "c"]) else {
            return XCTFail("unchecked boxes must fail")
        }
        XCTAssertTrue(error.message.contains("every permission"))
        XCTAssertFalse(account.isSignedIn)
    }

    func testAnExpiredTokenIsRenewedAndARevokedGrantAsksToSignInAgain() throws {
        let google = FakeGoogle()
        var clock = Date()
        let account = try signedIn(google, now: { clock })
        clock = clock.addingTimeInterval(4000)
        google.token = { _ in GmailTests.json(["access_token": "access-2", "expires_in": 3600]) }
        XCTAssertEqual(try account.accessToken().get(), "access-2")
        let refresh = google.form(try XCTUnwrap(google.requests.last))
        XCTAssertEqual(refresh["grant_type"], "refresh_token")
        XCTAssertEqual(refresh["refresh_token"], "refresh-1")
        XCTAssertEqual(account.credentials?.refreshToken, "refresh-1", "Google keeps the refresh token when it doesn't rotate it")
        clock = clock.addingTimeInterval(4000)
        google.token = { _ in GmailTests.json(["error": "invalid_grant"], status: 400) }
        guard case let .failure(error) = account.accessToken() else {
            return XCTFail("a revoked grant fails")
        }
        XCTAssertEqual(error.message, account.signInAgain)
        XCTAssertFalse(account.isSignedIn)
        XCTAssertNil(google.stored)
    }

    func testSigningOutRevokesAndForgetsTheGrant() throws {
        let google = FakeGoogle()
        let account = try signedIn(google)
        google.token = { _ in (200, Data()) }
        account.signOut()
        let revoke = try XCTUnwrap(google.requests.last)
        XCTAssertEqual(revoke.url?.absoluteString, GoogleAccount.revokeURL)
        XCTAssertEqual(google.form(revoke)["token"], "refresh-1")
        XCTAssertNil(google.stored)
        XCTAssertFalse(account.isSignedIn)
    }

    func testTheClientComesFromGooglesDownloadedFileOrTheEnvironment() throws {
        let installed = Data(#"{"installed":{"client_id":"id.apps.googleusercontent.com","client_secret":"GOCSPX-x","redirect_uris":["http://localhost"]}}"#.utf8)
        XCTAssertEqual(GoogleOAuthClient.parse(installed), GoogleOAuthClient(clientId: "id.apps.googleusercontent.com", clientSecret: "GOCSPX-x"))
        XCTAssertEqual(GoogleOAuthClient.parse(Data(#"{"client_id":"flat"}"#.utf8))?.clientId, "flat")
        XCTAssertNil(GoogleOAuthClient.parse(Data("{}".utf8)))
        let file = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("google-oauth-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try installed.write(to: file)
        XCTAssertEqual(GoogleOAuthClient.load(file: file, environment: [:])?.clientId, "id.apps.googleusercontent.com")
        XCTAssertEqual(GoogleOAuthClient.load(file: file, environment: [GoogleOAuthClient.idVariable: "dev"])?.clientId, "dev")
        XCTAssertNil(GoogleOAuthClient.load(file: nil, environment: [:]))
        let google = FakeGoogle()
        guard case let .failure(error) = google.account(client: nil).beginSignIn(redirectURI: "http://127.0.0.1:1/callback") else {
            return XCTFail("no client, no sign-in")
        }
        XCTAssertEqual(error.message, GoogleAccount.notConfigured)
    }

    func testMessagesAreUTF8MIMEWithReplyHeaders() throws {
        let built = GmailMIME.build(GmailMIME.Message(from: "anna@gmail.com", to: ["bob@example.com", "Кира <kira@example.com>"], subject: "Привет, отчёт", body: "Строка один\nline two", inReplyTo: "<m1@mail.gmail.com>", references: "<m0@mail.gmail.com>"))
        let parts = built.components(separatedBy: "\r\n\r\n")
        let headers = parts[0].components(separatedBy: "\r\n")
        XCTAssertTrue(headers.contains("Subject: =?UTF-8?B?" + Data("Привет, отчёт".utf8).base64EncodedString() + "?="))
        XCTAssertTrue(headers.contains("In-Reply-To: <m1@mail.gmail.com>"))
        XCTAssertTrue(headers.contains("References: <m0@mail.gmail.com> <m1@mail.gmail.com>"))
        XCTAssertTrue(headers.contains("Content-Type: text/plain; charset=UTF-8"))
        XCTAssertTrue(headers.contains("Content-Transfer-Encoding: base64"))
        XCTAssertTrue(headers.contains("To: bob@example.com, Кира <kira@example.com>"))
        let body = try XCTUnwrap(Data(base64Encoded: parts[1].replacingOccurrences(of: "\r\n", with: "")))
        XCTAssertEqual(String(decoding: body, as: UTF8.self), "Строка один\r\nline two")
        XCTAssertTrue(parts[1].components(separatedBy: "\r\n").allSatisfy { $0.count <= 76 })
        XCTAssertEqual(GmailMIME.encodedWord("Plain"), "Plain")
        XCTAssertEqual(GmailMIME.build(GmailMIME.Message(to: ["a@b.c"], subject: "x\r\nBcc: evil@x", body: "")).components(separatedBy: "\r\n").filter { $0.hasPrefix("Bcc:") }, [], "a subject can't add headers")
        XCTAssertEqual(GmailMIME.replySubject("Re: Lunch"), "Re: Lunch")
        XCTAssertEqual(GmailMIME.replySubject("Lunch"), "Re: Lunch")
        XCTAssertFalse(GmailMIME.raw(GmailMIME.Message(to: ["a@b.c"], subject: "s", body: "b")).contains("="))
    }

    private func handler(_ google: FakeGoogle, account: GoogleAccount, confirm: @escaping (MacConfirmation) -> Bool) -> GmailToolHandler {
        return GmailToolHandler(account: account, api: GmailAPI(account: account, fetch: { google.fetch($0) }), journal: Journal(url: nil), confirm: confirm)
    }

    private static let original: [String: Any] = ["id": "m1", "threadId": "t1", "payload": ["headers": [["name": "Message-ID", "value": "<m1@mail.gmail.com>"], ["name": "Subject", "value": "Lunch"], ["name": "From", "value": "Bob <bob@example.com>"]]]]

    func testToolsMapToTheGmailAPI() throws {
        let google = FakeGoogle()
        let account = try signedIn(google)
        google.gmail = { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/messages") {
                return GmailTests.json(["messages": [["id": "m1", "threadId": "t1"]]])
            }
            if path.hasSuffix("/messages/m1") {
                var message = GmailTests.original
                message["snippet"] = "Are we on?"
                message["labelIds"] = ["UNREAD", "INBOX"]
                message["payload"] = ["mimeType": "multipart/alternative", "headers": (GmailTests.original["payload"] as! [String: Any])["headers"]!, "parts": [["mimeType": "text/html", "body": ["data": ChatGPTAccount.base64URL(Data("<p>Hi&nbsp;<b>there</b></p><script>x()</script>".utf8))]], ["mimeType": "application/pdf", "filename": "menu.pdf", "body": ["size": 2048, "attachmentId": "a"]]]]
                return GmailTests.json(message)
            }
            return GmailTests.json([:])
        }
        let tools = handler(google, account: account) { _ in true }
        let found = tools.call("search", body: try JSONSerialization.data(withJSONObject: ["query": "from:bob is:unread", "limit": 5]))
        let search = try XCTUnwrap(google.requests.first { $0.url?.path.hasSuffix("/messages") == true })
        XCTAssertEqual(search.value(forHTTPHeaderField: "Authorization"), "Bearer access-1")
        let query = ChatGPTLoopback.parse(query: search.url?.query ?? "")
        XCTAssertEqual(query["q"], "from:bob is:unread")
        XCTAssertEqual(query["maxResults"], "5")
        let first = try XCTUnwrap(((found.body["result"] as? [String: Any])?["messages"] as? [[String: Any]])?.first, "\(found.body)")
        XCTAssertEqual(first["subject"] as? String, "Lunch")
        XCTAssertEqual(first["unread"] as? Bool, true)
        let read = tools.call("read", body: try JSONSerialization.data(withJSONObject: ["id": "m1"]))
        let message = try XCTUnwrap(read.body["result"] as? [String: Any], "\(read.body)")
        XCTAssertEqual(message["body"] as? String, "Hi there")
        XCTAssertEqual((message["attachments"] as? [[String: Any]])?.first?["name"] as? String, "menu.pdf")
        _ = tools.call("modify", body: try JSONSerialization.data(withJSONObject: ["id": "m1", "action": "archive"]))
        let modify = try XCTUnwrap(google.requests.last)
        XCTAssertEqual(modify.url?.path, "/gmail/v1/users/me/messages/m1/modify")
        let change = try XCTUnwrap((try JSONSerialization.jsonObject(with: modify.httpBody ?? Data())) as? [String: Any])
        XCTAssertEqual(change["removeLabelIds"] as? [String], ["INBOX"])
    }

    func testASearchFetchesItsResultsSeveralAtATimeAndKeepsTheirOrder() throws {
        let google = FakeGoogle()
        let account = try signedIn(google)
        let ids = (1 ... 12).map { "m\($0)" }
        let lock = NSLock()
        var running = 0
        var most = 0
        google.gmail = { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/messages") {
                return GmailTests.json(["messages": ids.map { ["id": $0, "threadId": "t"] }])
            }
            lock.lock()
            running += 1
            most = max(most, running)
            lock.unlock()
            Thread.sleep(forTimeInterval: 0.1)
            lock.lock()
            running -= 1
            lock.unlock()
            let id = (path as NSString).lastPathComponent
            return GmailTests.json(["id": id, "threadId": "t", "snippet": "about \(id)", "payload": ["headers": [["name": "Subject", "value": "Subject \(id)"]]]])
        }
        let api = GmailAPI(account: account, fetch: { google.fetch($0) })
        let began = Date()
        let found = try api.search(query: "", limit: 12).get()
        XCTAssertEqual(found.map { $0["id"] as? String }, ids, "newest first, as Gmail listed them")
        XCTAssertEqual(found.map { $0["subject"] as? String }, ids.map { "Subject \($0)" })
        XCTAssertLessThan(Date().timeIntervalSince(began), 0.9, "twelve messages one after another take 1.2 s")
        XCTAssertGreaterThan(most, 1)
        XCTAssertLessThanOrEqual(most, GmailAPI.fetchesAtOnce, "no more at once than one host is given connections")
        XCTAssertEqual(google.requests.filter { $0.url?.path.contains("/messages/") == true }.count, 12)
    }

    func testASearchThatCantFetchOneResultFailsWithThatReasonAndStopsFetching() throws {
        let google = FakeGoogle()
        let account = try signedIn(google)
        let ids = (1 ... 25).map { "m\($0)" }
        google.gmail = { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/messages") {
                return GmailTests.json(["messages": ids.map { ["id": $0] }])
            }
            if path.hasSuffix("/m3") {
                return GmailTests.json(["error": ["message": "Rate limit exceeded"]], status: 429)
            }
            Thread.sleep(forTimeInterval: 0.05)
            return GmailTests.json(["id": (path as NSString).lastPathComponent])
        }
        guard case let .failure(error) = GmailAPI(account: account, fetch: { google.fetch($0) }).search(query: "x", limit: 25) else {
            return XCTFail("one result that can't be read is not a shorter list")
        }
        XCTAssertEqual(error.message, "Gmail answered: Rate limit exceeded")
        XCTAssertLessThan(google.requests.filter { $0.url?.path.contains("/messages/") == true }.count, 25, "the rest are not asked for once one failed")
    }

    func testResultsComeBackInTheOrderTheyWereAskedFor() {
        let inputs = Array(0 ..< 40)
        let doubled = GmailAPI.inOrder(inputs, atOnce: 6) { value -> Result<Int, HarnessFailure> in
            Thread.sleep(forTimeInterval: Double((value * 7) % 5) / 1000)
            return .success(value * 2)
        }
        XCTAssertEqual(try? doubled.get(), inputs.map { $0 * 2 })
        XCTAssertEqual(try? GmailAPI.inOrder([Int](), atOnce: 6) { .success($0) }.get(), [])
        XCTAssertEqual(try? GmailAPI.inOrder([5], atOnce: 6) { .success($0) }.get(), [5])
        XCTAssertEqual(try? GmailAPI.inOrder([1, 2, 3], atOnce: 1) { .success($0) }.get(), [1, 2, 3])
        XCTAssertEqual(try? GmailAPI.inOrder([1, 2, 3], atOnce: 0) { .success($0) }.get(), [1, 2, 3])
        guard case let .failure(error) = GmailAPI.inOrder(inputs, atOnce: 6, { value -> Result<Int, HarnessFailure> in
            value == 4 || value == 9 ? .failure(HarnessFailure("no \(value)")) : .success(value)
        }) else {
            return XCTFail("a failure is not dropped")
        }
        XCTAssertTrue(["no 4", "no 9"].contains(error.message))
    }

    func testGmailReadsRunBesideEachOtherAndChangesKeepTheirOrder() {
        let arguments = ToolCatalog.gmail.serverArguments
        let parallel = Set((arguments.first { $0.hasPrefix("parallel=") } ?? "").dropFirst("parallel=".count).split(separator: ",").map(String.init))
        XCTAssertEqual(parallel, ["search", "read"])
        for write in ["draft", "send", "modify"] {
            XCTAssertTrue(ToolCatalog.gmail.names.contains(write))
            XCTAssertFalse(parallel.contains(write), "\(write) changes the mailbox")
        }
        XCTAssertTrue(GuestScripts.bootstrap(config: .default, agentAPIKey: "k").contains("mcp_servers.gmail.supports_parallel_tool_calls true"))
    }

    func testAGmailChangeQueuedBehindAConfirmationIsNotRefusedForWaiting() {
        let arguments = ToolCatalog.gmail.serverArguments
        let wait = Int((arguments.first { $0.hasPrefix("wait=") } ?? "").dropFirst("wait=".count)) ?? 0
        XCTAssertGreaterThanOrEqual(wait, ToolService.longestConfirmation, "two emails sent in one step: the second waits while the user reads the first one's confirmation")
        XCTAssertGreaterThanOrEqual(ToolCatalog.gmail.timeout - wait, ToolService.longestConfirmation, "and still has time for a confirmation of its own before the agent stops waiting for it")
        XCTAssertTrue(GuestScripts.bootstrap(config: .default, agentAPIKey: "k").contains("mcp_servers.gmail.timeout \(ToolCatalog.gmail.timeout)"))
    }

    func testAReplyIsSentInItsThreadOnlyAfterTheUserAllowsIt() throws {
        let google = FakeGoogle()
        let account = try signedIn(google)
        google.gmail = { request in
            request.url?.path.hasSuffix("/messages/m1") == true ? GmailTests.json(GmailTests.original) : GmailTests.json(["id": "sent-1", "threadId": "t1"])
        }
        var asked: [MacConfirmation] = []
        var allow = false
        let tools = handler(google, account: account) { confirmation in
            asked.append(confirmation)
            return allow
        }
        let arguments = try JSONSerialization.data(withJSONObject: ["reply_to": "m1", "body": "Yes, 1 pm works."])
        let refused = tools.call("send", body: arguments)
        XCTAssertEqual(refused.body["ok"] as? Bool, false)
        XCTAssertFalse(google.requests.contains { $0.url?.path.hasSuffix("/messages/send") == true }, "nothing is sent without the user's yes")
        XCTAssertEqual(asked.first?.script, "gmail-send")
        XCTAssertTrue(asked.first?.text.contains("To: Bob <bob@example.com>") ?? false, asked.first?.text ?? "")
        XCTAssertTrue(asked.first?.text.contains("Subject: Re: Lunch") ?? false)
        XCTAssertTrue(asked.first?.text.contains("Yes, 1 pm works.") ?? false)
        allow = true
        let sent = tools.call("send", body: arguments)
        XCTAssertEqual(sent.body["ok"] as? Bool, true, "\(sent.body)")
        let request = try XCTUnwrap(google.requests.last)
        XCTAssertEqual(request.url?.path, "/gmail/v1/users/me/messages/send")
        let object = try XCTUnwrap((try JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any])
        XCTAssertEqual(object["threadId"] as? String, "t1")
        let raw = String(decoding: try XCTUnwrap(ChatGPTAccount.base64URLDecode(object["raw"] as? String ?? "")), as: UTF8.self)
        XCTAssertTrue(raw.contains("In-Reply-To: <m1@mail.gmail.com>"))
        XCTAssertTrue(raw.contains("From: anna@gmail.com"))
        XCTAssertTrue(raw.contains("Subject: Re: Lunch"))
    }

    func testTrashAsksAndDraftsNeverAsk() throws {
        let google = FakeGoogle()
        let account = try signedIn(google)
        var asked = 0
        let tools = handler(google, account: account) { _ in
            asked += 1
            return false
        }
        XCTAssertEqual(tools.call("modify", body: try JSONSerialization.data(withJSONObject: ["id": "m1", "action": "trash"])).body["ok"] as? Bool, false)
        XCTAssertFalse(google.requests.contains { $0.url?.path.hasSuffix("/trash") == true })
        XCTAssertEqual(asked, 1)
        google.gmail = { _ in GmailTests.json(["id": "d1", "message": ["id": "m9"]]) }
        let draft = tools.call("draft", body: try JSONSerialization.data(withJSONObject: ["to": "bob@example.com", "subject": "Hi", "body": "Draft"]))
        XCTAssertEqual((draft.body["result"] as? [String: Any])?["draft_id"] as? String, "d1", "\(draft.body)")
        XCTAssertEqual(asked, 1)
    }

    func testWithoutASignInTheToolsSayHowToConnect() {
        let google = FakeGoogle()
        let account = google.account()
        let reply = handler(google, account: account) { _ in true }.call("search", body: Data("{}".utf8))
        XCTAssertEqual(reply.body["ok"] as? Bool, false)
        XCTAssertTrue((reply.body["error"] as? String ?? "").contains("Sign in with Google"))
        XCTAssertTrue(ToolCatalog.services.contains { $0.id == "gmail" })
        XCTAssertEqual(Set(ToolCatalog.gmail.names), ["search", "read", "draft", "send", "modify"])
    }

    func testAnExpiredAccessTokenIsRenewedOnce() throws {
        let google = FakeGoogle()
        let account = try signedIn(google)
        var calls = 0
        google.gmail = { _ in
            calls += 1
            return calls == 1 ? GmailTests.json(["error": ["message": "Invalid Credentials"]], status: 401) : GmailTests.json(["labels": [["id": "INBOX", "name": "INBOX"]]])
        }
        google.token = { _ in GmailTests.json(["access_token": "access-2", "expires_in": 3600]) }
        XCTAssertEqual(try GmailAPI(account: account, fetch: { google.fetch($0) }).labels().get().first?["id"], "INBOX")
        XCTAssertEqual(google.requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer access-2")
    }
}

final class GoogleRenewalTests: XCTestCase {
    private func signedIn(expiresIn: TimeInterval) -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let credentials = GoogleCredentials(email: "a@b.c", refreshToken: "r1", accessToken: "old", expiresAt: Date().addingTimeInterval(expiresIn), scopes: GmailAPI.scopes)
        return String(decoding: try! encoder.encode(credentials), as: UTF8.self)
    }

    func testAFailedRenewalWithNoUsableTokenWaitsBeforeTheNextTry() {
        var clock = Date()
        var calls = 0
        let stored = signedIn(expiresIn: -10)
        let account = GoogleAccount(service: "gmail", title: "Gmail", scopes: GmailAPI.scopes, client: { GoogleOAuthClient(clientId: "c", clientSecret: "") }, read: { stored }, write: { _ in }, fetch: { _ in
            calls += 1
            return nil
        }, now: { clock })
        _ = account.accessToken()
        guard case let .failure(error) = account.accessToken() else {
            return XCTFail("there is no token to fall back on")
        }
        XCTAssertTrue(error.retryable)
        XCTAssertEqual(calls, 1, "every Gmail call right after a failed renewal doesn't hit Google's token endpoint again")
        clock = clock.addingTimeInterval(ChatGPTAccount.renewalBackoff + 1)
        _ = account.accessToken()
        XCTAssertEqual(calls, 2, "it tries again after the pause")
    }

    func testAStatusCheckDoesNotWaitForASlowGoogleRenewal() {
        let stored = signedIn(expiresIn: 30)
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let account = GoogleAccount(service: "gmail", title: "Gmail", scopes: GmailAPI.scopes, client: { GoogleOAuthClient(clientId: "c", clientSecret: "") }, read: { stored }, write: { _ in }, fetch: { _ in
            entered.signal()
            release.wait()
            return (200, Data("{\"access_token\":\"new\",\"expires_in\":3600}".utf8))
        })
        let renewed = expectation(description: "renewed")
        DispatchQueue.global().async {
            XCTAssertEqual(try? account.accessToken().get(), "new")
            renewed.fulfill()
        }
        XCTAssertEqual(entered.wait(timeout: .now() + 5), .success)
        let started = Date()
        XCTAssertTrue(account.isSignedIn)
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.5, "the Plugins page and the connect tool don't wait on Google")
        release.signal()
        wait(for: [renewed], timeout: 5)
    }

    func testARenewedTokenSurvivesAKeychainThatWontSaveAndFailuresBackOff() {
        let stored = signedIn(expiresIn: 30)
        var calls = 0
        var failing = false
        let account = GoogleAccount(service: "gmail", title: "Gmail", scopes: GmailAPI.scopes, client: { GoogleOAuthClient(clientId: "c", clientSecret: "") }, read: { stored }, write: { _ in throw HarnessFailure("keychain locked") }, fetch: { _ in
            calls += 1
            return failing ? nil : (200, Data("{\"access_token\":\"new\",\"expires_in\":3600}".utf8))
        })
        XCTAssertEqual(try account.accessToken().get(), "new")
        XCTAssertEqual(try account.accessToken().get(), "new", "the new token is kept in memory when the Keychain refuses it")
        XCTAssertEqual(calls, 1)
        let offline = GoogleAccount(service: "gmail", title: "Gmail", scopes: GmailAPI.scopes, client: { GoogleOAuthClient(clientId: "c", clientSecret: "") }, read: { stored }, write: { _ in }, fetch: { _ in
            calls += 1
            return nil
        })
        failing = true
        calls = 0
        guard case .failure = offline.accessToken() else { return XCTFail("the first renewal fails") }
        XCTAssertEqual(try offline.accessToken().get(), "old", "the token still works for a few seconds, so no second network wait")
        XCTAssertEqual(calls, 1)
    }
}
