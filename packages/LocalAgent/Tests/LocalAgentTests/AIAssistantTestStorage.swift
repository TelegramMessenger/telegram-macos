import Foundation
@testable import LocalAgent

enum AIAssistantTestStorage {
    @discardableResult
    static func configure(_ directory: URL) -> URL {
        AIAssistantStorageLog.setSink { _ in }
        AIAssistantEncryptedStorage.configure(rootDirectory: directory, key: Data(repeating: 0x31, count: 32), legacyPreferences: nil)
        AIAssistantEncryptedStorage.setLocked(false)
        return directory
    }
}

extension Data {
    init(assistantContentsOf file: URL) throws {
        self = try AIAssistantEncryptedStorage.read(from: file)
    }

    func writeAssistantFixture(to file: URL) throws {
        try AIAssistantEncryptedStorage.write(self, to: file)
    }
}

extension String {
    init(assistantContentsOf file: URL, encoding: String.Encoding) throws {
        let data = try AIAssistantEncryptedStorage.read(from: file)
        guard let string = String(data: data, encoding: encoding) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        self = string
    }
}
