import Foundation

public enum Configuration : String {
    case source = "SOURCE"
    
    public static func value(for key: Configuration) -> String? {
        Bundle.main.infoDictionary?[key.rawValue] as? String
    }
}
