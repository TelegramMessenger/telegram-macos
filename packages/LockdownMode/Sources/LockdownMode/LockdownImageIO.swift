import PlatformServices

private let imageFormats = ImageFormatRestriction()

public extension LockdownMode {
    @discardableResult
    static func restrictImageFormats() -> Bool {
        imageFormats.apply(if: effectiveRule(for: .rareImageFormats) != .allow) {
            Platform.current.application.restrictImageFormats(to: $0)
        }
    }
}
