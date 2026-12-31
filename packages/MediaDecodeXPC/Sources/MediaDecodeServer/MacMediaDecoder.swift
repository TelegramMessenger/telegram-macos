import Foundation
import MacVideoPixels
import MediaDecodeFFmpeg
import MediaDecodeXPC

typealias MediaDecodeServerDecoder = MacMediaDecoder

extension MDDecodedFrame: MediaDecodeServerFrame {}

final class MacMediaDecoder {
    static let opensWithFirstFrame = true

    private(set) var frame = MDDecodedFrame()
    private(set) var picture: (surface: MediaDecodeSurface, release: () -> Void)?
    private var decoder: OpaquePointer?
    private var isPending = false
    private var isMaterialized = false
    private var pictureBytes = 0

    var info: MDMediaInfo { MDDecoderGetInfo(decoder) }

    static func write(_ bytes: Data, to sink: OpaquePointer) -> Int32 { MDInputSinkWrite(sink, bytes as CFData, 0, Int32(bytes.count)) }

    func open(_ stream: MediaDecodeHelperStream, hardware: Bool, ignoreEditList: Bool, editPixels _: Int32) -> Bool {
        let context = MDSessionContext(stream.token)
        decoder = MDDecoderOpenInputWithBudget(context, stream.size, MediaDecodeHelperStream.read, !stream.kind.isAudio, hardware, ignoreEditList, context, { context, bytes in
            guard bytes > 0, let stream = MediaDecodeHelperStream.of(MDSessionToken(context)) else { return false }
            return stream.decoder.resizeWorking(Int(bytes), stream)
        })
        guard let decoder else { return false }
        MDDecoderSetOutputBudget(decoder, context, { context, surface, bytes in
            guard bytes > 0, bytes <= MediaDecodeLimits.maximumSurfaceBytes, let stream = MediaDecodeHelperStream.of(MDSessionToken(context)) else { return false }
            stream.decoder.materialize(stream)
            return surface == 0 ? stream.budget.reserveAllocation(owner: stream.owner, bytes: Int(bytes)) : stream.budget.reserve(owner: stream.owner, surface: surface, bytes: Int(bytes))
        }, { context, surface in
            guard let stream = MediaDecodeHelperStream.of(MDSessionToken(context)) else { return }
            surface == 0 ? stream.budget.releaseAllocation(owner: stream.owner) : stream.budget.release(owner: stream.owner, surface: surface)
        })
        return true
    }

    func answer(_ stream: MediaDecodeHelperStream) -> MediaDecodeAnswer? {
        guard case let .picture(width, height) = stream.kind else { return nil }
        pictureBytes = width * height * 8
        guard let decoder = MDDecoderOpenThumbnailInputWithBudget(MDSessionContext(stream.token), stream.size, MediaDecodeHelperStream.read, { context, bytes in
            guard let stream = MediaDecodeHelperStream.of(MDSessionToken(context)), stream.reservePicture(Int(bytes) + stream.decoder.pictureBytes) else { return false }
            stream.budget.materializeWorking(owner: stream.owner)
            return true
        }) else { return nil }
        return MediaDecodeThumbnail.firstFrame(decoder, maximumSize: CGSize(width: width, height: height))
    }

    func read(_ stream: MediaDecodeHelperStream) -> MediaDecodeReply.Status {
        let status = MediaDecodeReply.Status(decoded: isPending ? Int32(MDDecodeFrame) : MDDecoderRead(decoder, &frame))
        isPending = false
        guard status == .frame, !stream.kind.isAudio else { return status }
        guard let pixels = (frame.pixelBuffer?.takeUnretainedValue()).map(MacVideoPixels.init), let (surface, identifier) = pixels.surface,
              MediaDecodeLimits.validSurface(surface) else { return .rejected }
        let budget = stream.budget, owner = stream.owner
        guard budget.reserve(owner: owner, surface: identifier, bytes: surface.allocationSize) else {
            isPending = true
            return .busy
        }
        picture = (surface, { withExtendedLifetime(pixels) { budget.release(owner: owner, surface: identifier) } })
        return .frame
    }

    func sound() -> Data? { frame.pixelBuffer == nil ? MDDecodedFrameCopyAudio(&frame) as Data? : nil }

    func endFrame() {
        picture = nil
        if !isPending { MDDecodedFrameRelease(&frame) }
    }

    func seek(_ value: Int64, _ timescale: Int32) -> Bool {
        isPending = false
        endFrame()
        return MDDecoderSeek(decoder, value, timescale)
    }

    func close() {
        isPending = false
        endFrame()
        MDDecoderClose(decoder)
        decoder = nil
    }

    private func resizeWorking(_ bytes: Int, _ stream: MediaDecodeHelperStream) -> Bool {
        guard stream.budget.resizeWorking(owner: stream.owner, bytes: bytes, outputHeadroom: Int(MDDecoderReservingOutputBytes())) else {
            stream.isRefusedMemory = true
            return false
        }
        isMaterialized = false
        materialize(stream)
        return true
    }

    private func materialize(_ stream: MediaDecodeHelperStream) {
        guard !isMaterialized else { return }
        isMaterialized = true
        stream.budget.materializeWorking(owner: stream.owner)
    }
}
