import Foundation
import XCTest
import WallpaperCacheCore

final class WallpaperCacheFilesTests: XCTestCase {
    private final class Cache {
        var files: [String: Data] = [:]
        var events: [String] = []
        let light = "wall_isDark__0.png", dark = "wall_isDark__1.png"
        func visit(source: Data? = Data([1]), darkResult: Data? = Data([3])) {
            WallpaperCacheFiles.prepare(light: light, dark: dark,
                exists: { self.files[$0] != nil },
                source: { self.events.append("source"); return source },
                read: { self.events.append("read"); return self.files[$0] },
                write: { data, path in self.events.append(path == self.light ? "write light" : "write dark"); self.files[path] = data },
                normalize: { path in self.events.append("normalize"); if self.files[path] != nil { self.files[path] = Data([2]) } },
                makeDark: { image in XCTAssertEqual(image, Data([2])); self.events.append("decode"); return darkResult })
        }
    }

    func testCacheMissNormalizesBeforeReadingAndCacheHitDoesNotDecode() {
        let c = Cache()
        c.visit()
        XCTAssertEqual(c.events, ["source", "write light", "normalize", "read", "decode", "write dark"])
        XCTAssertEqual(c.files[c.dark], Data([3]))
        c.events.removeAll()
        c.visit(source: nil)
        XCTAssertEqual(c.events, ["normalize"])
        XCTAssertEqual(c.files[c.dark], Data([3]))
    }

    func testMissingInputAndFailedRenderDoNotCreateOrReplaceCache() {
        let c = Cache()
        c.visit(source: nil)
        XCTAssertEqual(c.events, ["source", "normalize", "read"])
        XCTAssertTrue(c.files.isEmpty)
        c.events.removeAll()
        c.visit(darkResult: nil)
        XCTAssertNil(c.files[c.dark])
        c.events.removeAll()
        c.visit()
        XCTAssertEqual(c.events, ["normalize", "read", "decode", "write dark"])
        c.files.removeValue(forKey: c.light)
        c.events.removeAll()
        c.visit()
        XCTAssertEqual(c.events, ["source", "write light", "normalize"])
    }

    func testFloatWinsOverPatternAndPhotoFormats() {
        XCTAssertEqual(WallpaperCacheEncoding(isPattern: false, floatingPoint: false), .jpeg)
        XCTAssertEqual(WallpaperCacheEncoding(isPattern: true, floatingPoint: false), .png)
        for pattern in [false, true] {
            XCTAssertEqual(WallpaperCacheEncoding(isPattern: pattern, floatingPoint: true), .tiff)
        }
    }
}
