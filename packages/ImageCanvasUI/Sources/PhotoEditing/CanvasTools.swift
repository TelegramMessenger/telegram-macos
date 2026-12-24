import Foundation

public struct CanvasColor: Hashable, Codable {
    public var red: CGFloat
    public var green: CGFloat
    public var blue: CGFloat
    public var alpha: CGFloat

    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public init(rgb: UInt32, alpha: CGFloat = 1.0) {
        self.init(red: CGFloat((rgb >> 16) & 0xff) / 255.0, green: CGFloat((rgb >> 8) & 0xff) / 255.0, blue: CGFloat(rgb & 0xff) / 255.0, alpha: alpha)
    }

    public var lightness: CGFloat { 0.2126 * red + 0.7152 * green + 0.0722 * blue }

    public var hexString: String {
        func byte(_ value: CGFloat) -> UInt32 { UInt32(max(0, min(255, (value * 255.0).rounded()))) }
        return String(format: "%02X%02X%02X", byte(red), byte(green), byte(blue))
    }

    public func withAlpha(_ alpha: CGFloat) -> CanvasColor {
        return CanvasColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    public static let white = CanvasColor(rgb: 0xffffff)
    public static let black = CanvasColor(rgb: 0x000000)
}

public struct CanvasToolState: Equatable {
    public var color: CanvasColor
    public var size: CGFloat
}

public enum CanvasTool: Int, CaseIterable {
    case pen, arrow, marker, neon, blur, eraser

    public var hasColor: Bool { self != .blur && self != .eraser }
    public var filterDistance: CGFloat { self == .marker || self == .neon ? 3 : 2 }

    public var defaultState: CanvasToolState {
        switch self {
        case .pen: return CanvasToolState(color: CanvasColor(rgb: 0xFF453A), size: 0.23)
        case .arrow: return CanvasToolState(color: CanvasColor(rgb: 0xFF8A00), size: 0.23)
        case .marker: return CanvasToolState(color: CanvasColor(rgb: 0xFFD60A), size: 0.75)
        case .neon: return CanvasToolState(color: CanvasColor(rgb: 0x34C759), size: 0.4)
        case .blur, .eraser: return CanvasToolState(color: .white, size: 0.5)
        }
    }
}

public struct CanvasToolSettings: Equatable {
    public internal(set) var tool: CanvasTool
    private var states = CanvasTool.allCases.map(\.defaultState)

    public init(tool: CanvasTool = .pen) {
        self.tool = tool
    }

    public init(savedStates: [String: Any], savedTool: Int) {
        self.init(tool: CanvasTool(rawValue: savedTool) ?? .pen)
        for tool in CanvasTool.allCases {
            guard let values = savedStates["\(tool.rawValue)"] as? [Double], values.count == 5 else { continue }
            let color = CanvasColor(red: CGFloat(values[0]), green: CGFloat(values[1]), blue: CGFloat(values[2]), alpha: CGFloat(values[3]))
            self[tool] = CanvasToolState(color: color, size: max(0, min(1, CGFloat(values[4]))))
        }
    }

    public internal(set) subscript(tool: CanvasTool) -> CanvasToolState {
        get { states[tool.rawValue] }
        set { states[tool.rawValue] = newValue }
    }

    public var savedStates: [String: [Double]] {
        Dictionary(uniqueKeysWithValues: CanvasTool.allCases.map { tool in
            let state = self[tool]
            return ("\(tool.rawValue)", [state.color.red, state.color.green, state.color.blue, state.color.alpha, state.size].map { Double($0) })
        })
    }
}
