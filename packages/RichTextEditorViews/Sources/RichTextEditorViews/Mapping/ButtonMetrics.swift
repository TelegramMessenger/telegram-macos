import Foundation
import LoomCore

@available(macOS 12, *)
public struct RichTextButtonMetrics: Equatable {
    public var inlineFontSize: CGFloat = 13.0
    public var blockFontSize: CGFloat = 14.0
    public var inlineFontWeight: LoomFontWeight = .medium
    public var blockFontWeight: LoomFontWeight = .semibold
    public var inlineHorizontalPadding: CGFloat = 7.0
    public var blockHorizontalPadding: CGFloat = 7.0
    public var blockMinimumHorizontalPadding: CGFloat = 6.0
    public var verticalPadding: CGFloat = 1.0
    public var blockRowHeight: CGFloat = 32.0
    public var blockSpacing: CGFloat = 6.0
    public var blockIconReserve: CGFloat = 28.0
    public var maximumButtonsPerRow: Int = 8

    public static let `default` = RichTextButtonMetrics()
}
