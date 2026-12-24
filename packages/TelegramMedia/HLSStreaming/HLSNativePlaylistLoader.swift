import Foundation
import SwiftSignalKit
import TelegramCore
import Postbox
import HLSPlayback

public final class HLSNativePlaylistLoader {
    private let mediaBox: MediaBox
    private let userLocation: MediaResourceUserLocation
    private let files: [HLSNativeQualityFile]
    private let startLevel: Int

    private let dataDisposables = DisposableSet()
    private var fetchDisposables: [Int: Disposable] = [:]
    private var retryTimers: [Int: SwiftSignalKit.Timer] = [:]
    private var fetchAttempts: [Int: Int] = [:]
    private var delivered = Set<Int>()
    private var reportedUnavailable = Set<Int>()
    private var rejected = Set<Int>()
    private var isCancelled = false
    private var startTime: Double = 0.0

    public var onPlaylist: ((_ level: Int, _ playlist: HLSMediaPlaylist) -> Void)?
    public var onPlaylistUnavailable: ((_ level: Int) -> Void)?
    public var onPlaylistRejected: ((_ level: Int) -> Void)?
    public var onLog: ((String) -> Void)?

    public init(mediaBox: MediaBox, userLocation: MediaResourceUserLocation, files: [HLSNativeQualityFile], startLevel: Int) {
        self.mediaBox = mediaBox
        self.userLocation = userLocation
        self.files = files
        self.startLevel = startLevel
    }

    deinit {
        self.cancel()
    }

    public func start() {
        self.startTime = ProcessInfo.processInfo.systemUptime
        let ordered = self.files.filter({ $0.level == self.startLevel }) + self.files.filter({ $0.level != self.startLevel })
        for file in ordered {
            let level = file.level
            self.dataDisposables.add((self.mediaBox.resourceData(file.playlistFile.media.resource)
            |> deliverOnMainQueue).startStrict(next: { [weak self] data in
                guard let self, !self.isCancelled else {
                    return
                }
                if data.complete {
                    self.fetchDisposables.removeValue(forKey: level)?.dispose()
                    self.parse(level: level, file: file, path: data.storagePath)
                } else {
                    self.reportUnavailable(level: level)
                    self.fetch(file: file)
                }
            }))
        }
    }

    public func cancel() {
        self.isCancelled = true
        self.dataDisposables.dispose()
        self.fetchDisposables.values.forEach { $0.dispose() }
        self.fetchDisposables.removeAll()
        self.retryTimers.values.forEach { $0.invalidate() }
        self.retryTimers.removeAll()
    }

    private func fetch(file: HLSNativeQualityFile) {
        let level = file.level
        if self.fetchDisposables[level] != nil || self.retryTimers[level] != nil || self.delivered.contains(level) || self.rejected.contains(level) {
            return
        }
        let playlistFile = file.playlistFile
        self.fetchDisposables[level] = (fetchedMediaResource(
            mediaBox: self.mediaBox,
            userLocation: self.userLocation,
            userContentType: MediaResourceUserContentType(file: playlistFile.media),
            reference: playlistFile.resourceReference(playlistFile.media.resource),
            preferBackgroundReferenceRevalidation: true,
            continueInBackground: true
        )
        |> deliverOnMainQueue).startStrict(error: { [weak self] _ in
            self?.fetchFailed(file: file)
        })
    }

    private func fetchFailed(file: HLSNativeQualityFile) {
        if self.isCancelled {
            return
        }
        let level = file.level
        self.fetchDisposables.removeValue(forKey: level)?.dispose()
        let attempts = (self.fetchAttempts[level] ?? 0) + 1
        self.fetchAttempts[level] = attempts
        let delay = min(30.0, 2.0 * Double(attempts))
        self.onLog?("playlist fetch failed level=\(level), fetching again in \(Int(delay)) s")
        let timer = SwiftSignalKit.Timer(timeout: delay, repeat: false, completion: { [weak self] in
            guard let self, !self.isCancelled else {
                return
            }
            self.retryTimers.removeValue(forKey: level)
            self.fetch(file: file)
        }, queue: Queue.mainQueue())
        self.retryTimers[level] = timer
        timer.start()
    }

    private func reportUnavailable(level: Int) {
        if self.delivered.contains(level) || self.reportedUnavailable.contains(level) {
            return
        }
        self.reportedUnavailable.insert(level)
        self.onPlaylistUnavailable?(level)
    }

    private func reject(level: Int) {
        if self.delivered.contains(level) || self.rejected.contains(level) {
            return
        }
        self.rejected.insert(level)
        self.onPlaylistRejected?(level)
    }

    private func parse(level: Int, file: HLSNativeQualityFile, path: String) {
        if self.delivered.contains(level) || self.rejected.contains(level) {
            return
        }
        guard let data = MediaBoxContent.read(path: path), let text = String(data: data, encoding: .utf8) else {
            self.onLog?("playlist unreadable level=\(level)")
            self.reject(level: level)
            return
        }
        let playlist: HLSMediaPlaylist
        do {
            playlist = try HLSMediaPlaylist.parse(text)
        } catch let error {
            self.onLog?("playlist rejected level=\(level) error=\(error)")
            self.reject(level: level)
            return
        }
        if playlist.resourceURI != "mtproto:\(file.file.media.fileId.id)" {
            self.onLog?("playlist names another file level=\(level) uri=\(playlist.resourceURI)")
            self.reject(level: level)
            return
        }
        if let lastSegment = playlist.segments.last, lastSegment.byteRange.upperBound > file.size {
            self.onLog?("playlist ranges exceed the file level=\(level)")
            self.reject(level: level)
            return
        }
        self.delivered.insert(level)
        self.onLog?("playlist level=\(level) ms=\(Int((ProcessInfo.processInfo.systemUptime - self.startTime) * 1000.0))")
        self.onPlaylist?(level, playlist)
    }
}
