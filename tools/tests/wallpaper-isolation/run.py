import argparse
import os
from pathlib import Path
import subprocess

parser = argparse.ArgumentParser()
parser.add_argument('--scratch', required=True, type=Path)
args = parser.parse_args()
args.scratch.mkdir(parents=True, exist_ok=True)
root = Path(__file__).resolve().parents[3]
source = (root / 'packages/TelegramTheme/Sources/TelegramTheme/TelegramPresentationTheme.swift').read_text()
start = source.index('private var wallpaperRefreshScheduled = false')
end = source.index('private func decodedBackgroundMode(', start)
refresh = source[start:end]
start = source.index('    private let backgroundModeLock = NSLock()')
end = source.index('    public init(colors:', start)
state = source[start:end]
swift = r'''
import Foundation

enum Wallpaper: Equatable { case image(String), file(String), custom(String), emoticon, builtin }
extension String {
    var isDark: Bool { self == "night" }
}
struct ThemeWallpaper: Equatable { let wallpaper: Wallpaper }
enum TableBackgroundMode: Equatable { case pixels(Int), placeholder }
func fallbackBackgroundMode(_ palette: String) -> TableBackgroundMode { .placeholder }
class PresentationTheme {
    static var current: PresentationTheme = PresentationTheme()
}
final class Records {
    let lock = NSLock()
    var cached: [String: TableBackgroundMode] = [:]
    var calls = 0
    var refreshed = 0
    func incrementCalls() { lock.lock(); calls += 1; lock.unlock() }
    func count() -> Int { lock.lock(); defer { lock.unlock() }; return calls }
}
let records = Records()
var decode: (Wallpaper) -> TableBackgroundMode? = { _ in nil }
func key(_ wallpaper: Wallpaper, _ palette: String, _ size: CGSize) -> String { "\(wallpaper)-\(palette)-\(size)" }
func cachedBackground(_ wallpaper: Wallpaper, palette: String, size: CGSize, scaleFactor: Double) -> TableBackgroundMode? {
    records.lock.lock()
    defer { records.lock.unlock() }
    return records.cached[key(wallpaper, palette, size)]
}
func cacheBackground(_ wallpaper: Wallpaper, palette: String, size: CGSize, background: TableBackgroundMode, scaleFactor: Double) {
    records.lock.lock()
    records.cached[key(wallpaper, palette, size)] = background
    records.lock.unlock()
}
func decodedBackgroundMode(_ wallpaper: Wallpaper, palette: String, maxSize: CGSize, emoticonThemes: [String], scaleFactor: Double) -> TableBackgroundMode? {
    precondition(!Thread.isMainThread)
    records.incrementCalls()
    return decode(wallpaper)
}
func telegramUpdateTheme(_ theme: TelegramPresentationTheme, animated: Bool) {
    precondition(Thread.isMainThread)
    PresentationTheme.current = theme
    records.refreshed += 1
}
'''
swift += refresh
swift += r'''
class TelegramPresentationTheme: PresentationTheme {
    let wallpaper: ThemeWallpaper
    let colors: String
    let backgroundSize: CGSize
    let emoticonThemes: [String] = []
    let scaleFactor = 2.0
    init(_ name: String, palette: String = "day", size: CGSize = CGSize(width: 100, height: 100)) {
        self.wallpaper = ThemeWallpaper(wallpaper: .image(name))
        self.colors = palette
        self.backgroundSize = size
    }
    static func defaultBackground(_ palette: String) -> TableBackgroundMode { .placeholder }
'''
swift += state
swift += r'''
    func new() -> TelegramPresentationTheme {
        return inheritingBackground(TelegramPresentationTheme(resource, palette: colors, size: backgroundSize))
    }
    var resource: String {
        if case let .image(name) = wallpaper.wallpaper { return name }
        return ""
    }
    var loaded: TableBackgroundMode? { backgroundModeLock.lock(); defer { backgroundModeLock.unlock() }; return _backgroundMode }
    var provisional: TableBackgroundMode? { backgroundModeLock.lock(); defer { backgroundModeLock.unlock() }; return provisionalBackground }
    var revision: UInt64 { backgroundRevision }
    var isIdle: Bool { backgroundModeLock.lock(); defer { backgroundModeLock.unlock() }; return !backgroundLoading }
    func retryNow() { backgroundModeLock.lock(); backgroundRetryAfter = 0; backgroundModeLock.unlock() }
    func withUpdatedBackgroundSize(_ size: CGSize) -> TelegramPresentationTheme {
        inheritingBackground(TelegramPresentationTheme(resource, palette: colors, size: size))
    }
    func preview(_ size: CGSize) -> TelegramPresentationTheme {
        inheritingBackground(TelegramPresentationTheme(resource, palette: colors, size: size))
    }
    func withUpdatedWallpaper(_ wallpaper: ThemeWallpaper) -> TelegramPresentationTheme {
        guard case let .image(name) = wallpaper.wallpaper else { fatalError() }
        return inheritingBackground(TelegramPresentationTheme(name, palette: colors, size: backgroundSize))
    }
}
func check(_ value: @autoclosure () -> Bool, _ label: String) {
    if !value() { fatalError(label) }
}
func spin(_ condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(3)
    while !condition(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.001)) }
    check(condition(), "completion timeout")
}
@main enum Main {
    static func main() {
        let ready = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        decode = { _ in ready.signal(); release.wait(); return .pixels(42) }
        let original = TelegramPresentationTheme("first")
        PresentationTheme.current = original
        check(original.backgroundMode == .placeholder, "cold main must return placeholder")
        check(ready.wait(timeout: .now() + 2) == .success, "decode did not start")
        let start = ProcessInfo.processInfo.systemUptime
        check(original.backgroundMode == .placeholder, "pending read must return placeholder")
        check(ProcessInfo.processInfo.systemUptime - start < 0.02, "main blocked while decode running")
        check(records.count() == 1, "duplicate work")
        let newer = TelegramPresentationTheme("newer")
        PresentationTheme.current = newer
        release.signal()
        spin { records.refreshed == 1 }
        let refreshed = PresentationTheme.current as! TelegramPresentationTheme
        check(refreshed.resource == "newer", "late result restored old wallpaper")
        check(refreshed.revision == 1, "refresh revision missing")
        check(original.backgroundMode == .pixels(42), "completed pixels missing")
        check(original.preview(CGSize(width: 20, height: 20)).backgroundMode == .pixels(42), "preview did not inherit pixels")
        check(records.count() == 1, "preview decoded again")
        check(original.preview(CGSize(width: 200, height: 200)).loaded == nil, "larger background inherited undersized pixels")

        decode = { _ in nil }
        let failed = TelegramPresentationTheme("failed")
        check(failed.backgroundMode == .placeholder, "failure placeholder missing")
        spin { failed.isIdle }
        check(records.count() == 2, "failure attempt missing")
        check(cachedBackground(failed.wallpaper.wallpaper, palette: failed.colors, size: failed.backgroundSize, scaleFactor: 2) == nil, "failure was cached")
        check(failed.backgroundMode == .placeholder, "retry cooldown missing")
        check(records.count() == 2, "failure retried without cooldown")
        decode = { _ in .pixels(99) }
        failed.retryNow()
        check(failed.backgroundMode == .placeholder, "retry must be asynchronous")
        spin { failed.isIdle && records.refreshed == 2 }
        check(failed.backgroundMode == .pixels(99), "retry success missing")
        check(records.count() == 3, "retry count")
        let largerSize = CGSize(width: 200, height: 200)
        let base = TelegramPresentationTheme("global", size: largerSize)
        let larger = base.withUpdatedWallpaper(original.wallpaper, retainingBackgroundFrom: original)
        decode = { _ in ready.signal(); release.wait(); return .pixels(128) }
        check(larger.backgroundMode == .pixels(42), "same peer wallpaper flashed during a larger decode")
        check(ready.wait(timeout: .now() + 2) == .success, "the larger decode did not start")
        check(larger.loaded == nil, "the temporary image became the final image")
        let next = base.withUpdatedWallpaper(original.wallpaper, retainingBackgroundFrom: larger)
        check(next.loaded == nil && next.provisional == .pixels(42), "a second rebuild dropped the visible image")
        let changed = base.withUpdatedWallpaper(ThemeWallpaper(wallpaper: .image("another peer")), retainingBackgroundFrom: larger)
        check(changed.loaded == nil && changed.provisional == nil, "a different wallpaper inherited the old image")
        let dark = TelegramPresentationTheme("global", palette: "night", size: largerSize).withUpdatedWallpaper(original.wallpaper, retainingBackgroundFrom: original)
        check(dark.loaded == nil && dark.provisional == nil, "a different darkness inherited the old image")
        release.signal()
        spin { larger.isIdle && records.refreshed == 3 }
        check(larger.backgroundMode == .pixels(128) && larger.provisional == nil, "the larger image did not replace the temporary image")
        check(next.backgroundMode == .pixels(128), "the exact cache entry lost to the temporary image")
        let largest = larger.withUpdatedBackgroundSize(CGSize(width: 400, height: 400))
        decode = { _ in nil }
        check(largest.backgroundMode == .pixels(128), "a retryable resize dropped the visible wallpaper")
        spin { largest.isIdle }
        check(largest.loaded == nil && largest.backgroundMode == .pixels(128), "a failed decode replaced the visible wallpaper")
        print("wallpaper isolation: all checks passed")
    }
}
'''
path = args.scratch / 'WallpaperIsolation.swift'
path.write_text(swift)
env = dict(os.environ)
env['CLANG_MODULE_CACHE_PATH'] = str(args.scratch / 'module-cache')
subprocess.run(['swiftc', '-O', '-parse-as-library', str(path), '-o', str(args.scratch / 'wallpaper-isolation')], check=True, env=env)
subprocess.run([str(args.scratch / 'wallpaper-isolation')], check=True, env=env)
