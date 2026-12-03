import Cocoa
import TGUIKit
import TelegramTheme
import TelegramContext
import InputDataUI
import LocalAnimations
import AppAnalytics

public struct AboutFeatureConfiguration {
    public struct Feature {
        let icon: CGImage
        let title: String
        let description: String
        let linkCallback: ((String) -> Bool)?

        public init(icon: CGImage, title: String, description: String, linkCallback: ((String) -> Bool)? = nil) {
            self.icon = icon
            self.title = title
            self.description = description
            self.linkCallback = linkCallback
        }
    }

    public struct Toggle {
        let icon: CGImage?
        let title: String
        let description: String?
        let isOn: Bool

        public init(icon: CGImage?, title: String, description: String? = nil, isOn: Bool = false) {
            self.icon = icon
            self.title = title
            self.description = description
            self.isOn = isOn
        }
    }

    public let headerImage: CGImage?
    public let headerSticker: LocalAnimatedSticker?
    public let headerBackgroundColor: NSColor
    public let title: String
    public let description: String
    public let features: [Feature]
    public let footerText: String?
    public let buttonTitle: String
    public let descriptionLinkCallback: ((String) -> Void)?
    public let footerLinkCallback: ((String) -> Bool)?
    public let buttonCallback: (() -> Void)?
    public let toggle: Toggle?
    public let cancelTitle: String?
    public let confirmCallback: ((Bool) -> Void)?

    public init(
        headerImage: CGImage? = nil,
        headerSticker: LocalAnimatedSticker? = nil,
        headerBackgroundColor: NSColor = theme.colors.accent,
        title: String,
        description: String,
        features: [Feature],
        footerText: String? = nil,
        buttonTitle: String,
        descriptionLinkCallback: ((String) -> Void)? = nil,
        footerLinkCallback: ((String) -> Bool)? = nil,
        buttonCallback: (() -> Void)? = nil,
        toggle: Toggle? = nil,
        cancelTitle: String? = nil,
        confirmCallback: ((Bool) -> Void)? = nil
    ) {
        self.headerImage = headerImage
        self.headerSticker = headerSticker
        self.headerBackgroundColor = headerBackgroundColor
        self.title = title
        self.description = description
        self.features = features
        self.footerText = footerText
        self.buttonTitle = buttonTitle
        self.descriptionLinkCallback = descriptionLinkCallback
        self.footerLinkCallback = footerLinkCallback
        self.buttonCallback = buttonCallback
        self.toggle = toggle
        self.cancelTitle = cancelTitle
        self.confirmCallback = confirmCallback
    }
}

public func AboutFeatureModalController(context: any AccountContextProtocol, configuration: AboutFeatureConfiguration, buttonImage: String? = nil, analyticsContext: AnalyticsContext? = nil) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
    let screen = AboutFeatureLoomLibrary.make(configuration: configuration, buttonImage: buttonImage, origin: origin)
    return LoomScreens.make(.bundled(id: "about.feature", bundle: .module), environment: environment, account: context,
                            buttonTitle: configuration.buttonTitle, state: screen.state, libraries: screen.libraries,
                            modal: { AboutFeatureLoomLibrary.makeModal($0, interactions: $1, size: $2, images: screen.images, origin: origin) },
                            meta: configuration.cancelTitle.map { ["cancelButton": .string($0)] } ?? [:]) as? ModalViewController
}
