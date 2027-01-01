import Foundation
import InputDataUI
import LoomCore
import PlatformServices; import FoundationUtils
import LoomUI
import Strings
import TelegramCore
import TelegramTheme
import TelegramUtils

public func confirmProxyBeforeSignIn(_ server: ProxyServerSettings, for window: PlatformWindow, connect: @escaping () -> Void) {
    var address = "\(server.host):\(server.port)"
    var warning = ""
    switch server.connection {
    case .socks5: break
    case .mtp: warning = "\n\n" + L.proxy.forceEnableMTPDesc
    case .web: (address, warning) = (server.webProxyAddress ?? address, "\n\n" + L.proxySettings.webWarningText)
    }
    LoomAppUI.ask(address + "\n\n" + L.proxy.forceEnableText + warning, title: L.proxySettings.title, ok: L.proxy.forceEnableConnect, plain: true, for: window, reply: {
        if $0.ok { connect() }
    })
}

final class AuthStepsHost {
    let signupPhotos = AuthSignupPhotos()
    let qrImages = AuthQrImages()

    private var countries: (list: [Country], locale: String, value: Value) = ([], "", .list([]))
    private lazy var bundledCountries: [Country] = loadCountryCodes().reversed()
    private var steps: [String: LoomEmbeddedScreen] = [:]
    private weak var stepView: PlatformHost?
    private weak var fallbackWindow: PlatformWindow?
    private weak var shownStep: LoomEmbeddedScreen?

    init(window: PlatformWindow? = nil) {
        self.fallbackWindow = window
    }

    var presentationAnchor: PlatformWindow? {
        stepView?.hostWindow ?? fallbackWindow
    }

    private var media: LoomNativeControlFactory {
        { [weak self] element, _ in
            guard let self, element.style.image.hasPrefix("authStep:"),
                  let step = self.steps[String(element.style.image.dropFirst("authStep:".count))] else { return nil }
            var shown = false
            return LoomHostedControl(step.platformView) { [weak self] _ in
                guard !shown else { return }
                shown = true
                self?.show(step)
            }
        }
    }

    func makeScreen(environment: LoomUIEnvironment, backend: LoomScreenLibrary & AnyObject) -> LoomScreenController? {
        let fields = environment.derived {
            var context = environment.refreshTheme()
            context.nativeControls.remove(.textField)
            context.measureNativeControl = nil
            return context
        }
        let steps: [(name: String, id: String, environment: LoomUIEnvironment, images: LoomImageSource?)] = [
            ("loading", "auth.loading", environment, nil), ("token", "auth.qr", environment, qrImages), ("phone", "auth.phone", fields, nil),
            ("code", "auth.code", environment, nil), ("password", "auth.password", fields, nil), ("email", "auth.email", environment, nil),
            ("awaitingReset", "auth.awaitingreset", environment, nil), ("signup", "auth.signup", environment, signupPhotos.images),
            ("word", "auth.word", environment, nil), ("emailSetup", "auth.emailsetup", fields, nil),
        ]
        for step in steps {
            let screen = LoomEmbeddedScreen(.bundled(id: step.id, bundle: .module), environment: step.environment, account: backend, frame: .zero, images: step.images, layers: AuthLoomMedia.layers, rendersInitially: false)
            screen?.application.view?.routesShortcutKeys = true
            screen?.platformView.textFieldInset = 0
            self.steps[step.name] = screen
        }
        return LoomScreens.controller("auth.root", environment: environment, native: ["backend": backend, "media": media]) as? LoomScreenController
    }

    func countryValues(_ provided: [Country]) -> Value {
        let locale = appAppearance.locale, list = provided.isEmpty ? bundledCountries : provided
        if countries.list != list || countries.locale != locale.identifier {
            countries = (list, locale.identifier, .list(list.map { Self.countryValue($0, locale: locale) }))
        }
        return countries.value
    }

    func openProxy(call: LoomCall, network: Network, accountManager: AccountManager<TelegramAccountManagerTypes>) {
        guard let host = call.origin as? any LoomDocumentHost,
              let window = call.hostWindow ?? presentationAnchor,
              let size = host.value(of: "proxyModalSize")?.positivePointSize,
              let environment = InputDataUIHooks.loomEnvironment(theme) else { return }
        weak var proxyScreen: LoomScreenController?
        let push: (LoomScreenHost) -> Void = { controller in
            if let page = controller as? LoomScreenController { proxyScreen?.pushPage(page, event: "") }
        }
        guard let screen = LoomScreens.controller(
            "proxy.list",
            environment: environment,
            state: ["showUseCalls": .bool(false)],
            native: ["accountManager": accountManager, "network": network, "pushController": push]
        ) as? LoomScreenController else { return }
        let modal = LoomScreenModal(screen, size: size)
        modal.meta["closeButton"] = true
        proxyScreen = screen
        LoomScreens.present(modal, for: window)
    }

    private func show(_ step: LoomEmbeddedScreen) {
        shownStep = step
        stepView = step.platformView
        DispatchQueue.main.async { [weak self, weak step] in
            guard let self, let step, self.shownStep === step else { return }
            step.handle("willAppear")
        }
    }

    private static func countryValue(_ country: Country, locale: Locale) -> Value {
        let name = country.countryCodes.first?.code == "999" ? country.name : country.id == "FT" ? L.login.anonymousNumbers : locale.localizedString(forRegionCode: country.id) ?? country.name
        return .record([
            "id": .string(country.id),
            "name": .string(name),
            "sortName": .string(name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: locale)),
            "englishName": .string(country.name),
            "hidden": .bool(country.hidden),
            "flag": .string(country.countryCodes.first?.code == "999" ? "🛰️" : emojiFlagForISOCountryCode(country.id)),
            "codes": .list(country.countryCodes.map { .record(["code": .string($0.code), "patterns": .list($0.patterns.map(Value.string)), "prefixes": .list($0.prefixes.map(Value.string))]) }),
        ])
    }
}
