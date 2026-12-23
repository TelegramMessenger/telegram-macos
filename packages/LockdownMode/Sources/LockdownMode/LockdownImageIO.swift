import PlatformServices

private let imageFormats = ImageFormatRestriction()

public extension LockdownMode {
    static let allowedImageTypes = ImageFormatRestriction.allowedTypes

    @discardableResult
    static func restrictImageFormats() -> Bool {
        imageFormats.apply(if: effectiveRule(for: .rareImageFormats) != .allow) {
            Platform.current.application.restrictImageFormats(to: $0)
        }
    }
}
