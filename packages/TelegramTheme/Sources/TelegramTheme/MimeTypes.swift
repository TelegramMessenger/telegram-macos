import Foundation
import SwiftSignalKit
import PlatformServices

private struct MimeTables {
    let byExtension: [String: String]
    let byMimeType: [String: String]
}

private let unknownMimeType = "application/octet-stream"
private let _mimeTypesFileURL = Atomic<URL?>(value: nil)
private let _mimeTables = Atomic<MimeTables?>(value: nil)

public func setMimeTypesFileURL(_ url: URL?) {
    _ = _mimeTypesFileURL.swap(url)
    _ = _mimeTables.swap(nil)
}

private func loadMimeTables() -> MimeTables {
    let path = Bundle.main.path(forResource: "mime-types", ofType: "txt") ?? _mimeTypesFileURL.with { $0?.path }
    guard let path, let content = FileManager.default.contents(atPath: path) else {
        return MimeTables(byExtension: [:], byMimeType: [:])
    }
    let lines = Array(content).split(whereSeparator: { $0 >= 0x0A && $0 <= 0x0D })
    var byExtension = [String: String](minimumCapacity: lines.count)
    var byMimeType = [String: String](minimumCapacity: lines.count)
    for line in lines {
        guard let separator = line.firstIndex(of: 0x3A) else {
            continue
        }
        let typeBytes = line[(separator + 1)...]
        guard !typeBytes.contains(0x3A) else {
            continue
        }
        let fileExtension = String(decoding: line[..<separator], as: UTF8.self)
        let mimeType = String(decoding: typeBytes, as: UTF8.self)
        if byMimeType.updateValue(fileExtension, forKey: mimeType) != nil,
           let index = byMimeType.index(forKey: mimeType),
           byMimeType[index].key.utf8.elementsEqual(mimeType.utf8) {
            byExtension[fileExtension] = byMimeType[index].key
        } else {
            byExtension[fileExtension] = mimeType
        }
    }
    return MimeTables(byExtension: byExtension, byMimeType: byMimeType)
}

private func mimeTables() -> MimeTables {
    if let cached = _mimeTables.with({ $0 }) {
        return cached
    }
    let loaded = loadMimeTables()
    return _mimeTables.modify { $0 ?? loaded } ?? loaded
}

public func resourceType(mimeType: String) -> Signal<String?, NoError> {
    return Signal<String?, NoError> { subscriber in
        subscriber.putNext(fileExt(mimeType))
        subscriber.putCompletion()
        return EmptyDisposable
    } |> runOn(Queue.mainQueue())
}

public func MIMEType(_ path: String, isExt: Bool = false) -> String {
    let fileExtension = isExt ? path.lowercased() : path.pathWithSingleSlashes.pathExtension.lowercased()
    guard !fileExtension.isEmpty else {
        return !isExt && path.isDirectory ? "application/zip" : unknownMimeType
    }
    if let type = mimeTables().byExtension[fileExtension] {
        return type
    }
    let identifier = UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension, fileExtension as CFString, nil)
    guard let uti = identifier?.takeRetainedValue(),
          let mimeType = UTTypeCopyPreferredTagWithClass(uti, kUTTagClassMIMEType)?.takeRetainedValue() else {
        return unknownMimeType
    }
    return mimeType as String
}

public func fileExt(_ mimeType: String) -> String? {
    return mimeType == unknownMimeType ? nil : mimeTables().byMimeType[mimeType]
}

public let voiceMime = "audio/ogg"