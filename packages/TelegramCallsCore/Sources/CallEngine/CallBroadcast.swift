import CallParts
import CCallEngine

public extension GroupCallInstance {
    static var broadcastTime: Double { call_engine_broadcast_now() }

    func setBroadcastPlaying(_ isPlaying: Bool) { call_engine_broadcast_set_playing(id, isPlaying) }
    func playBroadcast(from timestamp: Int64, at time: Double, offset: Int) { call_engine_broadcast_play(id, timestamp, time, Int32(clamping: offset)) }

    func addBroadcast(_ sound: CallSound, at timestamp: Int64) {
        for voice in sound.voices { call_engine_broadcast_add_voice(id, voice.source, voice.start, [UInt8](voice.samples), voice.samples.count) }
        call_engine_broadcast_add_sound(id, timestamp)
    }

    func addBroadcast(_ film: CallFilm, of endpointId: String, at timestamp: Int64) {
        guard let codec = CallEngineCodec(rawValue: Int32(film.codec.rawValue)) else { return }
        for frame in film.frames { call_engine_broadcast_add_frame(id, Int64(frame.microseconds), frame.isKey, [UInt8](frame.bytes), frame.bytes.count) }
        call_engine_broadcast_add_film(id, endpointId, timestamp, CallEngineFilm(codec: codec, width: Int32(film.width), height: Int32(film.height), rotation: film.rotation))
    }
}
