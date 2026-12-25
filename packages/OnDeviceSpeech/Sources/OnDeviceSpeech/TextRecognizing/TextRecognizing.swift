#if os(macOS)
import MacPixels
#else
import Colors
#endif
import DocumentXPC; import LoomCore; import LoomGeometry; import PlatformServices; import TextDetection
import SwiftSignalKit
import Foundation
import Postbox
import TelegramCore


@available(macOS 10.15, *)
extension TextRecognizing {
    private static func coordinate(_ text: String) -> CGFloat {
        Float(text).map(CGFloat.init) ?? 0
    }
    private static func point(_ point: Point) -> CGPoint {
        CGPoint(x: point.x, y: point.y)
    }

    public struct Point : Codable, Equatable {
        let _x: String
        let _y: String
        init(_ point: CGPoint) {
            self._x = "\((point.x))"
            self._y = "\((point.y))"
        }
        var x: CGFloat { TextRecognizing.coordinate(_x) }
        var y: CGFloat { TextRecognizing.coordinate(_y) }
    }
    public struct Size : Codable, Equatable {
        let _width: String
        let _height: String
        init(_ size: CGSize) {
            self._width = "\(size.width)"
            self._height = "\(size.height)"
        }
        var width: CGFloat { TextRecognizing.coordinate(_width) }
        var height: CGFloat { TextRecognizing.coordinate(_height) }
    }
    public struct Rect : Codable, Equatable {
        let origin: Point
        let size: Size
        init(_ rect: CGRect) {
            self.origin = Point(rect.origin)
            self.size = Size(rect.size)
        }
    }

    
    private static let queue = Queue(name: "org.telegram.Vision", qos: .background)
    static var documentClient = DocumentClient.shared
    #if os(macOS)
    static var asksForCodesAlone = false
    #else
    static var asksForCodesAlone = true
    #endif
    private enum RecognitionPhase { case pending, completed, cancelled }
    public enum Error : Equatable {
        case generic
    }
    
    public enum TranslateResult : Equatable {
        public struct Value : Equatable {
            public let text: String
            let detected: Result.Detected
            public init(text: String, detected: Result.Detected) {
                self.text = text
                self.detected = detected
            }
        }
        case progress(Result)
        case success(translated: [Value], original: Result)
    }
    
    public enum Result : Equatable {
        
        public struct Detected : Codable, Equatable {
            public var text: String
            public var language: String?
            
            fileprivate let _topLeft: Point
            fileprivate let _topRight: Point
            fileprivate let _bottomLeft: Point
            fileprivate let _bottomRight: Point
            fileprivate let _boundingBox: Rect
            
            public var topLeft: CGPoint { TextRecognizing.point(_topLeft) }
            public var topRight: CGPoint { TextRecognizing.point(_topRight) }
            public var bottomLeft: CGPoint { TextRecognizing.point(_bottomLeft) }
            public var bottomRight: CGPoint { TextRecognizing.point(_bottomRight) }
            public var boundingBox: CGRect {
                CGRect(origin: TextRecognizing.point(_boundingBox.origin), size: CGSize(width: _boundingBox.size.width, height: _boundingBox.size.height))
            }
            public var rotationAngle: CGFloat {
                let deltaX = topRight.x - topLeft.x
                let deltaY = topRight.y - topLeft.y
                let rotation = atan2(deltaY, deltaX)
                if rotation > 0.03 {
                    return rotation
                } else {
                    return 0
                }
            }
            
            public var frameRect: CGRect {
                let width = distance(from: topLeft, to: topRight)
                let height = distance(from: topLeft, to: bottomLeft)
                
                let centerX = (topLeft.x + topRight.x + bottomLeft.x + bottomRight.x) / 4
                let centerY = (topLeft.y + topRight.y + bottomLeft.y + bottomRight.y) / 4
                let center = CGPoint(x: centerX, y: centerY)

                let originX = center.x - width / 2
                let originY = center.y - height / 2
                return CGRect(x: originX, y: originY, width: width, height: height)
            }

            private func distance(from point1: CGPoint, to point2: CGPoint) -> CGFloat {
                let dx = point2.x - point1.x
                let dy = point2.y - point1.y
                return sqrt(dx * dx + dy * dy)
            }
        }
        public struct Barcode : Codable, Equatable {
            public let payload: String

            fileprivate let _topLeft: Point
            fileprivate let _topRight: Point
            fileprivate let _bottomLeft: Point
            fileprivate let _bottomRight: Point

            public var topLeft: CGPoint { TextRecognizing.point(_topLeft) }
            public var topRight: CGPoint { TextRecognizing.point(_topRight) }
            public var bottomLeft: CGPoint { TextRecognizing.point(_bottomLeft) }
            public var bottomRight: CGPoint { TextRecognizing.point(_bottomRight) }

            init(payload: String, topLeft: CGPoint, topRight: CGPoint, bottomLeft: CGPoint, bottomRight: CGPoint) {
                self.payload = payload
                self._topLeft = Point(topLeft)
                self._topRight = Point(topRight)
                self._bottomLeft = Point(bottomLeft)
                self._bottomRight = Point(bottomRight)
            }

            public var link: String? {
                let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
                if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), ["http", "https", "tg", "ton", "mailto"].contains(scheme) {
                    return trimmed
                }
                let matches = TextDetector.matches(in: trimmed, links: true, phoneNumbers: false)
                guard matches.count == 1, matches[0].range == 0 ..< trimmed.utf16.count else { return nil }
                return matches[0].url
            }
        }

        case progress(Double)
        case finish(image: PlatformImage, text: [Detected], barcodes: [Barcode])
        
        public var barcodes: [Barcode] {
            if case let .finish(_, _, barcodes) = self {
                return barcodes
            }
            return []
        }

        var inProgress: Bool {
            switch self {
            case .progress:
                return true
            default:
                return false
            }
        }
    }
    public static func recognize(_ cgImage: LoomPixelImage, postbox: Postbox?, stableId: MediaId?, failsWhenUnavailable: Bool = false) -> Signal<Result, Error> {
        recognize(PlatformImage(cgImage), postbox: postbox, stableId: stableId, failsWhenUnavailable: failsWhenUnavailable)
    }

    public static func recognize(_ image: PlatformImage, postbox: Postbox?, stableId: MediaId?, failsWhenUnavailable: Bool = false) -> Signal<Result, Error> {
        return Signal { subscriber in
            documentClient.prewarmRecognition()
            let actionDisposable = MetaDisposable()
            let recognitionDisposable = MetaDisposable()
            let phase = Atomic(value: RecognitionPhase.pending)
            let acceptResult = {
                var accepted = false
                _ = phase.modify { current in
                    if current == .pending {
                        accepted = true
                        return .completed
                    }
                    return current
                }
                return accepted
            }
            let signal = Cache.get(postbox: postbox, stableId: stableId) |> deliverOn(queue)

            actionDisposable.set(signal.start(next: { cached in
                guard phase.with({ $0 == .pending }) else { return }
                if let cached = cached, let barcodes = cached.barcodes {
                    guard acceptResult() else { return }
                    subscriber.putNext(.finish(image: image, text: cached.texts, barcodes: barcodes))
                    subscriber.putCompletion()
                    return
                }
                func ask(_ mode: DocumentRecognitionMode) {
                    let request = documentClient.recognize(image: image, mode: mode, progress: { progress in
                        queue.justDispatch {
                            guard phase.with({ $0 == .pending }) else { return }
                            subscriber.putNext(.progress(progress))
                        }
                    }, completion: { observations in
                        queue.justDispatch {
                            guard phase.with({ $0 == .pending }) else { return }
                            guard let observations else {
                                if mode == .textAndQR, asksForCodesAlone, !failsWhenUnavailable {
                                    ask(.qr)
                                    return
                                }
                                guard acceptResult() else { return }
                                if failsWhenUnavailable {
                                    subscriber.putError(.generic)
                                    return
                                }
                                subscriber.putNext(.finish(image: image, text: [], barcodes: []))
                                subscriber.putCompletion()
                                return
                            }
                            var results: [Result.Detected] = []
                            var barcodes: [Result.Barcode] = []
                            for observation in observations {
                                switch observation.kind {
                                case .text:
                                    results.append(.init(text: observation.text, language: Translate.detectLanguage(for: observation.text), _topLeft: Point(observation.topLeft), _topRight: Point(observation.topRight), _bottomLeft: Point(observation.bottomLeft), _bottomRight: Point(observation.bottomRight), _boundingBox: Rect(observation.boundingBox)))
                                case .qr:
                                    barcodes.append(.init(payload: observation.text, topLeft: observation.topLeft, topRight: observation.topRight, bottomLeft: observation.bottomLeft, bottomRight: observation.bottomRight))
                                }
                            }
                            guard acceptResult() else { return }
                            if mode == .textAndQR, let postbox = postbox, let stableId = stableId {
                                _ = Cache.set(postbox: postbox, texts: results, barcodes: barcodes, stableId: stableId).start()
                            }
                            subscriber.putNext(.finish(image: image, text: results, barcodes: barcodes))
                            subscriber.putCompletion()
                        }
                    })
                    recognitionDisposable.set(ActionDisposable { request.cancel() })
                }
                ask(.textAndQR)
            }))

            return ActionDisposable {
                _ = phase.modify { $0 == .pending ? .cancelled : $0 }
                actionDisposable.dispose()
                recognitionDisposable.dispose()
            }
        } |> runOn(queue)
    }

    
    

}


@available(macOS 10.15, *)
internal extension TextRecognizing {

    static let key = applicationSpecificPreferencesKey(1003)
    
    final class Cache {
        struct Data : Codable {
            let stableId: MediaId
            let texts:[Result.Detected]
            let barcodes:[Result.Barcode]?
        }
        private struct Entries : Codable {
            var list: [Data]
        }
        static func get(postbox: Postbox?, stableId: MediaId?) -> Signal<Data?, NoError> {
            if let postbox = postbox, let stableId = stableId {
                return postbox.transaction { transaction -> Data? in
                    let entries = transaction.getPreferencesEntry(key: key)?.get(Entries.self) ?? Entries(list: [])
                    return entries.list.first(where: {
                        $0.stableId == stableId
                    })
                }
            } else {
                return .single(nil)
            }
        }
        static func set(postbox: Postbox, texts:[Result.Detected], barcodes:[Result.Barcode], stableId: MediaId) -> Signal<Void, NoError> {
            return postbox.transaction { transaction -> Void in
                transaction.updatePreferencesEntry(key: key, { entry in
                    var entries = entry?.get(Entries.self) ?? Entries(list: [])
                    let entry = Data(stableId: stableId, texts: texts, barcodes: barcodes)
                    let index = entries.list.firstIndex(where: { $0.stableId == stableId})
                    if let index = index {
                        entries.list[index] = entry
                    } else {
                        entries.list.append(entry)
                    }
                    entries.list = Array(entries.list.suffix(100))
                    
                    return PreferencesEntry(entries)
                })
            }
        }
    }

}
