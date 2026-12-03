import Foundation
import CoreGraphics

enum PanelScrollDirection: Equatable {
    case none
    case down
    case up
}

struct PanelLayerWindowState {
    private(set) var direction: PanelScrollDirection = .none
    private var anchorOffset: CGFloat?

    init() {
    }

    mutating func observe(offset: CGFloat, threshold: CGFloat) -> PanelScrollDirection {
        guard let anchor = self.anchorOffset else {
            self.anchorOffset = offset
            return self.direction
        }
        switch self.direction {
        case .down:
            if offset > anchor {
                self.anchorOffset = offset
            } else if anchor - offset > threshold {
                self.direction = .up
                self.anchorOffset = offset
            }
        case .up:
            if offset < anchor {
                self.anchorOffset = offset
            } else if offset - anchor > threshold {
                self.direction = .down
                self.anchorOffset = offset
            }
        case .none:
            if offset - anchor > threshold {
                self.direction = .down
                self.anchorOffset = offset
            } else if anchor - offset > threshold {
                self.direction = .up
                self.anchorOffset = offset
            }
        }
        return self.direction
    }
}
