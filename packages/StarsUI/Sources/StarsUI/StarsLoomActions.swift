import InlineStickerLayer
import LoomUI

func playingStickerRequest(_ sticker: InlineStickerItemLayer) -> LoomImageRequest {
    var holder: InlineStickerItemLayer? = sticker
    holder?.isPlayable = true
    return LoomImageRequest {
        holder = nil
    }
}
