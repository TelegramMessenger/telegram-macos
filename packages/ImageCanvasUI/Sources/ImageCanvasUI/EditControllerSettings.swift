import Foundation

public enum EditControllerSettings {
    case disableSizes(dimensions: CGSize, circle: Bool)
    case plain

    public static let avatar = Self.disableSizes(dimensions: CGSize(width: 1, height: 1), circle: true)
    public static let story = Self.disableSizes(dimensions: CGSize(width: 9, height: 16), circle: false)
}
