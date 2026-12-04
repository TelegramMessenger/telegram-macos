import Cocoa
import SwiftSignalKit
import TGUIKit

private struct MimeTables {
    let byExtension: [String: String]
    let byMimeType: [String: String]
}

private let _mimeTypesFileURL = Atomic<URL?>(value: nil)
private let _mimeTables = Atomic<MimeTables?>(value: nil)

public func setMimeTypesFileURL(_ url: URL?) {
    _ = _mimeTypesFileURL.swap(url)
    _ = _mimeTables.swap(nil)
}

private func resolveMimeTypesPath() -> String? {
    if let path = Bundle.main.path(forResource: "mime-types", ofType: "txt") {
        return path
    }
    return _mimeTypesFileURL.with { $0?.path }
}

private func loadMimeTables() -> MimeTables {
    guard let path = resolveMimeTypesPath(), let content = FileManager.default.contents(atPath: path) else {
        return MimeTables(byExtension: [:], byMimeType: [:])
    }
    var byExtension: [String: String] = [:]
    var byMimeType: [String: String] = [:]
    for line in content.split(whereSeparator: { $0 >= 0x0A && $0 <= 0x0D }) {
        let parts = line.split(separator: 0x3A, omittingEmptySubsequences: false)
        guard parts.count == 2 else {
            continue
        }
        let fileExtension = String(decoding: parts[0], as: UTF8.self)
        let mimeType = String(decoding: parts[1], as: UTF8.self)
        byExtension[fileExtension] = mimeType
        byMimeType[mimeType] = fileExtension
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

public func resourceType(mimeType:String? = nil, orExt:String? = nil) -> Signal<String?, NoError> {
    
    
    assert(mimeType != nil || orExt != nil)
    assert((mimeType != nil && orExt == nil) || (mimeType == nil && orExt != nil))
    
    return Signal<String?, NoError> { (subscriber) -> Disposable in
        
        var result:String?
        let tables = mimeTables()
        
        if let mimeType = mimeType {
            result = tables.byMimeType[mimeType]
        } else if let orExt = orExt {
            result = tables.byExtension[orExt.lowercased()]
        }
        
        subscriber.putNext(result)
        subscriber.putCompletion()
        
        return EmptyDisposable
        
    } |> runOn(Queue.mainQueue())
}

public func MIMEType(_ path: String, isExt: Bool = false) -> String {
    let fileExtension = isExt ? path.lowercased() : path.nsstring.pathExtension.lowercased()
    if !fileExtension.isEmpty {
        if let ext = mimeTables().byExtension[fileExtension] {
            return ext
        } else {
            if !fileExtension.isEmpty {
                let UTIRef = UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension, fileExtension as CFString, nil)
                let UTI = UTIRef?.takeRetainedValue()
                if let UTI = UTI {
                    let MIMETypeRef = UTTypeCopyPreferredTagWithClass(UTI, kUTTagClassMIMEType)
                    if MIMETypeRef != nil
                    {
                        let MIMEType = MIMETypeRef?.takeRetainedValue()
                        return MIMEType as String? ?? "application/octet-stream"
                    }
                }
                
            }
            return "application/octet-stream"
        }
    } else {
        return !isExt && path.isDirectory ? "application/zip" : "application/octet-stream"
    }
    
}

public func fileExt(_ mimeType: String) -> String? {
    if let ext = mimeTables().byMimeType[mimeType] {
        return ext
    }
    return nil
}

public let voiceMime = "audio/ogg"