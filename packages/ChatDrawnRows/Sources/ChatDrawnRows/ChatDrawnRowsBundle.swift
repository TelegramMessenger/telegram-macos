import Foundation

public enum ChatDrawnRowsBundle {
    public static var overrideBundle: Bundle?

    public static var bundle: Bundle {
        overrideBundle ?? Bundle.main
    }
}
