import Foundation
import CryptoKit
import Security

public struct ChatGPTCredentials: Codable, Equatable {
    public var clientId: String
    public var hostId: String
    public var email: String?
    public var subject: String?
    public var idToken: String?
    public var accessToken: String?
    public var refreshToken: String?
    public var expiresAt: Date?
    public var scopes: [String]

    public init(clientId: String = "", hostId: String = ChatGPTCredentials.newHostId(), email: String? = nil, subject: String? = nil, idToken: String? = nil, accessToken: String? = nil, refreshToken: String? = nil, expiresAt: Date? = nil, scopes: [String] = []) {
        self.clientId = clientId
        self.hostId = hostId
        self.email = email
        self.subject = subject
        self.idToken = idToken
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.scopes = scopes
    }

    public static func newHostId() -> String {
        return "urn:uuid:" + UUID().uuidString.lowercased()
    }

    public var isSignedIn: Bool {
        return !(refreshToken ?? "").isEmpty && !clientId.isEmpty
    }

    public var canUsePlan: Bool {
        return isSignedIn && scopes.contains(ChatGPTAccount.planScope)
    }

    public var signedOut: ChatGPTCredentials {
        var copy = self
        copy.accessToken = nil
        copy.refreshToken = nil
        copy.expiresAt = nil
        copy.scopes = []
        return copy
    }
}

public protocol ChatGPTCredentialStore: AnyObject {
    func load() -> ChatGPTCredentials?
    func fresh() -> ChatGPTCredentials?
    func save(_ credentials: ChatGPTCredentials) throws
}

public extension ChatGPTCredentialStore {
    func fresh() -> ChatGPTCredentials? {
        return load()
    }
}

public final class KeychainChatGPTStore: ChatGPTCredentialStore {
    public static let cacheLifetime: TimeInterval = 30
    public static let spareAccount = "chatgpt.spare"
    static let stampKey = "savedAt"

    private let read: () throws -> String?
    private let write: (String) throws -> Void
    private let lock = NSLock()
    private var cached: (text: String?, date: Date)?
    private var unsaved: String?
    private var stamped: Double = 0
    private(set) var reads = 0

    public convenience init(secrets: SecretStore) {
        let slots = KeychainChatGPTStore.slots(
            get: { try secrets.get(account: $0) },
            set: { try secrets.set(account: $0, value: $1) },
            remove: { try secrets.remove(account: $0) }
        )
        self.init(read: slots.read, write: slots.write)
    }

    static func slots(primary: String = SecretKind.chatgpt.rawValue, spare: String = KeychainChatGPTStore.spareAccount, get: @escaping (String) throws -> String?, set: @escaping (String, String) throws -> Void, remove: @escaping (String) throws -> Void) -> (read: () throws -> String?, write: (String) throws -> Void) {
        return (
            read: {
                guard let kept = (try? get(spare)) ?? nil else {
                    return try get(primary)
                }
                guard let usual = (try? get(primary)) ?? nil, stamp(usual) > stamp(kept) else {
                    return kept
                }
                return usual
            },
            write: { text in
                do {
                    try set(primary, text)
                } catch {
                    try set(spare, text)
                    return
                }
                try? remove(spare)
            }
        )
    }

    static func stamp(_ text: String) -> Double {
        let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
        return (object?[stampKey] as? NSNumber)?.doubleValue ?? 0
    }

    init(read: @escaping () throws -> String?, write: @escaping (String) throws -> Void) {
        self.read = read
        self.write = write
    }

    public func load() -> ChatGPTCredentials? {
        return load(fresh: false)
    }

    public func fresh() -> ChatGPTCredentials? {
        return load(fresh: true)
    }

    private func load(fresh: Bool) -> ChatGPTCredentials? {
        lock.lock()
        let text: String?
        if let pending = unsaved {
            if (try? write(pending)) != nil {
                unsaved = nil
                cached = (pending, Date())
            }
            text = pending
        } else if !fresh, let cached, Date().timeIntervalSince(cached.date) < KeychainChatGPTStore.cacheLifetime {
            text = cached.text
        } else {
            reads += 1
            do {
                text = try read()
                cached = (text, Date())
            } catch {
                text = cached?.text
            }
        }
        if let text {
            stamped = max(stamped, KeychainChatGPTStore.stamp(text))
        }
        lock.unlock()
        guard let text else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(ChatGPTCredentials.self, from: Data(text.utf8))
    }

    public func save(_ credentials: ChatGPTCredentials) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        var object = try JSONSerialization.jsonObject(with: encoder.encode(credentials)) as? [String: Any] ?? [:]
        lock.lock()
        defer { lock.unlock() }
        stamped = max(Date().timeIntervalSince1970, stamped + 0.001)
        object[KeychainChatGPTStore.stampKey] = stamped
        let text = String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
        do {
            try write(text)
            unsaved = nil
        } catch {
            unsaved = text
            cached = (text, Date())
            throw error
        }
        cached = (text, Date())
    }
}

public final class ChatGPTAccount {
    public typealias Fetch = (URLRequest) -> (status: Int, body: Data)?

    public static let issuer = "https://auth.openai.com"
    public static let authorizeURL = "https://auth.openai.com/api/accounts/authorize"
    public static let tokenURL = "https://auth.openai.com/api/accounts/oauth/token"
    public static let jwksURL = "https://auth.openai.com/.well-known/jwks.json"
    public static let resource = "https://api.openai.com/v1"
    public static let registrationClient = "dynamic_agent_client"
    public static let planScope = "chatgpt.tokens.use.direct"
    public static let scope = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"
    public static let appName = "Telegram Dictator"
    public static let callbackPath = "/auth/callback"
    public static let terminalRefreshErrors: Set<String> = ["invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired", "refresh_token_invalidated", "refresh_token_reused"]

    private let store: ChatGPTCredentialStore
    private let fetch: Fetch
    private let journal: Journal?
    private let lock = NSLock()
    private let renewing = NSLock()
    private var renewalFailedAt: Date?
    private var closed = false
    private var ended = false
    private let now: () -> Date

    public var onSignInEnded: (() -> Void)?

    public static let renewalBackoff: TimeInterval = 60

    public init(store: ChatGPTCredentialStore, journal: Journal? = nil, fetch: Fetch? = nil, now: @escaping () -> Date = Date.init) {
        self.store = store
        self.journal = journal
        self.fetch = fetch ?? LLMKeyValidator.urlSessionFetch
        self.now = now
    }

    public var credentials: ChatGPTCredentials? {
        lock.lock()
        defer { lock.unlock() }
        return store.load()
    }

    public var isSignedIn: Bool {
        return credentials?.canUsePlan ?? false
    }

    public static let refreshMargin: TimeInterval = 300
    public static let renewalMargin: TimeInterval = 900

    public func renewIfExpiring(within margin: TimeInterval = ChatGPTAccount.renewalMargin) {
        guard isSignedIn else {
            return
        }
        _ = accessToken(margin: margin)
    }

    public func close(within seconds: TimeInterval) {
        let held = renewing.lock(before: Date().addingTimeInterval(seconds))
        lock.lock()
        closed = true
        _ = store.load()
        lock.unlock()
        if held {
            renewing.unlock()
        }
    }

    public func accessToken(margin: TimeInterval = ChatGPTAccount.refreshMargin) -> Result<String, HarnessFailure> {
        renewing.lock()
        ended = false
        let result = token(margin: margin, retried: false)
        let notify = ended
        renewing.unlock()
        if notify {
            onSignInEnded?()
        }
        return result
    }

    static func errorCode(_ object: [String: Any]) -> String {
        if let code = object["error"] as? String {
            return code
        }
        if let code = (object["error"] as? [String: Any])?["code"] as? String {
            return code
        }
        return object["code"] as? String ?? ""
    }

    private func token(margin: TimeInterval, retried: Bool) -> Result<String, HarnessFailure> {
        lock.lock()
        let loaded = store.load()
        let failedAt = renewalFailedAt
        let closed = self.closed
        lock.unlock()
        guard var credentials = loaded, credentials.isSignedIn, let refreshToken = credentials.refreshToken else {
            return .failure(HarnessFailure(CoreL10n.message("chatGPTAccount.not.signed.in.to.chatgpt.sign.in.with"))) //TODOLANG
        }
        guard credentials.canUsePlan else {
            return .failure(HarnessFailure(CoreL10n.message("chatGPTAccount.chatgpt.plan.usage.isn.t.enabled.for.this"))) //TODOLANG
        }
        if let token = credentials.accessToken, let expires = credentials.expiresAt {
            let left = expires.timeIntervalSince(now())
            if left > margin {
                return .success(token)
            }
            if left > 0, let failedAt, now().timeIntervalSince(failedAt) < ChatGPTAccount.renewalBackoff {
                return .success(token)
            }
        }
        if let failedAt, now().timeIntervalSince(failedAt) < ChatGPTAccount.renewalBackoff {
            return .failure(HarnessFailure(CoreL10n.message("chatGPTAccount.renewing.the.chatgpt.sign.in.failed.a.moment"), retryable: true)) //TODOLANG
        }
        if closed {
            if let token = credentials.accessToken, let expires = credentials.expiresAt, expires > now() {
                return .success(token)
            }
            return .failure(HarnessFailure(CoreL10n.message("chatGPTAccount.dictator.is.quitting.so.the.chatgpt.sign.in"), retryable: true)) //TODOLANG
        }
        let response = fetch(ChatGPTAccount.formRequest(ChatGPTAccount.tokenURL, [
            "grant_type": "refresh_token",
            "client_id": credentials.clientId,
            "refresh_token": refreshToken,
            "resource": ChatGPTAccount.resource
        ]))
        guard let response else {
            noteRenewalFailed()
            return .failure(HarnessFailure(CoreL10n.message("chatGPTAccount.couldn.t.reach.chatgpt.to.renew.the.sign"), retryable: true)) //TODOLANG
        }
        let object = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any] ?? [:]
        guard response.status == 200, let access = object["access_token"] as? String else {
            let code = ChatGPTAccount.errorCode(object)
            if ChatGPTAccount.terminalRefreshErrors.contains(code) {
                lock.lock()
                let current = store.fresh()
                if let current, current.canUsePlan, current.refreshToken != refreshToken {
                    lock.unlock()
                    guard !retried else {
                        journal?.log("chatgpt", "the sign-in changed again while a refused one was being checked (\(code))")
                        return .failure(HarnessFailure(CoreL10n.message("chatGPTAccount.the.chatgpt.sign.in.changed.while.it.was"), retryable: true)) //TODOLANG
                    }
                    journal?.log("chatgpt", "the Keychain holds a newer sign-in than the one just refused (\(code)); using it")
                    return token(margin: margin, retried: true)
                }
                if let current, current.refreshToken == refreshToken {
                    try? store.save(current.signedOut)
                }
                renewalFailedAt = nil
                lock.unlock()
                ended = true
                journal?.log("chatgpt", "the sign-in ended (\(code)); sign in again")
                return .failure(HarnessFailure(CoreL10n.message("chatGPTAccount.the.chatgpt.sign.in.ended.sign.in.again"))) //TODOLANG
            }
            noteRenewalFailed()
            journal?.log("chatgpt", "renewing the sign-in failed: HTTP \(response.status) \(code)")
            return .failure(HarnessFailure(CoreL10n.message("chatGPTAccount.chatgpt.couldn.t.renew.the.sign.in.right", response.status), retryable: true)) //TODOLANG
        }
        credentials.accessToken = access
        if let rotated = object["refresh_token"] as? String, !rotated.isEmpty {
            credentials.refreshToken = rotated
        }
        credentials.expiresAt = now().addingTimeInterval(TimeInterval((object["expires_in"] as? NSNumber)?.intValue ?? 3600))
        if let scope = object["scope"] as? String {
            credentials.scopes = scope.split(separator: " ").map(String.init)
        }
        lock.lock()
        defer { lock.unlock() }
        renewalFailedAt = nil
        guard let current = store.load(), current.isSignedIn, current.refreshToken == refreshToken else {
            journal?.log("chatgpt", "the sign-in changed while it was being renewed; kept the newer one")
            guard let current = store.load(), current.isSignedIn, let token = current.accessToken else {
                return .failure(HarnessFailure(CoreL10n.message("chatGPTAccount.not.signed.in.to.chatgpt.sign.in.with"))) //TODOLANG
            }
            return .success(token)
        }
        do {
            try store.save(credentials)
        } catch {
            journal?.log("chatgpt", "couldn't save the renewed sign-in: \(error)")
        }
        return .success(access)
    }

    private func noteRenewalFailed() {
        lock.lock()
        renewalFailedAt = now()
        lock.unlock()
    }

    public func signOut() {
        lock.lock()
        defer { lock.unlock() }
        if let credentials = store.load() {
            try? store.save(credentials.signedOut)
        }
        journal?.log("chatgpt", "signed out")
    }

    public struct Authorization {
        public let url: URL
        public let state: String
        public let nonce: String
        public let verifier: String
        public let redirectURI: String
        public let credentials: ChatGPTCredentials
    }

    public func beginSignIn(redirectURI: String) -> Authorization {
        lock.lock()
        var credentials = store.load() ?? ChatGPTCredentials()
        if credentials.hostId.isEmpty {
            credentials.hostId = ChatGPTCredentials.newHostId()
        }
        lock.unlock()
        let state = ChatGPTAccount.randomToken()
        let nonce = ChatGPTAccount.randomToken()
        let verifier = ChatGPTAccount.randomToken(bytes: 48)
        let challenge = ChatGPTAccount.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        var items = [
            URLQueryItem(name: "client_id", value: credentials.clientId.isEmpty ? ChatGPTAccount.registrationClient : credentials.clientId),
            URLQueryItem(name: "ext_agent_host_id", value: credentials.hostId),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "scope", value: ChatGPTAccount.scope),
            URLQueryItem(name: "resource", value: ChatGPTAccount.resource),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "nonce", value: nonce),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]
        if credentials.clientId.isEmpty {
            items.insert(URLQueryItem(name: "agent_name_hint", value: ChatGPTAccount.appName), at: 1)
        } else if let email = credentials.email {
            items.append(URLQueryItem(name: "login_hint", value: email))
        }
        var components = URLComponents(string: ChatGPTAccount.authorizeURL)!
        components.queryItems = items
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return Authorization(url: components.url!, state: state, nonce: nonce, verifier: verifier, redirectURI: redirectURI, credentials: credentials)
    }

    public func completeSignIn(_ authorization: Authorization, callback query: [String: String]) -> Result<ChatGPTCredentials, HarnessFailure> {
        guard query["state"] == authorization.state else {
            return .failure(HarnessFailure(CoreL10n.message("chatGPTAccount.the.sign.in.answer.didn.t.match.this"))) //TODOLANG
        }
        if let error = query["error"] {
            return .failure(HarnessFailure(error == "access_denied" ? CoreL10n.tr("chatGPTAccount.the.chatgpt.sign.in.was.cancelled") : CoreL10n.tr("chatGPTAccount.chatgpt.sign.in.failed", CoreL10n.argument(query["error_description"] ?? error)))) //TODOLANG
        }
        guard let code = query["code"], !code.isEmpty else {
            return .failure(HarnessFailure(CoreL10n.message("chatGPTAccount.chatgpt.didn.t.return.a.sign.in.code"))) //TODOLANG
        }
        var credentials = authorization.credentials
        if let issued = query["client_id"], !issued.isEmpty {
            guard credentials.clientId.isEmpty || credentials.clientId == issued else {
                return .failure(HarnessFailure(CoreL10n.message("chatGPTAccount.chatgpt.answered.for.a.different.app.registration.try"))) //TODOLANG
            }
            credentials.clientId = issued
        }
        guard !credentials.clientId.isEmpty else {
            return .failure(HarnessFailure(CoreL10n.message("chatGPTAccount.chatgpt.didn.t.register.dictator.try.again"))) //TODOLANG
        }
        guard let response = fetch(ChatGPTAccount.formRequest(ChatGPTAccount.tokenURL, [
            "grant_type": "authorization_code",
            "client_id": credentials.clientId,
            "code": code,
            "code_verifier": authorization.verifier,
            "redirect_uri": authorization.redirectURI,
            "resource": ChatGPTAccount.resource
        ])) else {
            return .failure(HarnessFailure(CoreL10n.message("chatGPTAccount.couldn.t.reach.chatgpt.check.the.internet.connection"))) //TODOLANG
        }
        let object = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any] ?? [:]
        guard response.status == 200, let access = object["access_token"] as? String, let refresh = object["refresh_token"] as? String, let idToken = object["id_token"] as? String else {
            let code = ChatGPTAccount.errorCode(object)
            return .failure(HarnessFailure(CoreL10n.message("chatGPTAccount.chatgpt.didn.t.finish.the.sign.in.try", code.isEmpty ? "HTTP \(response.status)" : code))) //TODOLANG
        }
        let claims: [String: Any]
        switch verifyIdToken(idToken, clientId: credentials.clientId, nonce: authorization.nonce) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            claims = value
        }
        let subject = claims["sub"] as? String
        if let previous = credentials.subject, let subject, previous != subject, credentials.isSignedIn {
            journal?.log("chatgpt", "signed in with a different ChatGPT account")
        }
        let scopes = (object["scope"] as? String ?? "").split(separator: " ").map(String.init)
        credentials.subject = subject
        credentials.email = claims["email"] as? String ?? credentials.email
        credentials.idToken = idToken
        credentials.accessToken = access
        credentials.refreshToken = refresh
        credentials.expiresAt = now().addingTimeInterval(TimeInterval((object["expires_in"] as? NSNumber)?.intValue ?? 3600))
        credentials.scopes = scopes
        lock.lock()
        defer { lock.unlock() }
        do {
            try store.save(credentials)
        } catch {
            return .failure(HarnessFailure(CoreL10n.message("chatGPTAccount.couldn.t.save.the.sign.in.in.the", error))) //TODOLANG
        }
        journal?.log("chatgpt", scopes.contains(ChatGPTAccount.planScope) ? "signed in; plan usage allowed" : "signed in without plan usage")
        return .success(credentials)
    }

    public func verifyIdToken(_ token: String, clientId: String, nonce: String) -> Result<[String: Any], HarnessFailure> {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let headerData = ChatGPTAccount.base64URLDecode(parts[0]), let payloadData = ChatGPTAccount.base64URLDecode(parts[1]), let signature = ChatGPTAccount.base64URLDecode(parts[2]),
              let header = (try? JSONSerialization.jsonObject(with: headerData)) as? [String: Any], let claims = (try? JSONSerialization.jsonObject(with: payloadData)) as? [String: Any] else {
            return .failure(HarnessFailure(CoreL10n.message("chatGPTAccount.chatgpt.returned.an.unreadable.identity.token"))) //TODOLANG
        }
        guard header["alg"] as? String == "RS256" else {
            return .failure(HarnessFailure(CoreL10n.message("chatGPTAccount.chatgpt.s.identity.token.uses.an.unexpected.signature"))) //TODOLANG
        }
        guard let jwks = fetch(URLRequest(url: URL(string: ChatGPTAccount.jwksURL)!, timeoutInterval: 15)), jwks.status == 200,
              let keys = ((try? JSONSerialization.jsonObject(with: jwks.body)) as? [String: Any])?["keys"] as? [[String: Any]] else {
            return .failure(HarnessFailure(CoreL10n.message("chatGPTAccount.couldn.t.check.chatgpt.s.identity.token.try"))) //TODOLANG
        }
        let kid = header["kid"] as? String
        let candidates = keys.filter { $0["kty"] as? String == "RSA" && (kid == nil || $0["kid"] as? String == kid) }
        let signed = Data((parts[0] + "." + parts[1]).utf8)
        guard candidates.contains(where: { ChatGPTAccount.verifyRS256(signed, signature: signature, jwk: $0) }) else {
            return .failure(HarnessFailure(CoreL10n.message("chatGPTAccount.chatgpt.s.identity.token.signature.didn.t.check"))) //TODOLANG
        }
        let audience = claims["aud"] as? String
        let audiences = claims["aud"] as? [String] ?? audience.map { [$0] } ?? []
        guard claims["iss"] as? String == ChatGPTAccount.issuer else {
            return .failure(HarnessFailure(CoreL10n.message("chatGPTAccount.the.identity.token.isn.t.from.chatgpt"))) //TODOLANG
        }
        guard audiences.contains(clientId) else {
            return .failure(HarnessFailure(CoreL10n.message("chatGPTAccount.the.identity.token.was.issued.to.another.app"))) //TODOLANG
        }
        guard claims["nonce"] as? String == nonce else {
            return .failure(HarnessFailure(CoreL10n.message("chatGPTAccount.the.identity.token.doesn.t.belong.to.this"))) //TODOLANG
        }
        if let exp = (claims["exp"] as? NSNumber)?.doubleValue, exp < now().timeIntervalSince1970 - 60 {
            return .failure(HarnessFailure(CoreL10n.message("chatGPTAccount.the.identity.token.already.expired.check.the.mac"))) //TODOLANG
        }
        return .success(claims)
    }

    static func verifyRS256(_ message: Data, signature: Data, jwk: [String: Any]) -> Bool {
        guard let n = (jwk["n"] as? String).flatMap(base64URLDecode), let e = (jwk["e"] as? String).flatMap(base64URLDecode) else {
            return false
        }
        let attributes: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA, kSecAttrKeyClass as String: kSecAttrKeyClassPublic]
        guard let key = SecKeyCreateWithData(rsaPublicKeyDER(modulus: n, exponent: e) as CFData, attributes as CFDictionary, nil) else {
            return false
        }
        return SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256, message as CFData, signature as CFData, nil)
    }

    static func rsaPublicKeyDER(modulus: Data, exponent: Data) -> Data {
        func length(_ count: Int) -> Data {
            if count < 0x80 {
                return Data([UInt8(count)])
            }
            var bytes: [UInt8] = []
            var value = count
            while value > 0 {
                bytes.insert(UInt8(value & 0xff), at: 0)
                value >>= 8
            }
            return Data([0x80 | UInt8(bytes.count)] + bytes)
        }
        func integer(_ raw: Data) -> Data {
            var bytes = Data(raw.drop(while: { $0 == 0 }))
            if bytes.isEmpty || bytes.first! & 0x80 != 0 {
                bytes.insert(0, at: 0)
            }
            return Data([0x02]) + length(bytes.count) + bytes
        }
        let body = integer(modulus) + integer(exponent)
        return Data([0x30]) + length(body.count) + body
    }

    static func formRequest(_ url: String, _ fields: [String: String]) -> URLRequest {
        var request = URLRequest(url: URL(string: url)!, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        request.httpBody = Data(fields.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }.joined(separator: "&").utf8)
        return request
    }

    static func randomToken(bytes: Int = 32) -> String {
        var data = Data(count: bytes)
        _ = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, bytes, $0.baseAddress!) }
        return base64URL(data)
    }

    static func base64URL(_ data: Data) -> String {
        return data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func base64URLDecode(_ text: String) -> Data? {
        var value = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while value.count % 4 != 0 {
            value += "="
        }
        return Data(base64Encoded: value)
    }
}
