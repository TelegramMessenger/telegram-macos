public enum SHA512Digest {
    public static func hash(_ message: [UInt8]) -> [UInt8] {
        DigestStep.hash.answer([message[...]], count: 64)!
    }
}
