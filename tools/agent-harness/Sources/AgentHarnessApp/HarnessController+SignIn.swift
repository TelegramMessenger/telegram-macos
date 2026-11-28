import AppKit
import Foundation
import HarnessCore

@MainActor
extension HarnessController {
    static let signedInAccountsKey = "cliSignedInAccounts"

    func browserSignIn(_ plugin: HarnessIntegration) {
        guard let harness, let spec = CLISignIn.spec(plugin.id), signInSessions[plugin.id] == nil else { return }
        let id = plugin.id
        let session = CLISignInSession(spec: spec, run: { [weak harness] command, timeout in
            harness?.vmRun(command, timeout: timeout, logged: false) ?? .failure(HarnessFailure(L10n.tr("harnessController.SignIn.start.the.agent.first"))) //TODOLANG
        }, install: { [weak harness] in
            harness?.installIntegration(id: id) ?? .failure(HarnessFailure(L10n.tr("harnessController.SignIn.start.the.agent.first"))) //TODOLANG
        }, save: { [weak harness] name, value in
            (try? harness?.vault.set(name, value: value)) != nil
        }, log: { [weak harness] line in
            harness?.journal.log("integrations", line)
        })
        session.onChange = { [weak self] state in
            Task { @MainActor in self?.signInChanged(plugin, state) }
        }
        signInSessions[id] = session
        signInStates[id] = .starting
        session.start()
    }

    func cancelBrowserSignIn(_ id: String) {
        guard let session = signInSessions[id] else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            session.cancel()
        }
    }

    func dismissBrowserSignIn(_ id: String) {
        signInStates[id] = nil
    }

    func disconnectBrowserSignIn(_ plugin: HarnessIntegration) {
        guard let harness, let spec = CLISignIn.spec(plugin.id) else { return }
        let id = plugin.id
        DispatchQueue.global(qos: .userInitiated).async {
            let loggedOut = CLISignInSession.disconnect(spec, run: { harness.vmRun($0, timeout: $1, logged: false) })
            Task { @MainActor in
                if let secret = spec.secret {
                    self.removeSecret(secret)
                }
                switch loggedOut {
                case .success:
                    self.setSignedIn(id, account: nil)
                    self.message = L10n.tr("harnessController.SignIn.is.signed.out", L10n.argument(plugin.localizedName)) //TODOLANG
                case let .failure(error):
                    self.message = L10n.tr("harnessController.SignIn.s.token.was.removed.but.the.agent.s", L10n.argument(plugin.localizedName), L10n.argument(error.localizedMessage)) //TODOLANG
                }
                self.refreshIntegrations()
            }
        }
    }

    func openBrowserSignInPage(_ id: String) {
        if case let .waiting(url, _)? = signInStates[id], let url {
            NSWorkspace.shared.open(url)
        }
    }

    private func signInChanged(_ plugin: HarnessIntegration, _ state: CLISignInSession.State) {
        let previous = signInStates[plugin.id]
        signInStates[plugin.id] = state
        switch state {
        case let .waiting(url, _):
            if case let .waiting(shown, _)? = previous, shown == url {
                break
            }
            if let url {
                NSWorkspace.shared.open(url)
            }
        case let .connected(account):
            signInSessions[plugin.id] = nil
            signInStates[plugin.id] = nil
            setSignedIn(plugin.id, account: account ?? "")
            refreshSecrets()
            refreshIntegrations()
            if installedIntegrations[plugin.id] == nil && !installingIntegrations.contains(plugin.id) {
                installIntegration(plugin)
            }
            message = L10n.tr("harnessController.SignIn.is.signed.in.the.agent.can.use.it", L10n.argument(plugin.localizedName), L10n.argument(account.map { L10n.tr("common.account.as", $0) } ?? "")) //TODOLANG
        case .failed:
            signInSessions[plugin.id] = nil
        case .cancelled:
            signInSessions[plugin.id] = nil
            signInStates[plugin.id] = nil
        case .installing, .starting, .finishing:
            break
        }
    }

    private func setSignedIn(_ id: String, account: String?) {
        signedInAccounts[id] = account
        UserDefaults.standard.set(signedInAccounts, forKey: HarnessController.signedInAccountsKey)
    }
}
