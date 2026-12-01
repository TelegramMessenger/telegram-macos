import Cocoa
import SwiftSignalKit
import TGUIKit

private enum MimeTableColumn {
    case fileExtension
    case mimeType
}

private func loadMimeTable(keyedBy key: MimeTableColumn) -> [String: String] {
    guard let path = Bundle.main.path(forResource: "mime-types", ofType: "txt"), let content = FileManager.default.contents(atPath: path) else {
        return [:]
    }
    var table: [String: String] = [:]
    for line in content.split(whereSeparator: { $0 >= 0x0A && $0 <= 0x0D }) {
        let parts = line.split(separator: 0x3A, omittingEmptySubsequences: false)
        guard parts.count == 2 else {
            continue
        }
        let fileExtension = String(decoding: parts[0], as: UTF8.self)
        let mimeType = String(decoding: parts[1], as: UTF8.self)
        switch key {
        case .fileExtension:
            table[fileExtension] = mimeType
        case .mimeType:
            table[mimeType] = fileExtension
        }
    }
    return table
}

private let mimeTypeByExtension: [String: String] = loadMimeTable(keyedBy: .fileExtension)
private let extensionByMimeType: [String: String] = loadMimeTable(keyedBy: .mimeType)

public func resourceType(mimeType:String? = nil, orExt:String? = nil) -> Signal<String?, NoError> {
    
    
    assert(mimeType != nil || orExt != nil)
    assert((mimeType != nil && orExt == nil) || (mimeType == nil && orExt != nil))
    
    return Signal<String?, NoError> { (subscriber) -> Disposable in
        
        var result:String?
        
        if let mimeType = mimeType {
            result = extensionByMimeType[mimeType]
        } else if let orExt = orExt {
            result = mimeTypeByExtension[orExt.lowercased()]
        }
        
        subscriber.putNext(result)
        subscriber.putCompletion()
        
        return EmptyDisposable
        
    } |> runOn(Queue.mainQueue())
}

public func MIMEType(_ path: String, isExt: Bool = false) -> String {
    let fileExtension = isExt ? path.lowercased() : path.nsstring.pathExtension.lowercased()
    if !fileExtension.isEmpty {
        if let ext = mimeTypeByExtension[fileExtension] {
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
    if let ext = extensionByMimeType[mimeType] {
        return ext
    }
    return nil
}

public let voiceMime = "audio/ogg"