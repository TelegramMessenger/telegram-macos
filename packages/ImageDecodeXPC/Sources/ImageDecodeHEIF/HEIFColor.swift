struct HEIFColor {
    private(set) var primaries: Int?
    private(set) var matrix: Int?
    private(set) var isFullRange: Bool?
    private(set) var profile: Range<Int>?

    mutating func read(_ bytes: [UInt8], _ properties: [HEIFBox]) {
        for property in properties where property.kind == HEIFBox.code("colr") {
            var fields = HEIFFields(bytes, property.body)
            switch fields.code() {
            case HEIFBox.code("nclx")?:
                guard primaries == nil, let first = fields.number(2), fields.number(2) != nil, let third = fields.number(2), let range = fields.number(1) else { continue }
                (primaries, matrix, isFullRange) = (first, third, range & 0x80 != 0)
            case HEIFBox.code("prof")?, HEIFBox.code("rICC")?:
                profile = profile ?? fields.rest
            default:
                continue
            }
        }
    }
}
