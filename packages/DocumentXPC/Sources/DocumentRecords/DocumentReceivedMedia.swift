import Foundation

public enum DocumentReceivedMedia {
    private static let pdfSignature = Data([0x25, 0x50, 0x44, 0x46])

    public static func requiresPDFService(_ data: Data, isLocal: Bool) -> Bool {
        guard !isLocal else { return false }
        if data.prefix(7).range(of: pdfSignature) != nil { return true }
        let header = data.prefix(1024).drop { byte in
            byte == 0 || byte == 9 || byte == 10 || byte == 12 || byte == 13 || byte == 32
        }
        return header.starts(with: pdfSignature)
    }
}
