import ImageDecodeHEIF
import ImageDecodeHEIFNative

public final class HEIFTileDecoder {
    private var configuration: [UInt8] = []
    private var decoder: OpaquePointer?

    public init() {}

    deinit { image_decode_heif_close(decoder) }

    public func decode(_ tile: HEIFTile) -> HEIFPlanes? {
        if decoder == nil || tile.configuration != configuration {
            image_decode_heif_close(decoder)
            decoder = image_decode_heif_open(tile.isAV1, tile.configuration, tile.configuration.count, Int64(tile.width + 128) * Int64(tile.height + 128))
            configuration = tile.configuration
        }
        var picture = ImageDecodeHEIFPicture()
        guard let decoder = decoder, image_decode_heif_decode(decoder, tile.data, tile.data.count, &picture) else { return nil }
        let chroma = Int(picture.chromaWidth) * Int(picture.chromaHeight)
        var luma = [UInt8](repeating: 0, count: Int(picture.width) * Int(picture.height))
        var blue = [UInt8](repeating: 0, count: chroma), red = blue
        guard image_decode_heif_copy(decoder, &luma, luma.count, &blue, blue.count, &red, red.count) else { return nil }
        return HEIFPlanes(width: Int(picture.width), height: Int(picture.height), chromaWidth: Int(picture.chromaWidth), chromaHeight: Int(picture.chromaHeight),
                          luma: luma, blue: blue, red: red, matrix: Int(picture.matrix), isFullRange: picture.fullRange)
    }
}
