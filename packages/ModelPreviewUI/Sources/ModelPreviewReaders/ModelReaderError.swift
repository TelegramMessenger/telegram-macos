public enum ModelReaderError: Error, Equatable {
    case unsupportedFormat
    case tooLarge
    case emptyModel
    case tooComplex
    case malformed
}
