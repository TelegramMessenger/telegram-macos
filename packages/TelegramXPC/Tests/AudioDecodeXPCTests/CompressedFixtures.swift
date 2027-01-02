import Foundation

enum CompressedFiles {
    private static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
    static let aacStereoM4A = try! Data(contentsOf: folder.appendingPathComponent("aacStereoM4A.m4a"))
    static let alacMonoM4A = try! Data(contentsOf: folder.appendingPathComponent("alacMonoM4A.m4a"))
    static let monoADTS = try! Data(contentsOf: folder.appendingPathComponent("monoADTS.aac"))
    static let pcmMonoCAF = try! Data(contentsOf: folder.appendingPathComponent("pcmMonoCAF.caf"))
    static let alacStereoCAF = try! Data(contentsOf: folder.appendingPathComponent("alacStereoCAF.caf"))

    static var longStream: Data {
        var data = Data()
        for _ in 0..<200 { data.append(monoADTS) }
        return data
    }
}
