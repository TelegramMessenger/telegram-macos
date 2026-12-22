import DocumentRecords

public enum DocumentRecognitionPreview {
    public static func recognize(preferred: () throws -> [DocumentRecognition]?, fallback: () throws -> [DocumentRecognition]?) -> DocumentPreviewReply<[DocumentRecognition]> {
        var rejected = false
        func attempt(_ body: () throws -> [DocumentRecognition]?) -> [DocumentRecognition]? {
            do {
                let result = try body()
                rejected = rejected || result == nil
                return result
            } catch { return nil }
        }
        if let result = attempt(preferred) ?? attempt(fallback) { return .value(result) }
        return rejected ? .rejected : .unavailable
    }

    public static func collect<Text, Code>(text: [Text]?, codes: [Code], textRecord: (Text) -> DocumentRecognition?, codeRecord: (Code) -> DocumentRecognition?) -> [DocumentRecognition]? {
        guard let text, text.count <= DocumentLimits.maximumObservations else { return nil }
        var result = text.compactMap(textRecord)
        for code in codes {
            guard result.count < DocumentLimits.maximumObservations else { return nil }
            if let record = codeRecord(code) { result.append(record) }
        }
        return result.allSatisfy(\.isValid) ? result : nil
    }
}
