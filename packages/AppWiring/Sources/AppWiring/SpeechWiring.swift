import Foundation
import OnDeviceSpeech
import SwiftSignalKit
import TelegramContext

public extension SharedAccountCore {
    func connectSpeech(in folder: URL? = nil) {
        if let folder { SpeechModels.folder = folder.appendingPathComponent("speech") }
        SpeechModels.shared.bind(accounts: activeAccounts |> map { primary, accounts, _ in
            if let primary, !primary.testingEnvironment { return primary }
            return accounts.lazy.map { $0.1 }.first { !$0.testingEnvironment }
        })
    }
}
