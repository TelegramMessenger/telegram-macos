import Foundation
import Postbox
import TelegramCore
import TelegramMediaPlayer
import FoundationUtils

public final class SoundEffectPlay {
    private static var players: [String: MediaPlayer] = [:]

    public static func play(postbox: Postbox, resource: TelegramMediaResource, volume: Float = 1.0) {
        let player = MediaPlayer(postbox: postbox, userLocation: .other, userContentType: .other, reference: .standalone(resource: resource), streamable: false, video: false, preferSoftwareDecoding: false, enableSound: true, volume: cbrt(volume), fetchAutomatically: true)
        players[resource.id.stringRepresentation] = player
        player.play()
        player.actionAtEnd = .action({
            DispatchQueue.main.async { players.removeValue(forKey: resource.id.stringRepresentation) }
        })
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
