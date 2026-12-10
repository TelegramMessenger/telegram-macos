from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[3]
LAB = ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeLab'


def generated():
    source = (ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/IsolatedMediaInput.swift').read_text()
    reader = source[source.index('public final class IsolatedMediaFileInput'):source.index('public final class IsolatedMediaResourceInput')]
    wrapper = source[source.index('public func openIsolatedMedia'):source.index('public func isolatedMediaPreparedImage')]
    wrapper = wrapper.replace('public func openIsolatedMedia(', 'func mediaLabOpenIsolatedMedia(client: MediaDecodeClient, ').replace('MediaDecodeClient.shared', 'client')
    thumbnail = source[source.index('public func isolatedMediaThumbnail'):].split('    return Signal { subscriber in\n', 1)[1].rsplit('\n    }\n}', 1)[0]
    thumbnail = thumbnail.replace('MediaDecodeClient.shared', 'client').replace('subscriber.putNext', 'completion').replace('; subscriber.putCompletion()', '').replace('                    subscriber.putCompletion()\n', '').replace('return ActionDisposable {', 'return {')
    return 'import Foundation\nimport Darwin\nimport CommonCrypto\nimport CoreVideo\nimport CoreImage\nimport MediaDecodeXPC\n#if canImport(Postbox)\nimport Postbox\n' + reader + wrapper + '''#else
func mediaLabOpenIsolatedMedia(client: MediaDecodeClient, path: String, audio: Bool, hardware: Bool = true, ignoreEditList: Bool = false, prefetchVideo: Bool = false, completion: @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) {
    completion(.failure(.unavailable))
}
#endif
#if canImport(SwiftSignalKit)
import SwiftSignalKit
#endif
func mediaLabRequestThumbnail(client: MediaDecodeClient, path: String, identity: String? = nil, sourceSize: ((CGSize) -> Void)? = nil, completion: @escaping (CGImage?) -> Void) -> () -> Void {
    #if canImport(Postbox) && canImport(SwiftSignalKit)
    let maximumSize = CGSize(width: 800, height: 800)
''' + thumbnail + '''
    #else
    completion(nil)
    return {}
    #endif
}
'''


if __name__ == '__main__':
    path = LAB / 'WebMInput.swift'
    expected = generated()
    if sys.argv[1:] == ['--check']:
        if not path.exists() or path.read_text() != expected:
            raise SystemExit('WebM lab input differs from production; run prepare_input.py')
    elif not sys.argv[1:]:
        path.write_text(expected)
    else:
        raise SystemExit('Usage: prepare_input.py [--check]')
