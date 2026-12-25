import Foundation
import ImageDecodeIsolated
import PlatformServices

public final class ImageDecodeHelperCore {
    public typealias Decoder = (ImageDecodeRequest) -> DecodedImage?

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
        if request.operation == .qrCodes { return qrCodes(in: request.payload, isCancelled: isCancelled) }
        guard request.operation == .imageDecode, let decode = ImageDecodeRequest(request.payload) else { return .failure(.malformedInput) }
        if isCancelled() { return .failure(.cancelled) }
        guard decode.matchesFormat, let image = decoder(decode), decode.accepts(frameCount: image.frameCount) else { return .failure(.unsupportedInput) }
        if isCancelled() { return .failure(.cancelled) }
        return .success(ImageDecodeReply.encode(Self.fitted(image, maximumEdge: decode.maximumEdge)))
    }

    private func qrCodes(in input: Data, isCancelled: () -> Bool) -> Result<Data, IsolatedFailureCode> {
        guard let decode = ImageDecodeRequest(input: input, maximumEdge: ImageDecodeRequest.maximumEdge) else { return .failure(.malformedInput) }
        guard !isCancelled() else { return .failure(.cancelled) }
        guard let image = decoder(decode),
              let picture = PlatformImage(width: image.width, height: image.height, scale: 1, pixels: PlatformPixels(premultipliedRGBA: Data(image.pixels), colorSpace: .sRGB))
        else { return .failure(.unsupportedInput) }
        guard !isCancelled() else { return .failure(.cancelled) }
        return .success(QRCodeReply.encode(Platform.current.qrCodes.codes(in: picture)))
    }

    public static func fitted(_ image: DecodedImage, maximumEdge: Int) -> DecodedImage {
        let longest = max(image.width, image.height)
        guard maximumEdge > 0, longest > maximumEdge else { return image }
        let width = max(1, image.width * maximumEdge / longest), height = max(1, image.height * maximumEdge / longest)
        let pixels = PlatformPixels.averaged(image.pixels, from: (image.width, image.height), to: (width, height), rounded: true)
        return DecodedImage(width: width, height: height, pixels: pixels, frameCount: image.frameCount) ?? image
    }
}

private extension ImageDecodeRequest {
    var matchesFormat: Bool {
        if format != .automatic, input.dropFirst(4).starts(with: "ftyp".utf8) { return false }
        switch format {
        case .automatic: return true
        case .jpeg: return input.starts(with: [0xff, 0xd8, 0xff])
        case .png: return input.starts(with: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
        case .webP: return input.starts(with: "RIFF".utf8) && input.dropFirst(8).starts(with: "WEBP".utf8)
        case .gif: return input.starts(with: "GIF87a".utf8) || input.starts(with: "GIF89a".utf8)
        }
    }
}
