import LoomCore
import PremiumFeaturesFixture

func premiumFeaturesExamples() -> [ScreenExample] {
    func fixture(_ name: String, state: [String: Value] = [:], events: [String: [Value]] = [:]) -> ScreenExample {
        ScreenExample(name: name, state: state, events: events, identifiesUnnamedTapsByPath: true,
                      presentationQueries: ["premiumFeatures.limitInfoSpans"], makeLibrary: { _ in featureLibrary() })
    }
    let slides = featureIds.enumerated().map { i, id in
        fixture(id, state: featureState(id: id, title: "Subscribe", dark: i % 2 == 1))
    }
    let offers = FixtureDomain.product([1, 6, 12, 24], FixtureDomain.booleans).map { months, renewal in
        fixture("period-\(months)-renew-\(renewal)", state: featureState(id: "more_upload", standard: true,
                offer: FeatureOffer(months: months, renewal: renewal)))
    }
    return slides + offers + [
        fixture("standard-ok", state: featureState(id: "stories", standard: true)),
        fixture("payment-blocked", state: featureState(id: "stories", standard: true, offer: FeatureOffer(months: 1, canPay: false))),
        fixture("activate-for-free", state: featureState(id: "stories", standard: true, offer: FeatureOffer(months: 1, canPay: false, activateForFree: true))),
        fixture("no-model"),
        fixture("unknown-feature", state: featureState(id: "unknown", title: "OK", ok: true),
                events: ["key": [.string("left")]]),
        fixture("no-accept", state: featureState(id: "premium_stickers"),
                events: ["carouselScroll": [.double(0), .double(-100), .string("began"), .bool(false), .bool(true)]]),
        fixture("empty-accept", state: featureState(id: "business", title: "", heightOfAccept: 0)),
        fixture("disabled-long-accept", state: featureState(id: "stories", title: FixtureDomain.strings[2], enabled: false)),
        fixture("rtl-accept", state: featureState(id: "more_upload", width: 379.75, height: 500.75, title: FixtureDomain.strings[3], ok: true)),
        fixture("zero-and-one", state: featureState(id: "double_limits", config: [
            "channels_limit_default": 0, "channels_limit_premium": 1, "dialog_filters_limit_premium": 0,
            "channels_public_limit_premium": 1, "saved_gifs_limit_default": 1, "saved_gifs_limit_premium": 0,
        ])),
        fixture("large-limits", state: featureState(id: "double_limits", config: [
            "channels_limit_default": 123456, "channels_limit_premium": 9007199254740991,
            "dialog_pinned_limit_default": -1, "dialog_pinned_limit_premium": 999999,
        ])),
        fixture("zero-upload-size", state: featureState(id: "more_upload", width: 235, config: ["upload_max_fileparts_default": 0])),
        fixture("megabyte-upload-size", state: featureState(id: "more_upload", config: ["upload_max_fileparts_default": 2])),
        fixture("terabyte-upload-size", state: featureState(id: "more_upload", config: ["upload_max_fileparts_default": 4000000])),
    ]
}
