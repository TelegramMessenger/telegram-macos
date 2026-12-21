import InputView

public struct LinkHooks {
    public let callbackLink: (String, @escaping (String) -> Void) -> Any
    public let globalLinkExecutor: () -> TextViewInteractions
    public let openExternalLink: (String, Bool) -> Void
    public let markdownLink: (String) -> Any
    public let externalLink: (String, Bool) -> Any
    public let copiedLinkURL: (Any) -> String?

    public init(callbackLink: @escaping (String, @escaping (String) -> Void) -> Any, globalLinkExecutor: @escaping () -> TextViewInteractions, openExternalLink: @escaping (String, Bool) -> Void, markdownLink: @escaping (String) -> Any, externalLink: @escaping (String, Bool) -> Any, copiedLinkURL: @escaping (Any) -> String? = { _ in nil }) {
        self.callbackLink = callbackLink
        self.globalLinkExecutor = globalLinkExecutor
        self.openExternalLink = openExternalLink
        self.markdownLink = markdownLink
        self.externalLink = externalLink
        self.copiedLinkURL = copiedLinkURL
    }

    private static var installed: LinkHooks?
    public static var shared: LinkHooks {
        guard let hooks = installed else { fatalError("LinkHooks.install must be called before links are used") }
        return hooks
    }
    public static func install(_ hooks: LinkHooks) { installed = hooks }
}
