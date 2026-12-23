import Foundation
import InputDataUI
import LoomCore
import LoomAppKit; import FoundationUtils
import LoomUI
import Postbox
import TelegramCore
import TelegramHelpers
import TelegramTheme
import TelegramUtils

public func confirmProxyBeforeSignIn(_ server: ProxyServerSettings, for window: Window, connect: @escaping () -> Void) {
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

public final class AuthStepsHost {
    public let fields = AuthPhoneFields()
    let signupPhotos = AuthSignupPhotos()
    let qrImages = AuthQrImages()

    private var countries: [Country] = []
    private var countriesLocale = ""
    private var countryValues: Value = .list([])
    private var steps: [String: LoomScreenHost] = [:]
    private weak var stepHost: LoomScreenHost?
    private weak var fallbackWindow: Window?
    private var stepObservers: [ObjectIdentifier: (window: NSKeyValueObservation, parent: NSKeyValueObservation)] = [:]
    private var shownStep: LoomScreenHost?
    private weak var stepsTheme: PresentationTheme?

    public init(window: Window? = nil) {
        self.fallbackWindow = window
    }

    public var presentationAnchor: Window? {
        stepHost?.view.window as? Window ?? fallbackWindow
    }

    private var media: LoomNativeControlFactory {
        { [weak self] element, _ in
            guard let self, element.style.image.hasPrefix("authStep:") else { return nil }
            guard let controller = self.steps[String(element.style.image.dropFirst("authStep:".count))] else { return nil }
            self.observeStep(controller)
            self.stepHost = controller
            return AuthStepControl(host: self, controller: controller)
        }
    }

    public func makeScreen(environment: LoomUIEnvironment, backend: LoomScreenLibrary) -> LoomScreenController? {
        let steps: [(name: String, id: String, environment: LoomUIEnvironment, images: LoomImageSource?)] = [
            ("loading", "auth.loading", environment, nil), ("token", "auth.qr", environment, qrImages),
            ("phone", "auth.phone", AuthPhoneFieldLoomControl.environment(environment, fields: fields), nil), ("code", "auth.code", environment, nil),
            ("password", "auth.password", AuthFieldLoomControl.environment(environment, fields: ["password"]), nil),
            ("email", "auth.email", environment, nil), ("awaitingReset", "auth.awaitingreset", environment, nil),
            ("signup", "auth.signup", environment, signupPhotos.images), ("word", "auth.word", environment, nil),
            ("emailSetup", "auth.emailsetup", AuthFieldLoomControl.environment(environment, fields: ["email"]), nil),
        ]
        for step in steps {
            self.steps[step.name] = LoomScreens.controller(step.id, environment: step.environment, native: ["backend": backend, "layers": AuthLoomMedia.layers, "images": step.images as Any]) as? LoomScreenHost
        }
        (self.steps["phone"] as? LoomScreenController)?.hostedTextInputResponder = { [weak self] in
            self.flatMap { ($0.steps["phone"] as? LoomScreenController)?.loomView?.textInputResponder(id: $0.fields.preferredID) }
        }
        (self.steps["signup"] as? LoomScreenController)?.hostedTextInputResponder = { [weak self] in
            guard let view = (self?.steps["signup"] as? LoomScreenController)?.loomView else { return nil }
            return view.textInputResponder(id: view.runtime.value(of: "first")?.text.isEmpty ?? true ? "first" : "last")
        }
        return LoomScreens.controller("auth.root", environment: environment, native: ["backend": backend, "media": media]) as? LoomScreenController
    }

    public func setCountries(_ countries: [Country]) {
        let locale = appAppearance.locale
        if self.countries != countries || countriesLocale != locale.identifier {
            self.countries = countries
            countriesLocale = locale.identifier
            countryValues = .list(countries.map { Self.countryValue($0, locale: locale) })
            fields.setCountries(countries)
        }
    }

    public func phoneState() -> [String: Value] {
        let locale = appAppearance.locale
        if countriesLocale != locale.identifier, !countries.isEmpty {
            countriesLocale = locale.identifier
            countryValues = .list(countries.map { Self.countryValue($0, locale: locale) })
        }
        return [
            "countries": countryValues,
            "country": fields.model.selected.map { Self.countryValue($0, locale: locale) } ?? .null,
            "countryResolved": .bool(fields.model.hasResolvedCountry),
            "codeWidth": .double(Double(fields.codeWidth)),
            "numberPattern": fields.model.numberPattern.map(Value.string) ?? .null,
            "numberLength": .int(fields.model.number.count),
            "typed": .bool(fields.typed),
        ]
    }

    public func openProxy(call: LoomCall, network: Network, accountManager: AccountManager<TelegramAccountManagerTypes>) {
        guard let window = ((call.origin as? LoomView)?.window as? Window) ?? (stepHost?.view.window as? Window) ?? fallbackWindow,
              let size = (call.origin as? LoomView)?.runtime.pointSize(of: "proxyModalSize"),
              let environment = InputDataUIHooks.shared.loomEnvironment(theme) else { return }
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
        modal.installCloseButton()
        proxyScreen = screen
        LoomScreens.present(modal, for: window)
    }

    public func pickSignupPhoto(event: String, call: LoomCall) {
        signupPhotos.pick(event: event, call: call)
    }

    public func removeSignupPhoto() {
        signupPhotos.clear()
    }

    public func bindSecret(key: String, call: LoomCall, onSubmit: @escaping (String) -> Void, onAttach: @escaping () -> Void) -> (text: () -> String, submit: () -> Void, clear: () -> Void, fill: (String, Bool) -> Void, isAttached: () -> Bool)? {
        guard let view = call.origin as? LoomView else { return nil }
        let secret = view.secretField(key)
        secret.onSubmit = onSubmit
        secret.onAttach = onAttach
        return (
            text: { secret.text },
            submit: { secret.submit() },
            clear: { secret.clear() },
            fill: { digits, submit in
                secret.set(digits)
                secret.focus()
                if submit { secret.submit() }
            },
            isAttached: { secret.isAttached }
        )
    }

    fileprivate func updateStepThemes(_ theme: PresentationTheme) {
        guard stepsTheme !== theme else { return }
        stepsTheme = theme
        steps["loading"]?.updateLocalizationAndTheme(theme: theme)
    }

    private func observeStep(_ controller: LoomScreenHost) {
        let view = controller.view
        let id = ObjectIdentifier(view)
        guard stepObservers[id] == nil else { return }
        view.autoresizingMask = []
        let window = view.observe(\.window, options: .new) { [weak controller] view, _ in
            guard let controller, let window = view.window, window.firstResponder == nil || window.firstResponder === window else { return }
            _ = window.makeFirstResponder(controller.firstResponder())
        }
        let parent = view.observe(\.superview, options: .new) { [weak self, weak controller] view, _ in
            guard let self, let controller, view.superview == nil, self.shownStep !== controller else { return }
            controller.viewDidDisappear(true)
        }
        stepObservers[id] = (window, parent)
    }

    fileprivate func stepWillAppear(_ controller: LoomScreenHost) {
        let slot = controller.view
        let previous = shownStep
        shownStep = controller
        if let host = slot.superview,
           let own = host.subviews.firstIndex(of: slot),
           let top = host.subviews.lastIndex(where: { view in view !== slot && stepObservers[ObjectIdentifier(view)] != nil }),
           top > own {
            host.addSubview(slot, positioned: .above, relativeTo: host.subviews[top])
        }
        controller.viewWillAppear(true)
        _ = slot.window?.makeFirstResponder(controller.firstResponder())
        if let previous, previous !== controller {
            previous.viewWillDisappear(true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self, weak controller] in
            guard let self, let controller, controller.view.superview != nil, self.shownStep === controller else { return }
            controller.viewDidAppear(true)
        }
    }

    private static func countryValue(_ country: Country, locale: Locale) -> Value {
        let names = Auth_CountryManager.localizedNames(for: country, locale: locale, anonymousNumbersName: L.login.anonymousNumbers)
        return .record([
            "id": .string(country.id),
            "name": .string(names.display),
            "sortName": .string(names.sort),
            "hidden": .bool(country.hidden),
            "flag": .string(country.countryCodes.first?.code == "999" ? "🛰️" : emojiFlagForISOCountryCode(country.id)),
            "dialingCodes": .list(country.countryCodes.map { .string($0.code) }),
        ])
    }
}

private final class AuthStepControl: LoomHostProvider {
    private let controller: LoomScreenHost
    private weak var host: AuthStepsHost?
    private var started = false

    var nativeHost: LoomHost { controller.view }

    init(host: AuthStepsHost, controller: LoomScreenHost) {
        self.host = host
        self.controller = controller
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard let host else { return }
        host.updateStepThemes(presentation)
        guard !started else { return }
        started = true
        host.stepWillAppear(controller)
    }
}
