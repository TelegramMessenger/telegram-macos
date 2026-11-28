import Foundation

extension HarnessIntegration {
    public var localizedName: String {
        localizedMetadata("name", fallback: name)
    }

    public var localizedSummary: String {
        localizedMetadata("summary", fallback: summary)
    }

    public func localizedReason(for secret: Secret) -> String {
        guard !custom else { return secret.reason }
        let key = "service.secret.\(secret.name)"
        let value = CoreL10n.tr(key)
        return value == key ? secret.reason : value
    }

    private func localizedMetadata(_ field: String, fallback: String) -> String {
        guard !custom else { return fallback }
        let key = "service.\(id).\(field)"
        let value = CoreL10n.tr(key)
        return value == key ? fallback : value
    }
}

extension HarnessPlugin {
    public var localizedName: String {
        localizedMetadata("name", fallback: name)
    }

    public var localizedSummary: String {
        localizedMetadata("summary", fallback: summary)
    }

    public var localizedDetail: String {
        localizedMetadata("detail", fallback: detail)
    }

    private func localizedMetadata(_ field: String, fallback: String) -> String {
        let key = "vm.\(id).\(field)"
        let value = CoreL10n.tr(key)
        return value == key ? fallback : value
    }
}

extension RemoteMCPApp {
    public var localizedSummary: String {
        let key = "mcp.\(id).summary"
        let value = CoreL10n.tr(key)
        return value == key ? summary : value
    }
}

extension MacMCPServer {
    public var localizedName: String {
        let key = "service.\(id).name"
        let english = CoreL10n.string(key, language: "en")
        guard name == english else { return name }
        return CoreL10n.tr(key)
    }

    public var localizedSetupHint: String {
        if let app = RemoteMCPApp.catalog.first(where: { $0.id == id && $0.summary == setupHint }) {
            return app.localizedSummary
        }
        let key = "localMCP.\(id).guide"
        let english = CoreL10n.string(key, language: "en")
        let normalized = setupHint.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard english != key, normalized == english else { return setupHint }
        return CoreL10n.tr(key)
    }
}
