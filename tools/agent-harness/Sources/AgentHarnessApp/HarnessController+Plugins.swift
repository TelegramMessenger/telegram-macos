import Foundation
import HarnessCore

@MainActor
extension HarnessController {
    func refreshIntegrations() {
        guard let store = harness?.integrations else { return }
        integrations = store.all
        installedIntegrations = Dictionary(uniqueKeysWithValues: store.all.compactMap { plugin in store.installedAt(plugin.id).map { (plugin.id, $0) } })
    }

    func installIntegration(_ plugin: HarnessIntegration) {
        guard let harness, !installingIntegrations.contains(plugin.id) else { return }
        installingIntegrations.insert(plugin.id)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = harness.installIntegration(id: plugin.id)
            Task { @MainActor in
                self.installingIntegrations.remove(plugin.id)
                self.refreshIntegrations()
                switch result {
                case .success:
                    self.message = L10n.tr("harnessController.Plugins.is.installed.the.agent.can.use.it.now", L10n.argument(plugin.localizedName))
                case let .failure(error):
                    self.message = "\(plugin.localizedName): \(error.localizedMessage)"
                }
            }
        }
    }

    func removeIntegration(_ id: String) {
        harness?.integrations.remove(id)
        refreshIntegrations()
    }

    func refreshMCP() {
        guard let store = harness?.macMCP else { return }
        mcpServers = store.all
        mcpPresets = store.availablePresets
        mcpTools = Dictionary(uniqueKeysWithValues: store.all.compactMap { server in store.cachedTools(server.id).map { (server.id, $0) } })
        mcpSignedIn = Set(store.all.filter { $0.isRemote && store.isSignedIn($0.id) }.map(\.id))
        mcpSigningIn = Set(store.all.filter { store.isSigningIn($0.id) }.map(\.id))
        claudeCodeSettings = store.claudeCode.settings
        claudeCodeJobs = store.claudeCode.running.map { ($0.id, $0.folder, $0.steps.count, $0.steps.last) }
    }

    func connectApp(_ server: MacMCPServer) {
        guard let store = harness?.macMCP, !mcpLoading.contains(server.id) else { return }
        var server = server
        if let existing = store.find(server.id) {
            server.rules = existing.rules
        }
        server.enabled = true
        if case let .failure(error) = store.save(server) {
            message = error.localizedMessage
            return
        }
        mcpLoading.insert(server.id)
        mcpErrors[server.id] = nil
        refreshMCP()
        DispatchQueue.global(qos: .userInitiated).async {
            let result = store.connect(server.id)
            Task { @MainActor in
                self.mcpLoading.remove(server.id)
                switch result {
                case let .success(tools):
                    self.message = L10n.tr("harnessController.Plugins.is.connected.with.tools.just.ask.the.agent", L10n.argument(server.localizedName), L10n.argument(tools.count))
                case let .failure(error):
                    self.mcpErrors[server.id] = store.find(server.id)?.enabled == true ? error.localizedMessage : nil
                }
                self.refreshMCP()
            }
        }
    }

    func cancelSignIn(_ id: String) {
        harness?.macMCP.cancelSignIn(id)
    }

    func signOutApp(_ id: String) {
        harness?.macMCP.signOut(id)
        refreshMCP()
    }

    func setAllRules(_ id: String, rule: String) {
        guard var server = mcpServers.first(where: { $0.id == id }), let tools = mcpTools[id] else { return }
        for tool in tools {
            server.rules[tool.name] = rule == "readonly" ? (tool.readOnly ? "allow" : "confirm") : rule
        }
        saveMCP(server)
    }

    func setAgentCursor(_ on: Bool, server: MacMCPServer) {
        var updated = server
        updated.env[MacControl.cursorEnvironment] = on ? "1" : "0"
        saveMCP(updated, load: updated.enabled)
    }

    func saveMCP(_ server: MacMCPServer, load: Bool = false) {
        guard let store = harness?.macMCP else { return }
        switch store.save(server) {
        case .success:
            refreshMCP()
            if load {
                loadMCPTools(server.id)
            }
        case let .failure(error):
            message = error.localizedMessage
        }
    }

    func removeMCP(_ id: String) {
        harness?.macMCP.remove(id)
        mcpErrors[id] = nil
        refreshMCP()
    }

    func setMCPRule(_ id: String, tool: String, rule: String) {
        guard var server = mcpServers.first(where: { $0.id == id }) else { return }
        server.rules[tool] = rule
        saveMCP(server)
    }

    func loadMCPTools(_ id: String) {
        guard let store = harness?.macMCP, !mcpLoading.contains(id) else { return }
        mcpLoading.insert(id)
        mcpErrors[id] = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let result = store.tools(id)
            Task { @MainActor in
                self.mcpLoading.remove(id)
                switch result {
                case .success:
                    self.mcpErrors[id] = nil
                case let .failure(error):
                    self.mcpErrors[id] = store.find(id)?.enabled == true ? error.localizedMessage : nil
                }
                self.refreshMCP()
            }
        }
    }
}
