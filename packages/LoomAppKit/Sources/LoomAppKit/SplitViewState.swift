import Foundation

public protocol TrailingOverlayAdaptable: AnyObject {
    func setTrailingOverlayMode(_ overlay: Bool)
    func dismissTrailingOverlay()
}

public struct SplitProportion {
    public var min:CGFloat = 0;
    public var max:CGFloat = 0;

    public init(min:CGFloat, max:CGFloat) {
        self.min = min;
        self.max = max;
    }
}

public enum SplitViewState : Int {
    case none = -1;
    case single = 0;
    case dual = 1;
    case triple = 2;
    case minimisize = 3
}
