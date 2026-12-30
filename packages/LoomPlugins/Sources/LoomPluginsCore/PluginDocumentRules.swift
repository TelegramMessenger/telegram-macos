import LoomCompilerXPC
import LoomCore
import LoomTelegramAPI

package enum LoomPluginDocumentRules {
    package static func validate(_ doc: Document, manifest: LoomPluginManifest, documentID: String, trust: LoomTrust = .user) throws {
        let uses = manifest.extensions.filter { $0.document == documentID }
        let background = uses.contains { $0.point.background }
        if uses.contains(where: { $0.point == .overlay }) {
            try validate(doc, manifest: manifest, overlay: true, trust: trust)
            guard background || uses.contains(where: { !$0.point.background && $0.point != .overlay }) else { return }
        }
        try validate(doc, manifest: manifest, background: background, trust: trust)
    }

    package static func validate(_ doc: Document, manifest: LoomPluginManifest, background: Bool = false, overlay: Bool = false, trust: LoomTrust = .user) throws {
        let profile: LoomSandboxViews.Profile = background ? .pluginBackground : (overlay ? .overlay : .plugin)
        if let found = LoomSandboxViews.refusal(doc, profile: profile) {
            throw found.overBudget ? LoomPluginError.budget(found.reason) : LoomPluginError.denied(found.reason)
        }
        if overlay, !background { try LoomPluginOverlayProfile.validate(doc) }
        let budget = LoomPluginBudget.engine(manifest.minimumEngineVersion)
        if let overrun = budget.overrun(doc), LoomPluginBudget.doubled.overrun(doc) == nil {
            throw budget.refusal("The document exceeds its complexity budget with \(overrun)", fitsDoubled: true)
        }
        guard budget.overrun(doc) == nil, doc.vectors.isEmpty,
              doc.actions.allSatisfy({ Self.safe($0.ops, background: background) }), LoomRuntimeLimits.fitsValueBudget(doc.state.map(\.initial)) else {
            throw LoomPluginError.budget("Document uses unsupported views, timers or exceeds its complexity budget")
        }
        if trust == .app {
            guard LoomPluginPackage.allowsAppTrust else { throw LoomPluginError.denied("App access is available only in Debug builds") }
            if let diagnostic = LoomPluginLibraries.appDeclarations().violation(doc, trust: .app) { throw LoomPluginError.denied(diagnostic) }
        } else if let diagnostic = LoomPluginLibraries.declarations().violation(doc, trust: .user) {
            throw LoomPluginError.denied(diagnostic)
        }
        let grant = manifest.requestedGrants
        if LoomPluginReview.usesModelAssets(doc), !grant.contains(LoomPluginManifest.modelAssetsPermission) {
            throw LoomPluginError.denied("Declare assets.3d to use Model")
        }
        if LoomPluginReview.usesAudio(doc), !grant.contains(LoomPluginManifest.audioPermission) {
            throw LoomPluginError.denied("Declare audio to play sounds")
        }
        try LoomPluginReview.validateScopes(doc, grants: grant)
        for name in doc.functions {
            if name == "plugin.openURL" && manifest.linkAllowlist.isEmpty {
                throw LoomPluginError.denied("Declare link destinations to call plugin.openURL")
            }
            if let required = LoomPluginReview.fixedPermissions[name], !grant.contains(required) {
                throw LoomPluginError.denied("Declare \(required) to call \(name)")
            }
            if name.hasPrefix("telegram.") && !TelegramReadLibrary.isFunctionAuthorized(name, grants: grant) {
                if let telegram = TelegramReadLibrary.requiredPermission(forFunction: name) {
                    throw LoomPluginError.denied("Declare \(telegram) to call \(name)")
                }
                throw LoomPluginError.denied("Declare a write permission to call \(name)")
            }
            if name.hasPrefix("store.") && !grant.contains("store") { throw LoomPluginError.denied("Declare store to call \(name)") }
            if name.hasPrefix("network.") && manifest.networkAllowlist.isEmpty { throw LoomPluginError.denied("Declare network domains to call \(name)") }
            if name.hasPrefix("socket.") && manifest.socketAllowlist.isEmpty {
                throw LoomPluginError.denied("Declare socket:<host> permissions to call \(name)")
            }
            if name.hasPrefix("socket.") && (background || overlay) {
                throw LoomPluginError.denied("\(name) runs only in pages, tabs, panels, windows and other foreground views")
            }
            if name.hasPrefix("bot.") && (manifest.bot == nil || !grant.contains(LoomPluginManifest.botPermission)) {
                throw LoomPluginError.denied("Declare a bot and the bot.call permission to call \(name)")
            }
            if name == "plugin.pay" && (manifest.bot == nil || !grant.contains(LoomPluginManifest.paymentsPermission)) {
                throw LoomPluginError.denied("Declare a bot and the payments permission to call plugin.pay")
            }
            if (name == "plugin.currentChat" || name == "plugin.openChat"), !grant.contains("chats.read"), !grant.contains("messages.read") {
                throw LoomPluginError.denied("Declare chats.read or messages.read to call \(name)")
            }
            if name == "plugin.openPage" || name == "plugin.openModal" {
                let point: LoomPluginPoint = name == "plugin.openPage" ? .page : .modal
                guard let required = point.surfacePermission, grant.contains(required),
                      manifest.extensions.contains(where: { $0.point == point }) else {
                    throw LoomPluginError.denied("Declare \(point.surfacePermission ?? "") and a \(point.rawValue) extension to call \(name)")
                }
            }
            if ["plugin.closeWindow", "plugin.minimizeWindow", "plugin.maximizeWindow", "plugin.restoreWindow",
                "plugin.resizeWindow", "plugin.windowState"].contains(name),
               !manifest.extensions.contains(where: { $0.point == .floatingPanel }) {
                throw LoomPluginError.denied("Declare a floatingPanel extension to call \(name)")
            }
            if name == "plugin.overlay" && !manifest.extensions.contains(where: { $0.point == .overlay }) {
                throw LoomPluginError.denied("Declare an overlay extension to call plugin.overlay")
            }
            if name == "plugin.setBadge" && !manifest.extensions.contains(where: { $0.point == .chatListBadge }) {
                throw LoomPluginError.denied("Declare a chatListBadge extension to call plugin.setBadge")
            }
        }
    }

    private static func safe(_ ops: [ActionOp], background: Bool) -> Bool {
        ops.count <= 128 && ops.allSatisfy {
            switch $0 {
            case .timer: return !background
            case let .animate(_, inner): return safe(inner, background: background)
            case let .ifElse(_, yes, no): return safe(yes, background: background) && safe(no, background: background)
            default: return true
            }
        }
    }
}
