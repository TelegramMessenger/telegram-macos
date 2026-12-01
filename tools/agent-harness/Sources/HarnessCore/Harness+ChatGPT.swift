import Foundation

extension Harness {
    static func open(_ url: URL) {
        guard url.scheme == "https" else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = [url.absoluteString]
        try? process.run()
    }

    public func modelEfforts(provider: String, model: String) -> ModelEfforts? {
        if modelEffortStore.needsFetch(provider: provider, model: model) {
            modelEffortStore.markFetching(provider: provider)
            DispatchQueue.global(qos: .utility).async { [weak self] in
                guard let self, case let .success(ids) = self.availableModels() else {
                    return
                }
                self.journal.log("llm", "\(ids.count) models listed; reasoning levels for \(model): \(self.modelEffortStore.efforts(provider: provider, model: model).map { $0.ids.joined(separator: ", ") } ?? "unknown")")
            }
        }
        return modelEffortStore.efforts(provider: provider, model: model)
    }

    public func chatGPTModels() -> Result<[String], HarnessFailure> {
        return chatGPT.accessToken().flatMap { token in
            keyValidator.modelsAndEfforts(baseURL: ChatGPTAccount.resource, provider: LLMProviders.provider(id: "chatgpt")!, key: token)
        }.map { listed in
            modelEffortStore.store(listed.efforts, provider: "chatgpt")
            return listed.ids
        }
    }

    public func connectChatGPT(model requested: String? = nil, pairing: Bool = false) -> (Int, [String: Any]) {
        if !chatGPT.isSignedIn {
            journal.log("chatgpt", "opening the ChatGPT sign-in in the browser")
            if case let .failure(error) = chatGPTSignIn.run() {
                journal.log("chatgpt", error.message)
                return (400, ["error": error.message])
            }
            guard chatGPT.isSignedIn else {
                return (400, ["error": "ChatGPT signed you in, but plan usage wasn't allowed. Sign in again and allow it, or use an API key."]) //TODOLANG
            }
        }
        let provider = LLMProviders.provider(id: "chatgpt")!
        let model: String
        switch chatGPTModels() {
        case let .failure(error):
            return (502, ["error": error.message])
        case let .success(ids):
            let remembered = ((try? loadConfig()) ?? .default).providerModels[provider.id].flatMap { ids.contains($0) ? $0 : nil }
            if let requested = requested?.trimmingCharacters(in: .whitespacesAndNewlines), !requested.isEmpty {
                model = requested
            } else if let remembered {
                model = remembered
            } else if ids.isEmpty {
                return (400, ["error": "This ChatGPT account has no models it can use here."]) //TODOLANG
            } else {
                model = provider.pickModel(from: ids)
            }
        }
        do {
            let config = try changeConfig { config in
                config.use(provider, model: model)
                if pairing {
                    config.markPaired(seal: pairingSealValue)
                }
                return config
            }
            journal.log("pairing", "\(provider.title); model \(model)")
            credentialsDidChange()
            return (200, ["ok": true, "paired": isPaired(config), "provider": provider.id, "model": model, "email": chatGPT.credentials?.email ?? ""])
        } catch {
            return (500, ["error": "\(error)"])
        }
    }

    public func signOutChatGPT() -> String {
        chatGPTSignIn.cancel()
        let wasUsing = (try? loadConfig())?.provider == "chatgpt"
        chatGPT.signOut()
        if wasUsing {
            credentialsDidChange()
        }
        return wasUsing ? "Signed out of ChatGPT. Pick another provider or sign in again to keep chatting." : "Signed out of ChatGPT." //TODOLANG
    }

    public var modelSignInEnded: Bool {
        guard (try? loadConfig())?.llmProvider?.signIn == true else {
            return false
        }
        return !chatGPT.isSignedIn
    }

    public func watching(_ account: ChatGPTAccount) -> ChatGPTAccount {
        account.onSignInEnded = { [weak self] in
            self?.notify(self?.onCredentialsChanged)
        }
        return account
    }

    func renewModelSignIn() {
        guard (try? loadConfig())?.llmProvider?.signIn == true else {
            return
        }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            self?.chatGPT.renewIfExpiring()
        }
    }

    public var chatGPTSummary: String {
        guard let credentials = chatGPT.credentials, credentials.isSignedIn else {
            return "Not signed in to ChatGPT." //TODOLANG
        }
        let who = credentials.email.map { " as \($0)" } ?? ""
        let using = (try? loadConfig())?.provider == "chatgpt"
        return "Signed in to ChatGPT\(who)\(credentials.canUsePlan ? "" : " (plan usage not allowed)").\(using ? " The agent uses your ChatGPT plan." : " The agent uses another provider; /login chatgpt switches to it.")" //TODOLANG
    }
}
