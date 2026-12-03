import AppKit
import Localization

enum StoryCreationAdjustmentsView {
    enum Section: Int, CaseIterable {
        case adjustments, tint, blur, curves

        var title: String {
            switch self {
            case .adjustments: return L.storyCreationAdjustmentsView.adjust
            case .tint: return L.storyCreationAdjustmentsView.tint
            case .blur: return L.storyCreationAdjustmentsView.blur
            case .curves: return L.storyCreationAdjustmentsView.curves
            }
        }
    }
}
