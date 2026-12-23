import Foundation
import ImageDecodeIsolated
import PlatformServices

public final class ImageDecodeHelperCore {
    public typealias Decoder = (_ input: Data, _ seconds: Double) -> DecodedImage?

    public typealias PhotoEncoder = (_ input: Data, _ maximumEdge: Int) -> Result<EncodedPhoto, IsolatedFailureCode>

    private let decoder: Decoder
    private let photo: PhotoEncoder

    public init(decoder: @escaping Decoder, photo: @escaping PhotoEncoder = { _, _ in .failure(.unsupportedInput) }) {
        self.decoder = decoder
        self.photo = photo
    }

    public func answer(_ request: IsolatedHelperRequest, isCancelled: () -> Bool = { false }) -> Result<Data, IsolatedFailureCode> {
        if request.operation == .photoEncode {
            guard let wanted = PhotoRequest(request.payload) else { return .failure(.malformedInput) }
            return photo(wanted.input, wanted.maximumEdge).map { $0.encode() }
        }
        guard request.operation == .imageDecode, let decode = ImageDecodeRequest(request.payload) else { return .failure(.malformedInput) }
        guard let image = decoder(decode.input, Double(decode.frameMilliseconds) / 1000) else { return .failure(.unsupportedInput) }
        if isCancelled() { return .failure(.cancelled) }
        return .success(ImageDecodeReply.encode(Self.fitted(image, maximumEdge: decode.maximumEdge)))
    }

    public static func fitted(_ image: DecodedImage, maximumEdge: Int) -> DecodedImage {
        let longest = max(image.width, image.height)
        guard maximumEdge > 0, longest > maximumEdge else { return image }
        let width = max(1, image.width * maximumEdge / longest), height = max(1, image.height * maximumEdge / longest)
        let source = image.pixels, sourceRow = image.width * 4
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        var sums = [Int](repeating: 0, count: width * 4)
        for y in 0 ..< height {
            let top = y * image.height / height, bottom = max(top + 1, (y + 1) * image.height / height)
            for index in sums.indices { sums[index] = 0 }
            var counts = [Int](repeating: 0, count: width)
            for x in 0 ..< width {
                let left = x * image.width / width, right = max(left + 1, (x + 1) * image.width / width)
                counts[x] = (right - left) * (bottom - top)
                for row in top ..< bottom {
                    var offset = row * sourceRow + left * 4
                    for _ in left ..< right {
                        sums[x * 4] += Int(source[offset])
                        sums[x * 4 + 1] += Int(source[offset + 1])
                        sums[x * 4 + 2] += Int(source[offset + 2])
                        sums[x * 4 + 3] += Int(source[offset + 3])
                        offset += 4
                    }
                }
            }
            let start = y * width * 4
            for x in 0 ..< width {
                let count = counts[x]
                for channel in 0 ..< 4 {
                    pixels[start + x * 4 + channel] = UInt8((sums[x * 4 + channel] + count / 2) / count)
                }
            }
        }
        return DecodedImage(width: width, height: height, pixels: pixels) ?? image
    }
}
