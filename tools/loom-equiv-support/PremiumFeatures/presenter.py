import re

premium = "packages/PremiumUI/Sources/PremiumUI/"
context = "packages/TelegramContext/Sources/TelegramContext/"
settings = "packages/InAppSettings/Sources/InAppSettings/"
extensions = "packages/LoomNative/Sources/LoomNative/Support/AppKitExtensions.swift"
colors = "packages/Colors/Sources/Colors/Colors.swift"
extra_paths = [
    premium + name for name in [
        "PremiumBoardingValues.swift", "PremiumBoardingLoomLibrary.swift", "PremiumPeriod.swift", "PremiumBoardingDoubleItem.swift",
        "PremiumBoardingExtraFeatures.swift", "PremiumFeatureSlideView.swift",
    ]
] + [context + "PremiumLimitConfig.swift", settings + "PremiumValue.swift",
     settings + "AccountsLimit.swift", extensions, colors]


def section(text, start, *ends):
    begin = text.index(start)
    return text[begin:min(text.index(end, begin) for end in ends if end in text[begin:])]


def without_imports(text):
    return re.sub(r"^import \w+\n", "", text, flags=re.M)


def fixture_sources(repo, source, files, destination):
    library = (source / files[0]).read_text()
    presenter = ["import AppKit\nimport LoomCore\nimport LoomTelegram\nimport Localization\n"]
    presenter += [(repo / settings / name).read_text() for name in ["PremiumValue.swift", "AccountsLimit.swift"]]
    presenter += [
        section((repo / (context + "PremiumLimitConfig.swift")).read_text(), "public final class PremiumLimitConfig", "\n}\n") + "\n}\n",
        "extension PremiumValue {\n" + section((repo / premium / "PremiumBoardingValues.swift").read_text(),
            "    public func title(", "\n}\n") + "\n}\n",
        without_imports((repo / premium / "PremiumBoardingDoubleItem.swift").read_text()),
        section((repo / premium / "PremiumFeatureSlideView.swift").read_text(),
                "public struct PremiumDemoGeometry", "public final class PremiumFeatureSlideView"),
    ]
    appkit = (repo / extensions).read_text()
    presenter += [
        "extension String {\n" + section(appkit, "    static func prettySized(with size:Int64,", "    var trimmed:") + "\n}\n",
        "extension CGSize {\n" + section(appkit, "    func aspectFitted(_ size:", "    func multipliedByScreenScale(") + "\n}\n",
        "extension NSColor {\n" + section((repo / colors).read_text(), "    convenience init(rgb: UInt32)", "    convenience init(rgb: UInt32, alpha:") + "\n}\n",
        "enum PremiumBoardingFeaturesLoomLibrary {\n",
    ]
    if "    static let order:" in library:
        presenter.append(section(library, "    static let order:", "    static func make(", "    static func record("))
        extra = (repo / premium / "PremiumBoardingExtraFeatures.swift").read_text()
        presenter.insert(1, section(extra, "public enum PremiumBoardingExtraFeatureItem", "    public var color:", "    public var image:") + "\n}\n")
    presenter += [
        section(library, "    static func record(", "\n}\n") + "\n}\n",
        section(library, "public struct PremiumFeaturesAccept", "\nprivate final class PremiumBoardingFeaturesImages"),
    ]
    implementation = "let libraries = LoomLibraries([LoomTelegramLibraries.premiumFeatures])"
    if 'libraries.implement("premiumFeatures.limitInfoSpans")' in library:
        implementation += "\n    " + section(library, '        libraries.implement("premiumFeatures.limitInfoSpans")',
                                              '        libraries.implementAction(').strip()
    presenter += ["public func featureLibrary() -> LoomLibraries {\n    " + implementation +
                  "\n    return libraries\n}\n"]
    if "    struct Offer {" in library:
        presenter.append("""func standardAccept(_ offer: FeatureOffer?) -> PremiumFeaturesAccept {
    guard let offer else { return PremiumFeaturesAccept { _ in } }
    return PremiumFeaturesAccept(offer: .init(months: offer.months, fullAmount: offer.fullAmount,
        renewal: offer.renewal, canPay: offer.canPay, activateForFree: offer.activateForFree)) { _ in }
}
""")
    else:
        boarding = (repo / premium / "PremiumBoardingLoomLibrary.swift").read_text()
        period = (repo / premium / "PremiumPeriod.swift").read_text()
        presenter.append("struct FixturePeriod {\n" + section(period, "    public enum Period", "    public var period:") +
                         "    let period: Period\n    let fullAmount: String\n" +
                         section(period, "    public var buyString:", "    public var fullAmount:", "    public var amountString:") + "}\n")
        presenter.append("""extension FeatureOffer {
    enum Source { case grace_period, ordinary }
    var source: Source { renewal ? .grace_period : .ordinary }
    var canMakePayment: Bool { canPay }
""" + section(boarding, "    private func featureButtonTitle(", "    private func record(", "    private func makeAcceptView(")
      .replace("private func", "func").replace("PremiumPeriod", "FixturePeriod") + """}

func standardAccept(_ offer: FeatureOffer?) -> PremiumFeaturesAccept {
    guard let offer else { return PremiumFeaturesAccept(title: L.modal.ok, enabled: true, kind: .ok) { _ in } }
    let period = FixturePeriod(period: FixturePeriod.Period(rawValue: Int32(offer.months))!, fullAmount: offer.fullAmount)
    return PremiumFeaturesAccept(title: offer.featureButtonTitle(period), enabled: offer.canPay || offer.activateForFree, kind: .subscribe) { _ in }
}
""")
    destination.mkdir(parents=True, exist_ok=True)
    path = destination / "PremiumFeaturesPresenter.swift"
    path.write_text("\n".join(presenter))
    return [path, source / "Strings+PremiumUI.swift"]
