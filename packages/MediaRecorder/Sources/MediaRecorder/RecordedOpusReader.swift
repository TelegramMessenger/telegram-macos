import OpusBinding

public final class RecordedOpusReader {
    private let reader: OggOpusReader

    public init?(path: String) {
        guard let reader = OggOpusReader(path: path) else { return nil }
        self.reader = reader
    }

    public func read(_ samples: inout [Int16]) -> Int {
        Int(reader.read(&samples, bufSize: Int32(samples.count)))
    }
}
