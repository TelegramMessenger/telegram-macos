import Foundation
import LiveCaptions
import OnDeviceSpeech
import SwiftSignalKit

public final class CallCaptionsService {
    public static let shared = CallCaptionsService()

    enum LoadState: Equatable {
        case loading
        case ready
        case failed(String)
    }

    private enum Loaded: Equatable {
        case urls(URL, URL)
        case files(SpeechModelFiles.Identity)
    }

    private var client: LiveCaptionsClient?
    private var loaded: Loaded?
    private var loadPromise = ValuePromise<LoadState>(.loading, ignoreRepeated: true)
    private var users = 0
    private let idleDisposable = MetaDisposable()
    private let loadTimeoutDisposable = MetaDisposable()

    deinit {
        self.idleDisposable.dispose()
        self.loadTimeoutDisposable.dispose()
        self.client?.invalidate()
    }

    public static var isAvailable: Bool {
        return LiveCaptionsXPCInterface.embeddedServiceName(bundle: .main) != nil
    }

    static var threads: Int {
        return max(1, min(4, ProcessInfo.processInfo.activeProcessorCount / 2))
    }

    func acquire(recognizer: URL, voiceDetector: URL) -> (LiveCaptionsClient?, Signal<LoadState, NoError>) {
        acquire(.urls(recognizer, voiceDetector)) { client, completion in
            client.load(recognizer: recognizer, voiceDetector: voiceDetector, threads: Self.threads, completion: completion)
        }
    }

    func acquire(files: SpeechModelFiles) -> (LiveCaptionsClient?, Signal<LoadState, NoError>) {
        acquire(.files(files.identity)) { client, completion in
            client.load(recognizer: files.recognizer, voiceDetector: files.voiceDetector, threads: Self.threads, completion: completion)
        }
    }

    private func acquire(_ wanted: Loaded, load: (LiveCaptionsClient, @escaping (Result<[String], LiveCaptionsClientError>) -> Void) -> Void) -> (LiveCaptionsClient?, Signal<LoadState, NoError>) {
        assert(Queue.mainQueue().isCurrent())
        self.idleDisposable.set(nil)
        self.users += 1
        if self.client == nil {
            self.client = LiveCaptionsClient.embedded()
        }
        guard let client = self.client else {
            return (nil, .single(.failed("the captions service is missing")))
        }
        if self.loaded != wanted {
            self.loaded = wanted
            let promise = ValuePromise<LoadState>(.loading, ignoreRepeated: true)
            self.loadPromise = promise
            self.loadTimeoutDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(60, queue: .mainQueue())).start(next: { [weak self] in
                guard let self, self.loadPromise === promise, self.loaded == wanted else {
                    return
                }
                promise.set(.failed("loading timed out"))
                self.loaded = nil
                self.client?.invalidate()
                self.client = nil
            }))
            load(client) { [weak self] result in
                switch result {
                case .success:
                    promise.set(.ready)
                    Queue.mainQueue().async {
                        if self?.loadPromise === promise {
                            self?.loadTimeoutDisposable.set(nil)
                        }
                    }
                case let .failure(error):
                    promise.set(.failed("\(error)"))
                    Queue.mainQueue().async {
                        if self?.loadPromise === promise {
                            self?.loadTimeoutDisposable.set(nil)
                            self?.loaded = nil
                            self?.client?.invalidate()
                            self?.client = nil
                        }
                    }
                }
            }
        }
        return (client, self.loadPromise.get())
    }

    func release() {
        assert(Queue.mainQueue().isCurrent())
        self.users = max(0, self.users - 1)
        guard self.users == 0 else {
            return
        }
        if case .files = self.loaded {
            self.loadTimeoutDisposable.set(nil)
            self.client?.invalidate()
            self.client = nil
            self.loaded = nil
            return
        }
        self.idleDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(60, queue: .mainQueue())).start(next: { [weak self] in
            guard let self, self.users == 0 else {
                return
            }
            self.client?.invalidate()
            self.client = nil
            self.loaded = nil
        }))
    }
}
