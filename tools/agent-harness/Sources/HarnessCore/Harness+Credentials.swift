import Foundation
import Security

extension Harness {
    public func pair(_ object: [String: Any]) -> (Int, [String: Any]) {
        guard object["accept"] as? Bool ?? true else {
            pairingRequested = false
            pairingDeclined = true
            notePairingDeclined()
            journal.log("pairing", "declined in Telegram")
            notify(onPairingChanged)
            return (200, ["ok": true, "paired": false])
        }
        guard pairingRequested else {
            journal.log("pairing", "refused: an accept arrived while Dictator wasn't asking to connect")
            return (409, ["error": "Dictator isn't asking to connect. Press Connect in Dictator first, then allow it here."])
        }
        guard pairingSeal() != nil else {
            journal.log("pairing", "refused: the Keychain can't be used yet")
            return (503, ["error": "Dictator can't use its Keychain right now. Unlock the Mac, then allow the connection again."])
        }
        if object["provider"] == nil {
            return acceptPairing()
        }
        let (status, body) = applyCredentials(object, pairing: true)
        if status == 200 {
            pairingRequested = false
            pairingDeclined = false
            pairingRenewal = false
            notePairingAccepted()
            journal.log("pairing", "connected to Telegram")
            notify(onPairingChanged)
        }
        return (status, body)
    }

    private func acceptPairing() -> (Int, [String: Any]) {
        let config: HarnessConfig
        do {
            config = try changeConfig { config in
                config.markPaired(seal: pairingSealValue)
                return config
            }
        } catch {
            return (500, ["error": "\(error)"])
        }
        pairingRequested = false
        pairingDeclined = false
        pairingRenewal = false
        notePairingAccepted()
        journal.log("pairing", "connected to Telegram")
        notify(onPairingChanged)
        if hasModelKey {
            credentialsDidChange()
        } else if let show = onShowWindow {
            DispatchQueue.main.async {
                show("model")
            }
        }
        return (200, ["ok": true, "paired": true, "provider": config.provider, "model": config.model])
    }

    var pairingSealValue: String {
        guard case let .key(key) = pairingKeys.read() else {
            return ""
        }
        return PairingSeal.seal(key: key)
    }

    public func updateCredentials(_ object: [String: Any]) -> (Int, [String: Any]) {
        return applyCredentials(object, pairing: false)
    }

    private func applyCredentials(_ object: [String: Any], pairing: Bool) -> (Int, [String: Any]) {
        if let providerId = object["provider"] as? String, LLMProviders.isCustomId(providerId) || providerId == LLMProviders.omniRouteId {
            return applyCustom(object, id: providerId, pairing: pairing)
        }
        guard let providerId = object["provider"] as? String, let provider = LLMProviders.provider(id: providerId) else {
            return (400, ["error": "Choose a provider: \(LLMProviders.all.map(\.title).joined(separator: ", "))."])
        }
        var config = (try? loadConfig()) ?? .default
        if provider.signIn {
            return connectChatGPT(model: object["model"] as? String, pairing: pairing)
        }
        if provider.isLocal {
            let typed = (object["baseURL"] as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
            var address = typed ?? provider.baseURL
            var validation = keyValidator.validateLocal(provider: provider, baseURL: address)
            if typed == nil, case .unreachable = validation {
                for other in LocalModelHealth.alternates(provider: provider, baseURL: address) {
                    let next = keyValidator.validateLocal(provider: provider, baseURL: other)
                    if case .unreachable = next {
                        continue
                    }
                    journal.log("pairing", "\(provider.title) isn't at \(address) but answers at \(other); using that")
                    address = other
                    validation = next
                    break
                }
            }
            switch validation {
            case let .rejected(message):
                return (400, ["error": message])
            case let .unreachable(message):
                return (502, ["error": message])
            case let .valid(model):
                let chosen = (object["model"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? model
                do {
                    config = try changeConfig { config in
                        config.use(provider, model: chosen, baseURL: address)
                        if pairing {
                            config.markPaired(seal: pairingSealValue)
                        }
                        return config
                    }
                } catch {
                    return (500, ["error": "\(error)"])
                }
                journal.log("pairing", "\(provider.title) at \(address); model \(chosen)")
                credentialsDidChange()
                return (200, ["ok": true, "paired": isPaired(config), "provider": provider.id, "model": chosen])
            }
        }
        let key = (object["apiKey"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty, config.provider != provider.id, let stored = providerKey(provider.id) {
            switch keyValidator.validate(provider: provider, key: stored) {
            case let .rejected(message):
                journal.log("pairing", "stored \(provider.title) key rejected")
                return (400, ["error": "\(message) Paste a new key for \(provider.title)."])
            case let .unreachable(message):
                return (502, ["error": message])
            case let .valid(model):
                let chosen = (object["model"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? config.providerModels[provider.id] ?? model
                do {
                    config = try changeConfig { config in
                        config.use(provider, model: chosen)
                        if pairing {
                            config.markPaired(seal: pairingSealValue)
                        }
                        return config
                    }
                } catch {
                    return (500, ["error": "\(error)"])
                }
                journal.log("pairing", "switched to the stored \(provider.title) key; model \(chosen)")
                credentialsDidChange()
                return (200, ["ok": true, "paired": isPaired(config), "provider": provider.id, "model": chosen])
            }
        }
        if key.isEmpty {
            guard config.provider == provider.id, hasModelKey else {
                return (400, ["error": "Paste an API key for \(provider.title)."])
            }
            if pairing {
                do {
                    config = try changeConfig { config in
                        config.markPaired(seal: pairingSealValue)
                        return config
                    }
                } catch {
                    return (500, ["error": "\(error)"])
                }
                journal.log("pairing", "\(provider.title) key already stored; using it")
                credentialsDidChange()
            }
            return (200, ["ok": true, "paired": isPaired(config), "provider": provider.id, "model": config.model])
        }
        switch keyValidator.validate(provider: provider, key: key) {
        case let .rejected(message):
            journal.log("pairing", "\(provider.title) key rejected")
            return (400, ["error": message])
        case let .unreachable(message):
            return (502, ["error": message])
        case let .valid(model):
            do {
                try secrets.set(account: Harness.keyAccount(provider.id), value: key)
                config = try changeConfig { config in
                    config.use(provider, model: model)
                    if pairing {
                        config.markPaired(seal: pairingSealValue)
                    }
                    return config
                }
            } catch {
                return (500, ["error": "\(error)"])
            }
            journal.log("pairing", "\(provider.title) key stored; model \(model)")
            credentialsDidChange()
            return (200, ["ok": true, "paired": isPaired(config), "provider": provider.id, "model": model])
        }
    }

    private func applyCustom(_ object: [String: Any], id: String, pairing: Bool) -> (Int, [String: Any]) {
        var config = (try? loadConfig()) ?? .default
        let preset = id == LLMProviders.omniRouteId ? LLMProviders.omniRouteTemplate : nil
        let existing = preset == nil ? config.customEndpoint(id) : nil
        if id != LLMProviders.customId, preset == nil, existing == nil {
            return (400, ["error": "This custom endpoint was removed. Add it again."]) //TODOLANG
        }
        func text(_ name: String) -> String? {
            return (object[name] as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        guard let baseURL = LLMProviders.customAddress(text("baseURL") ?? existing?.baseURL ?? preset?.baseURL ?? "") else {
            return (400, ["error": "Enter the endpoint's address, like https://api.example.com/v1. Plain http works only on this Mac or your local network."]) //TODOLANG
        }
        let typedKey = text("apiKey")
        let key = typedKey ?? existing.flatMap { $0.hasKey ? providerKey($0.id) : nil }
        let requested = text("model") ?? existing.flatMap { config.providerModels[$0.id] ?? $0.model } ?? ""
        switch keyValidator.validateCustom(baseURL: baseURL, model: requested, key: key) {
        case let .rejected(message):
            journal.log("pairing", "custom endpoint \(baseURL) rejected: \(message)")
            return (400, ["error": message])
        case let .unreachable(message):
            return (502, ["error": message])
        case let .valid(model):
            let name = text("name") ?? existing?.name ?? (preset != nil ? LLMProviders.omniRouteName : nil) ?? URL(string: baseURL)?.host ?? "Custom" //TODOLANG
            let endpointId: String
            do {
                endpointId = try changeConfig { config in
                    if let existing {
                        guard config.customEndpoint(existing.id) != nil else {
                            throw HarnessFailure("This custom endpoint was removed. Add it again.") //TODOLANG
                        }
                        return existing.id
                    }
                    let id = config.nextCustomId
                    config.store(CustomLLMEndpoint(id: id, name: name, baseURL: baseURL, model: model, hasKey: false))
                    return id
                }
            } catch let failure as HarnessFailure {
                return (400, ["error": failure.message])
            } catch {
                return (500, ["error": "\(error)"])
            }
            do {
                if let typedKey {
                    try secrets.set(account: Harness.keyAccount(endpointId), value: typedKey)
                } else if key == nil {
                    try? secrets.remove(account: Harness.keyAccount(endpointId))
                }
            } catch {
                if existing == nil {
                    try? changeConfig { $0.customProviders.removeAll { $0.id == endpointId } }
                }
                return (500, ["error": "\(error)"])
            }
            let endpoint = CustomLLMEndpoint(id: endpointId, name: name, baseURL: baseURL, model: model, hasKey: key != nil)
            do {
                config = try changeConfig { config in
                    guard config.customEndpoint(endpointId) != nil else {
                        throw HarnessFailure("This custom endpoint was removed. Add it again.") //TODOLANG
                    }
                    config.store(endpoint)
                    config.use(LLMProviders.custom(endpoint), model: model, baseURL: baseURL)
                    if pairing {
                        config.markPaired(seal: pairingSealValue)
                    }
                    return config
                }
            } catch let failure as HarnessFailure {
                return (400, ["error": failure.message])
            } catch {
                return (500, ["error": "\(error)"])
            }
            journal.log("pairing", "custom endpoint \(name) at \(baseURL); model \(model)\(key == nil ? ", no key" : "")")
            credentialsDidChange()
            return (200, ["ok": true, "paired": isPaired(config), "provider": endpoint.id, "model": model])
        }
    }

    func modelKey(_ config: HarnessConfig) -> String? {
        guard let provider = config.llmProvider else {
            return nil
        }
        if provider.isLocal {
            return LLMProvider.localKey
        }
        if provider.isCustom, config.customEndpoint(provider.id)?.hasKey == false {
            return LLMProvider.localKey
        }
        return providerKey(provider.id)
    }

    public func availableModels() -> Result<[String], HarnessFailure> {
        guard let config = try? loadConfig(), let provider = config.llmProvider else {
            return .failure(HarnessFailure("Choose a provider first."))
        }
        if provider.signIn {
            return chatGPTModels()
        }
        guard let key = modelKey(config) else {
            return .failure(HarnessFailure("Add a key for \(provider.title) first."))
        }
        return keyValidator.modelsAndEfforts(baseURL: config.llmBaseURL, provider: provider, key: key).map { listed in
            modelEffortStore.store(listed.efforts, provider: provider.id)
            return listed.ids.sorted()
        }
    }

    public func setModel(_ model: String) throws {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw HarnessError.invalidArgument("choose a model")
        }
        try changeConfig { config in
            config.model = trimmed
            config.providerModels[config.provider] = trimmed
            config.allowedModels = []
        }
        journal.log("config", "model \(trimmed)")
    }

    public func setModel(_ model: String?, effort: String?, expectedProvider: String? = nil) -> Result<(model: String, effort: String), HarnessFailure> {
        do {
            let config = try changeConfig { config in
                if let expectedProvider, expectedProvider != config.provider {
                    throw HarnessFailure("Provider changed. Reopen the model menu and try again.")
                }
                if let model {
                    let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else {
                        throw HarnessFailure("choose a model")
                    }
                    if trimmed != config.model, !config.fastModel.isEmpty {
                        journal.log("config", "fast model \(config.fastModel) now follows the new model")
                        config.fastModel = ""
                    }
                    config.model = trimmed
                    config.providerModels[config.provider] = trimmed
                    config.allowedModels = []
                }
                if let effort {
                    try config.set("effort", effort.isEmpty ? "default" : effort)
                }
                return config
            }
            stateLock.lock()
            let proxy = currentProxy
            stateLock.unlock()
            proxy?.updateModel(config.model, effort: config.effort, lanes: LLMPolicy.lanes(config))
            journal.log("config", "model \(config.model), effort \(config.effort.isEmpty ? "default" : config.effort)")
            return .success((config.model, config.effort))
        } catch {
            return .failure(HarnessFailure(error))
        }
    }

    static func guessProvider(key: String) -> String? {
        if key.hasPrefix("sk-or-") { return "openrouter" }
        if key.hasPrefix("sk-ant-") { return "anthropic" }
        if key.hasPrefix("xai-") { return "xai" }
        if key.hasPrefix("sk-") { return "openai" }
        return nil
    }

    static func keyAccount(_ provider: String) -> String {
        return "llm-\(provider)"
    }

    public func providerKey(_ provider: String) -> String? {
        if let key = (try? secrets.get(account: Harness.keyAccount(provider))) ?? nil, !key.isEmpty {
            return key
        }
        guard let legacy = (try? secrets.get(.llm)) ?? nil, !legacy.isEmpty, ((try? loadConfig())?.provider == provider && Harness.guessProvider(key: legacy) == nil) || Harness.guessProvider(key: legacy) == provider else {
            return nil
        }
        try? secrets.set(account: Harness.keyAccount(provider), value: legacy)
        return legacy
    }

    public struct ModelAccount: Equatable {
        public let provider: LLMProvider
        public let connected: Bool
        public let active: Bool
        public let model: String?
        public let detail: String?

        public init(provider: LLMProvider, connected: Bool, active: Bool, model: String?, detail: String?) {
            self.provider = provider
            self.connected = connected
            self.active = active
            self.model = model
            self.detail = detail
        }
    }

    public func modelAccounts() -> [ModelAccount] {
        let config = (try? loadConfig()) ?? .default
        let chatGPTAccount = chatGPT.credentials
        return LLMProviders.all.map { provider in
            let active = config.provider == provider.id
            let connected: Bool
            var detail: String?
            if provider.signIn {
                connected = chatGPT.isSignedIn
                detail = chatGPTAccount?.email
            } else if provider.isLocal {
                connected = active || config.providerModels[provider.id] != nil
                detail = active ? config.llmBaseURL : nil
            } else {
                connected = providerKey(provider.id) != nil
            }
            return ModelAccount(provider: provider, connected: connected, active: active, model: active ? config.model : config.providerModels[provider.id], detail: detail)
        } + config.customProviders.map { endpoint in
            let active = config.provider == endpoint.id
            return ModelAccount(provider: LLMProviders.custom(endpoint), connected: true, active: active, model: active ? config.model : endpoint.model, detail: endpoint.baseURL)
        } + [LLMProviders.omniRouteTemplate, LLMProviders.customTemplate].map { ModelAccount(provider: $0, connected: false, active: false, model: nil, detail: nil) }
    }

    public func removeModelAccount(_ id: String) -> Result<Void, HarnessFailure> {
        let config = (try? loadConfig()) ?? .default
        let name: String
        if let endpoint = config.customEndpoint(id) {
            name = endpoint.name
        } else if let provider = LLMProviders.provider(id: id) {
            name = provider.title
        } else {
            return .failure(HarnessFailure("unknown provider \(id)"))
        }
        do {
            try changeConfig { config in
                guard config.provider != id else {
                    throw HarnessFailure("\(name) is in use. Switch to another account first.") //TODOLANG
                }
                config.customProviders.removeAll { $0.id == id }
                config.providerModels[id] = nil
            }
        } catch let failure as HarnessFailure {
            return .failure(failure)
        } catch {
            return .failure(HarnessFailure(error))
        }
        if LLMProviders.provider(id: id)?.signIn == true {
            _ = signOutChatGPT()
        } else {
            try? secrets.remove(account: Harness.keyAccount(id))
        }
        journal.log("pairing", config.customEndpoint(id) != nil ? "custom endpoint \(name) removed" : "\(name) account removed")
        return .success(())
    }
}
