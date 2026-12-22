import Foundation
import PlatformServices

public struct WindowsIconBitmap: Equatable {
    public let side: Int
    public let bgra: Data
    public let mask: Data?

    public init(side: Int, bgra: Data, mask: Data? = nil) {
        self.side = side
        self.bgra = bgra
        self.mask = mask
    }

    var image: PlatformImage? {
        guard (1...1024).contains(side), bgra.count == side * side * 4 else { return nil }
        let source = [UInt8](bgra)
        let hasAlpha = stride(from: 3, to: source.count, by: 4).contains { source[$0] != 0 }
        let stride = (side + 31) / 32 * 4
        let hidden = [UInt8](mask ?? Data())
        guard hasAlpha || hidden.count == stride * side else { return nil }
        var result = [UInt8]()
        result.reserveCapacity(source.count)
        for y in 0 ..< side {
            for x in 0 ..< side {
                let pixel = (y * side + x) * 4
                let isHidden = !hasAlpha && hidden[y * stride + x / 8] & (0x80 >> UInt8(x % 8)) != 0
                let alpha = hasAlpha ? Int(source[pixel + 3]) : isHidden ? 0 : 255
                for channel in [2, 1, 0] {
                    result.append(UInt8((Int(source[pixel + channel]) * alpha + 127) / 255))
                }
                result.append(UInt8(alpha))
            }
        }
        return PlatformImage(width: side, height: side, pixels: PlatformPixels(premultipliedRGBA: Data(result)))
    }
}

public protocol WindowsFileIconShell: WindowsShellBus {
    var iconSides: [Int] { get }
    func typeIcon(forFileName name: String, isDirectory: Bool, side: Int) -> WindowsIconBitmap?
}

enum WindowsFileIcons {
    static func image(forFile path: String, size: CGSize, shell: WindowsFileIconShell) -> PlatformImage? {
        var local = path.replacingOccurrences(of: "/", with: "\\")
        if local.hasPrefix("\\"), WindowsFilePath.validWindowsPath(String(local.dropFirst())) { local.removeFirst() }
        var isDirectory = ObjCBool(false)
        if !local.hasPrefix("\\\\"), WindowsFilePath.validWindowsPath(local),
           FileManager.default.fileExists(atPath: local, isDirectory: &isDirectory), isDirectory.boolValue {
            return image(named: "folder", isDirectory: true, size: size, shell: shell)
        }
        let name = local.split(separator: "\\").last ?? ""
        let ext = name.lastIndex(of: ".").map { String(name[name.index(after: $0)...]) } ?? ""
        return image(forFileExtension: ext, size: size, shell: shell)
    }

    static func image(forFileExtension value: String, size: CGSize, shell: WindowsFileIconShell) -> PlatformImage? {
        let ext = value.split(separator: ".").last.map(String.init) ?? ""
        let isValid = !ext.isEmpty && ext.utf16.count <= 200 && ext.last != " "
            && !ext.unicodeScalars.contains { $0.value < 32 || "<>:\"/\\|?*".unicodeScalars.contains($0) }
        return image(named: isValid ? "file." + ext : "file", isDirectory: false, size: size, shell: shell)
    }

    private static func image(named name: String, isDirectory: Bool, size: CGSize, shell: WindowsFileIconShell) -> PlatformImage? {
        guard size.width > 0, size.height > 0, size.width <= 1024, size.height <= 1024 else { return nil }
        let pixels = Int(min(size.width, size.height).rounded(.up))
        let sides = Set(shell.iconSides).sorted()
        for side in sides.filter({ $0 >= pixels }) + sides.filter({ $0 < pixels }).reversed() {
            guard let icon = shell.typeIcon(forFileName: name, isDirectory: isDirectory, side: side)?.image else { continue }
            return icon.width > pixels ? icon.resized(width: pixels, height: pixels) : icon
        }
        return nil
    }
}
