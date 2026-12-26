import Foundation

public func makePDF(pages: [(width: Int, height: Int, rgb: String)], encrypted: Bool = false) -> Data {
    var body = Data("%PDF-1.4\n".utf8)
    var offsets = [0]
    func appendObject(_ content: String) {
        offsets.append(body.count)
        body.append(Data("\(offsets.count - 1) 0 obj\n\(content)\nendobj\n".utf8))
    }
    let kids = (0 ..< pages.count).map { "\(3 + $0 * 2) 0 R" }.joined(separator: " ")
    appendObject("<< /Type /Catalog /Pages 2 0 R >>")
    appendObject("<< /Type /Pages /Kids [\(kids)] /Count \(pages.count) >>")
    for (index, page) in pages.enumerated() {
        let stream = "\(page.rgb) rg 0 0 \(page.width) \(page.height) re f"
        let contentNumber = 4 + index * 2
        appendObject("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 \(page.width) \(page.height)] /Contents \(contentNumber) 0 R >>")
        appendObject("<< /Length \(stream.utf8.count) >>\nstream\n\(stream)\nendstream")
    }
    let encryptClause: String
    if encrypted {
        let encryptNumber = offsets.count
        let padding = String(repeating: "0", count: 32)
        appendObject("<< /Filter /Standard /V 1 /R 2 /O (\(padding)) /U (\(padding)) /P -4 >>")
        encryptClause = " /Encrypt \(encryptNumber) 0 R"
    } else {
        encryptClause = ""
    }
    let xrefOffset = body.count
    body.append(Data("xref\n0 \(offsets.count)\n0000000000 65535 f \n".utf8))
    for offset in offsets.dropFirst() {
        body.append(Data(String(format: "%010d 00000 n \n", offset).utf8))
    }
    body.append(Data("trailer\n<< /Size \(offsets.count) /Root 1 0 R\(encryptClause) >>\nstartxref\n\(xrefOffset)\n%%EOF\n".utf8))
    return body
}
