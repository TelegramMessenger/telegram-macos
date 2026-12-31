import LoomCompilerContract
import LoomCore
import LoomUI

extension LoomSandboxViews {
    public static var effectsGuide: String { LoomSandboxEffects.guide }

    public static func violation(_ document: Document, profile: Profile) -> String? {
        refusal(document, profile: profile)?.reason
    }

    public static func refusal(_ document: Document, profile: Profile) -> (reason: String, overBudget: Bool)? {
        guard profile == .plugin || profile == .pluginBackground else {
            return (viewViolation(document, profile: profile) ?? surfaceViolation(document, profile: profile)).map { ($0, false) }
        }
        return LoomPageRules.violation(document.encoded(), set: profile == .plugin ? "plugin" : "pluginBackground")
    }
}

extension LoomWidgetProfile {
    public static func validate(_ document: Document) throws {
        if let violation = Self.violation(document) { throw LoomCompilation.Failure(message: violation) }
    }
}
