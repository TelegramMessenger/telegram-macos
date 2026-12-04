import Foundation

enum LoomTelegramResources {
    static let bundle: Bundle = Bundle.main.resourceURL.flatMap { Bundle(url: $0.appendingPathComponent("LoomTelegram_LoomTelegram.bundle")) } ?? Bundle.module
}
