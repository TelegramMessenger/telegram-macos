import ImageDecodeHEIF
import ImageDecodeHEIFNative

public final class HEIFTileDecoder {
    private var opened: (configuration: [UInt8], isAV1: Bool, width: Int, height: Int)?
    private var decoder: OpaquePointer?

    public init() {}

    deinit { image_decode_heif_close(decoder) }

    public func decode(_ tile: HEIFTile) -> HEIFPlanes? {
        guard HEIFBitstream.holdsOnePicture(isAV1: tile.isAV1, configuration: tile.configuration, data: tile.data) else { return nil }
        let most = (width: HEIFTile.aligned(tile.width), height: HEIFTile.aligned(tile.height))
        if decoder == nil || opened.map({ $0 != (tile.configuration, tile.isAV1, tile.width, tile.height) }) ?? true {
            image_decode_heif_close(decoder)
            decoder = image_decode_heif_open(tile.isAV1, tile.configuration, tile.configuration.count, Int32(HEIFTile.largestCoded(tile.width)), Int32(HEIFTile.largestCoded(tile.height)))
            opened = (tile.configuration, tile.isAV1, tile.width, tile.height)
        }
        var picture = ImageDecodeHEIFPicture()
        guard let decoder = decoder, image_decode_heif_decode(decoder, tile.data, tile.data.count, &picture),
              (tile.width ... most.width).contains(Int(picture.width)), (tile.height ... most.height).contains(Int(picture.height)) else { return nil }
        var chromaWidth = 0, chromaHeight = 0
        if picture.chromaWidth > 0 {
            chromaWidth = picture.chromaWidth < picture.width ? (tile.width + 1) / 2 : tile.width
            chromaHeight = picture.chromaHeight < picture.height ? (tile.height + 1) / 2 : tile.height
        }
        var luma = [UInt8](repeating: 0, count: tile.width * tile.height)
        var blue = [UInt8](repeating: 0, count: chromaWidth * chromaHeight), red = blue
        guard image_decode_heif_copy(decoder, Int32(tile.width), Int32(tile.height), &luma, luma.count, &blue, blue.count, &red, red.count) else { return nil }
        return HEIFPlanes(width: tile.width, height: tile.height, chromaWidth: chromaWidth, chromaHeight: chromaHeight,
                          luma: luma, blue: blue, red: red, matrix: Int(picture.matrix), isFullRange: picture.fullRange)
    }
}
