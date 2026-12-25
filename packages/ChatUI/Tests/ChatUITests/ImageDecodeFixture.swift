import ImageDecodeServer
import ImageDecodeXPC
import XCTest

extension XCTestCase {
    func installImageDecodeFixture() {
        let service = ImageDecodeService.headless(), previous = ImageDecodeClient.shared
        ImageDecodeClient.install(ImageDecodeClient { service })
        addTeardownBlock { ImageDecodeClient.install(previous) }
    }
}
