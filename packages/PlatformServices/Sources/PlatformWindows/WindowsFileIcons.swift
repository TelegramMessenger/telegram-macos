import Foundation
import PlatformServices

public enum WindowsIconList: Int {
    case small = 16
    case large = 32
    case extraLarge = 48
    case jumbo = 256
}

public enum WindowsIconItem: Equatable {
    case file(String)
    case directory(String)
    case useFileAttributes(String)
}

public enum WindowsIconSource: Equatable {
    case systemIndex(Int32)
    case resource(path: String, index: Int32)
    case genericDocument

    fileprivate func matchesCacheEntry(_ other: Self) -> Bool {
        if case let .resource(path, index) = self, case let .resource(otherPath, otherIndex) = other {
            return index == otherIndex && path.utf16.elementsEqual(otherPath.utf16)
        }
        return self == other
    }
}

public enum WindowsIconAssociation {
    case unregistered
    case registered(progID: String?)
}

public protocol WindowsFileIconShell: AnyObject {
    func isLocalDirectory(at path: String) -> Bool?
    func systemIconIndex(for item: WindowsIconItem) -> Int32?
    func association(forExtension ext: String) -> WindowsIconAssociation?
    func defaultIcon(forProgID id: String) -> String?
    func expandEnvironmentStrings(_ path: String) -> String?
    func rasters(for source: WindowsIconSource, list: WindowsIconList) -> [PlatformImage]
}

final class WindowsFileIcons {
    private let shell: WindowsFileIconShell
    private let lock = NSLock()
    private var last: (source: WindowsIconSource, list: WindowsIconList, images: [PlatformImage])?

    init(shell: WindowsFileIconShell) {
        self.shell = shell
    }

    func image(path: String, size: CGSize) -> PlatformImage? {
        guard !path.utf8.contains(127), let edge = Self.edge(size), let directory = shell.isLocalDirectory(at: path),
              let index = shell.systemIconIndex(for: directory ? .directory(path) : .file(path)) else { return nil }
        return image(.systemIndex(index), edge: edge)
    }

    func image(fileExtension raw: String, size: CGSize) -> PlatformImage? {
        let name = raw.unicodeScalars.first == "." ? String(raw.unicodeScalars.dropFirst()) : raw
        let ext = "." + name.lowercased()
        guard let edge = Self.edge(size), !name.isEmpty, ext.utf16.count <= 255,
              !name.contains(where: \.isWhitespace),
              !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || ".\\/:*?\"<>|".unicodeScalars.contains($0) }),
              let association = shell.association(forExtension: ext) else { return nil }
        switch association {
        case .unregistered:
            return image(.genericDocument, edge: edge)
        case let .registered(id):
            if let id, let value = shell.defaultIcon(forProgID: id), let source = resource(value),
               let icon = image(source, edge: edge) {
                return icon
            }
            guard let index = shell.systemIconIndex(for: .useFileAttributes(ext)) else { return nil }
            return image(.systemIndex(index), edge: edge)
        }
    }

    private func resource(_ value: String) -> WindowsIconSource? {
        var path = value.trimmingCharacters(in: .whitespaces)
        var index: Int32 = 0
        if let comma = path.lastIndex(of: ","), !path.hasSuffix("\"") {
            guard let number = Int32(path[path.index(after: comma)...].trimmingCharacters(in: .whitespaces)) else { return nil }
            index = number
            path = path[..<comma].trimmingCharacters(in: .whitespaces)
        }
        if path.count >= 2, path.first == "\"", path.last == "\"" {
            path = String(path.dropFirst().dropLast())
        }
        guard let expanded = shell.expandEnvironmentStrings(path),
              let local = WindowsFilePath.normalizeReturnedPath(expanded),
              local.count > 3, !local.utf8.contains(127), WindowsFilePath.isLocalItem(local) else { return nil }
        return .resource(path: local, index: index)
    }

    private static func edge(_ size: CGSize) -> CGFloat? {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        return max(size.width, size.height)
    }

    private func image(_ source: WindowsIconSource, edge: CGFloat) -> PlatformImage? {
        let list: WindowsIconList
        switch edge {
        case ...16: list = .small
        case ...32: list = .large
        case ...48: list = .extraLarge
        default: list = .jumbo
        }
        lock.lock()
        let cached = last
        lock.unlock()
        let images: [PlatformImage]
        if let cached, cached.list == list, cached.source.matchesCacheEntry(source) {
            images = cached.images
        } else {
            images = shell.rasters(for: source, list: list)
            guard !images.isEmpty else { return nil }
            var entry: (source: WindowsIconSource, list: WindowsIconList, images: [PlatformImage])? = (source, list, images)
            lock.lock()
            swap(&last, &entry)
            lock.unlock()
            withExtendedLifetime(entry) {}
        }
        return images.min { lhs, rhs in
            let a = max(lhs.width, lhs.height)
            let b = max(rhs.width, rhs.height)
            return (abs(CGFloat(a) - edge), -a) < (abs(CGFloat(b) - edge), -b)
        }
    }
}
