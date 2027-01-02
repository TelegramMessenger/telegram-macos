public enum ModelReaderError: UInt8, Error, Equatable {
    case unsupportedFormat = 0
    case tooLarge = 1
    case emptyModel = 2
    case tooComplex = 3
    case malformed = 4
}
