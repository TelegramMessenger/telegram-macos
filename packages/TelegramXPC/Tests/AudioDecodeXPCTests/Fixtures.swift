import Foundation

enum Fixtures {
    #if !os(macOS)
    static let wav = wavHeader(rate: 44100, dataBytes: 44100) + Data((0..<44100).map { UInt8(truncatingIfNeeded: $0 &* 31) })
    #endif

    static func wavHeader(format: UInt16 = 1, channels: UInt16 = 1, rate: UInt32 = 8000, bits: UInt16 = 16, dataBytes: UInt32) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { d.append(Data(bytes: [v.littleEndian], count: 4)) }
        func u16(_ v: UInt16) { d.append(Data(bytes: [v.littleEndian], count: 2)) }
        let align = channels * max(1, bits / 8)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 &+ dataBytes); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(format); u16(channels); u32(rate); u32(rate &* UInt32(align)); u16(align); u16(bits)
        d.append(contentsOf: Array("data".utf8)); u32(dataBytes)
        return d
    }
}
