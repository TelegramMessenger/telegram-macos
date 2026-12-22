import LoomCompilerContract
import LoomCore
import LoomUI

extension LoomSandboxViews {
    public static var effectsGuide: String { LoomSandboxEffects.guide }

    public static func violation(_ document: Document, profile: Profile) -> String? {
        if let views = viewViolation(document, profile: profile) { return views }
        if profile == .plugin, let effects = LoomSandboxEffects.violation(document) { return effects }
        return surfaceViolation(document, profile: profile)
    }
}

extension LoomWidgetProfile {
    public static func validate(_ document: Document) throws {
        if let violation = Self.violation(document) { throw LoomCompilation.Failure(message: violation) }
    }
}
