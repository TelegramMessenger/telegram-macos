import Foundation
import Localization

enum L {
    enum axAgent {
        static func engineActionFailed(_ p1: String) -> String { Localization.translate(key: "AXAgent.Engine.ActionFailed", hash: 0x480d3babb2b8f650, [p1]) }
        static var engineCollapsed: String { Localization.translate(key: "AXAgent.Engine.Collapsed", hash: 0x7e57fb22cb209c6d) }
        static func engineControlDisabled(_ p1: String) -> String { Localization.translate(key: "AXAgent.Engine.ControlDisabled", hash: 0x286cf096cbc2324f, [p1]) }
        static func engineControlNotPressable(_ p1: String) -> String { Localization.translate(key: "AXAgent.Engine.ControlNotPressable", hash: 0xee145d9f472c6985, [p1]) }
        static func engineControlNotScrollable(_ p1: String) -> String { Localization.translate(key: "AXAgent.Engine.ControlNotScrollable", hash: 0x3cd1614d0e81d53a, [p1]) }
        static var engineDedicatedActionRequired: String { Localization.translate(key: "AXAgent.Engine.DedicatedActionRequired", hash: 0xb92f686cdf353168) }
        static var engineDisabled: String { Localization.translate(key: "AXAgent.Engine.Disabled", hash: 0x3bd07ee3bee3c97a) }
        static func engineElementChanged(_ p1: String) -> String { Localization.translate(key: "AXAgent.Engine.ElementChanged", hash: 0x78413c950b6bb581, [p1]) }
        static func engineElementNoLongerVisible(_ p1: String) -> String { Localization.translate(key: "AXAgent.Engine.ElementNoLongerVisible", hash: 0x3707fb307ed65bd5, [p1]) }
        static var engineEmptyList: String { Localization.translate(key: "AXAgent.Engine.EmptyList", hash: 0x230d7d13d63353bf) }
        static var engineExpanded: String { Localization.translate(key: "AXAgent.Engine.Expanded", hash: 0x6c21ec4f094ced65) }
        static var engineFocused: String { Localization.translate(key: "AXAgent.Engine.Focused", hash: 0xf8de5a751a7675bf) }
        static func engineInvalidElementId(_ p1: String) -> String { Localization.translate(key: "AXAgent.Engine.InvalidElementId", hash: 0xb6b2fad5697c6e97, [p1]) }
        static var engineInvalidScrollDirection: String { Localization.translate(key: "AXAgent.Engine.InvalidScrollDirection", hash: 0x109c159fe79bad73) }
        static var engineInvalidSliderValue: String { Localization.translate(key: "AXAgent.Engine.InvalidSliderValue", hash: 0x26663c705e55355e) }
        static var engineInvalidSwitchValue: String { Localization.translate(key: "AXAgent.Engine.InvalidSwitchValue", hash: 0x91a85937087f9c85) }
        static var engineNothingToScroll: String { Localization.translate(key: "AXAgent.Engine.NothingToScroll", hash: 0x5cf02986492d55e8) }
        static var engineOff: String { Localization.translate(key: "AXAgent.Engine.Off", hash: 0x3a917d8d445ee947) }
        static var engineOn: String { Localization.translate(key: "AXAgent.Engine.On", hash: 0x5af37a20dee97c8e) }
        static func engineOutdatedSnapshot(_ p1: String) -> String { Localization.translate(key: "AXAgent.Engine.OutdatedSnapshot", hash: 0xf9bd3bf03dfc4c4e, [p1]) }
        static var enginePasswordField: String { Localization.translate(key: "AXAgent.Engine.PasswordField", hash: 0x76e95566e20005f6) }
        static func enginePerformed(_ p1: String) -> String { Localization.translate(key: "AXAgent.Engine.Performed", hash: 0x6302b3314173c034, [p1]) }
        static func enginePressFailed(_ p1: String) -> String { Localization.translate(key: "AXAgent.Engine.PressFailed", hash: 0x54212872e9def80b, [p1]) }
        static var engineProtectedScreen: String { Localization.translate(key: "AXAgent.Engine.ProtectedScreen", hash: 0x9297290c4493ee47) }
        static var engineProtectedScreenNotice: String { Localization.translate(key: "AXAgent.Engine.ProtectedScreenNotice", hash: 0xc6073820e6228c6d) }
        static func engineQuotedLabel(_ p1: String) -> String { Localization.translate(key: "AXAgent.Engine.QuotedLabel", hash: 0x29168590265c7687, [p1]) }
        static func engineRows(_ p1: Int) -> String { Localization.translate(key: "AXAgent.Engine.Rows_other", pluralHashes: .init(zeroHolder: 0x282bf3d33bbec225, zero: 0xc58f14786d733c26, one: 0x1d3afdcb06944cb4, two: 0xb55a8c001278de0c, few: 0x07d97cbc609e8ced, many: 0x50cced20b254973c, other: 0xb93924492abf3800), [p1]) }
        static var engineSelected: String { Localization.translate(key: "AXAgent.Engine.Selected", hash: 0xca649f7e07a63c84) }
        static var engineSwitchFailed: String { Localization.translate(key: "AXAgent.Engine.SwitchFailed", hash: 0x0aad84ac0cc36753) }
        static var engineTextNotEditable: String { Localization.translate(key: "AXAgent.Engine.TextNotEditable", hash: 0x2e0c4c08dc11b9a7) }
        static var engineTurnedOff: String { Localization.translate(key: "AXAgent.Engine.TurnedOff", hash: 0xf41aac993c11c9f9) }
        static var engineTurnedOn: String { Localization.translate(key: "AXAgent.Engine.TurnedOn", hash: 0x9a95d764424e3d89) }
        static func engineUnknownAction(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "AXAgent.Engine.UnknownAction", hash: 0xae418075f9e427d7, [p1, p2, p3]) }
        static var engineUnlabeledControl: String { Localization.translate(key: "AXAgent.Engine.UnlabeledControl", hash: 0x8df6ce74b95289c1) }
        static var engineValueRequired: String { Localization.translate(key: "AXAgent.Engine.ValueRequired", hash: 0xa50e9e796f5bcf2a) }
        static func engineValueUnsupported(_ p1: String) -> String { Localization.translate(key: "AXAgent.Engine.ValueUnsupported", hash: 0x594334c1865948af, [p1]) }
        static func engineVisibleRows(_ p1: Int, _ p2: Int) -> String { Localization.translate(key: "AXAgent.Engine.VisibleRows_other", pluralHashes: .init(zeroHolder: 0xc77812f0ee075edb, zero: 0x87ea454b5a0f6df6, one: 0xa2a02558be5344ec, two: 0x3bff33f9a35d4973, few: 0xd6206ceca5d8b07f, many: 0xd544b96d10142b1f, other: 0xa9f78115816086de), [p1, p2]) }
        static func rateLimiterActionLimitReached(_ p1: Int, _ p2: Int) -> String { Localization.translate(key: "AXAgent.RateLimiter.ActionLimitReached_other", pluralHashes: .init(zeroHolder: 0x21e59d58bbc4c67c, zero: 0x9c60bec8d99d7cd3, one: 0xf256a11e79208b24, two: 0x3abf348be4b3056b, few: 0x01bcba4bb40ca3a9, many: 0x62e9b4747c3443d1, other: 0x0e9698301ae91935), [p1, p2]) }
        static func rateLimiterActionsPaused(_ p1: Int) -> String { Localization.translate(key: "AXAgent.RateLimiter.ActionsPaused_other", pluralHashes: .init(zeroHolder: 0xaf3d515565d1523f, zero: 0x1a264934fe27ab74, one: 0x5b68bf2f05ec1e52, two: 0x6a4559953868464a, few: 0xbf07e5604c344e2a, many: 0xaeac58d13b6e587f, other: 0x7f67c3ed83c413d3), [p1]) }
        static var safetyAssistantProtected: String { Localization.translate(key: "AXAgent.Safety.AssistantProtected", hash: 0x14b62d60d4f2c58c) }
        static var safetyConfirmationProtected: String { Localization.translate(key: "AXAgent.Safety.ConfirmationProtected", hash: 0x565291a71e49f90e) }
        static var safetyPasswordFieldProtected: String { Localization.translate(key: "AXAgent.Safety.PasswordFieldProtected", hash: 0x32119c8c46a88cbf) }
        static func safetyPrivacyChangeProtected(_ p1: String) -> String { Localization.translate(key: "AXAgent.Safety.PrivacyChangeProtected", hash: 0x6191e9397133dab0, [p1]) }
        static func safetyScreenProtected(_ p1: String) -> String { Localization.translate(key: "AXAgent.Safety.ScreenProtected", hash: 0x8871dd95814a490c, [p1]) }
        static func safetySensitiveAction(_ p1: String, _ p2: String) -> String { Localization.translate(key: "AXAgent.Safety.SensitiveAction", hash: 0x209194ddd9986b1a, [p1, p2]) }
        static func safetySensitiveControl(_ p1: String, _ p2: String) -> String { Localization.translate(key: "AXAgent.Safety.SensitiveControl", hash: 0xe9655e1c51777082, [p1, p2]) }
    }
}
