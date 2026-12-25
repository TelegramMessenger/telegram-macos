struct TIFFCMYK {
    private let table: TIFFColorTable

    init?(_ bytes: ArraySlice<UInt8>, levels: Int) {
        let reader = TIFFProfile.Reader(Array(bytes))
        guard reader.text(36) == "acsp", reader.text(16) == "CMYK",
              let pcs = reader.text(20), pcs == "Lab " || pcs == "XYZ ",
              let size = reader.integer(0, 4), size >= 132, size <= bytes.count,
              let count = reader.integer(128, 4), count <= 256, 132 + count * 12 <= size,
              let intent = reader.integer(64, 4), intent <= 3,
              let tag = TIFFColorTable.selectTag(reader, count: count, intent: intent),
              let table = TIFFColorTable(reader: reader, size: size, count: count, pcs: pcs, intent: intent, inputChannels: 4, levels: levels, tag: tag) else { return nil }
        self.table = table
    }

    func color(_ cyan: Int, _ magenta: Int, _ yellow: Int, _ black: Int) -> SIMD3<UInt8> {
        table.color(cyan, magenta, yellow, black)
    }
}
