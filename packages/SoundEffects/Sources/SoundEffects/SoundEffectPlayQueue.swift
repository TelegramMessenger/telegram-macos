import Foundation
import Postbox
import TelegramMediaResources
import TelegramCore
import TGUIKit

public final class SoundEffectPlay {
    private static var player: ((Postbox, TelegramMediaResource, Float) -> Void)?

    public static func installPlayer(_ handler: @escaping (Postbox, TelegramMediaResource, Float) -> Void) {
        player = handler
    }

    public static func play(postbox: Postbox, resource: TelegramMediaResource, volume: Float = 1.0) {
        player?(postbox, resource, volume)
    }
    
    public static func resource(name: String?, type: String = "mp3") -> TelegramMediaResource? {
        return bundledSoundResource(name: name, type: type)
    }
    
    public static func play(postbox: Postbox, path: String, volume: Float = 1.0) {
        let id = arc4random64()
        let resource = LocalFileReferenceMediaResource(localFilePath: path, randomId: id)
        play(postbox: postbox, resource: resource, volume: volume)
    }

    public static func play(postbox: Postbox, name: String?, type: String = "mp3", volume: Float = 1.0) {
        if let name = name, let filePath = Bundle.main.path(forResource: name, ofType: type) {
            let id = arc4random64()
            let resource = LocalFileReferenceMediaResource(localFilePath: filePath, randomId: id)
            play(postbox: postbox, resource: resource, volume: volume)
        }
    }
}
