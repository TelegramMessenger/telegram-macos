import LoomCompilerContract
import LoomApp

extension LoomSandboxViews {
    public static var effectsGuide: String { LoomSandboxEffects.guide }

    public static func violation(_ document: Document, profile: Profile) -> String? {
        refusal(document, profile: profile)?.reason
    }

    public static func refusal(_ document: Document, profile: Profile) -> (reason: String, overBudget: Bool)? {
        LoomPageRules.violation(document.encoded(), set: profile.rawValue)
    }
}

extension LoomWidgetProfile {
    public static func validate(_ document: Document) throws {
        if let violation = Self.violation(document) { throw LoomCompilationFailure(message: violation) }
    }
}
