import Postbox
import TelegramCore

public enum AudioPlayerListSource {
    case chat(PeerId, MessageIndex, [Message])
    case profile(EnginePeer, TelegramMediaFile, ProfileSavedMusicContext.State?, ProfileSavedMusicContext)
}
