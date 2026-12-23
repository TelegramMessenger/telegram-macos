import Foundation
import PlatformServices
#if os(Windows)
import WinSDK
#endif

public extension WindowsWorkspace {
    static func systemFileIcons() -> WindowsFileIconShell? {
        #if os(Windows)
        return WindowsShellIcons()
        #else
        return nil
        #endif
    }
}

#if os(Windows)
private final class WindowsShellIcons: WindowsFileIconShell {
    func isLocalDirectory(at path: String) -> Bool? {
        let attributes = path.withCString(encodedAs: UTF16.self) { GetFileAttributesW($0) }
        guard attributes != INVALID_FILE_ATTRIBUTES else { return nil }
        return attributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0
    }

    private func withShellInfo<T>(_ item: WindowsIconItem, small: Bool = false,
                                  _ read: (HIMAGELIST, Int32) -> T?) -> T? {
        let initialized = CoInitializeEx(nil, DWORD(COINIT_APARTMENTTHREADED.rawValue))
        let changedMode = HRESULT(bitPattern: 0x80010106) // RPC_E_CHANGED_MODE
        guard initialized >= 0 || initialized == changedMode else { return nil }
        defer { if initialized >= 0 { CoUninitialize() } }
        var flags = UINT(SHGFI_SYSICONINDEX)
        if small { flags |= UINT(SHGFI_SMALLICON) }
        let path: String
        switch item {
        case let .file(value), let .directory(value): path = value
        case let .useFileAttributes(ext):
            flags |= UINT(SHGFI_USEFILEATTRIBUTES)
            path = "file" + ext
        }
        var info = SHFILEINFOW()
        let result = path.withCString(encodedAs: UTF16.self) {
            SHGetFileInfoW($0, DWORD(FILE_ATTRIBUTE_NORMAL), &info, UINT(MemoryLayout<SHFILEINFOW>.size), flags)
        }
        guard let list = HIMAGELIST(bitPattern: UInt(result)) else { return nil }
        return read(list, info.iIcon)
    }

    func systemIconIndex(for item: WindowsIconItem) -> Int32? {
        withShellInfo(item) { _, index in index }
    }

    private func query(_ name: String, _ key: ASSOCSTR, _ flags: ASSOCF) -> String? {
        var length: DWORD = 0
        return name.withCString(encodedAs: UTF16.self) { input in
            _ = AssocQueryStringW(flags, key, input, nil, nil, &length)
            guard length > 1, length <= 32768 else { return nil }
            var buffer = [WCHAR](repeating: 0, count: Int(length))
            guard AssocQueryStringW(flags, key, input, nil, &buffer, &length) == S_OK else { return nil }
            return String(decoding: buffer.prefix { $0 != 0 }, as: UTF16.self)
        }
    }

    func association(forExtension ext: String) -> WindowsIconAssociation? {
        // The Shell can resolve an extension even when it exposes no ProgID.
        .registered(progID: query(ext, ASSOCSTR_PROGID, ASSOCF(ASSOCF_NONE)))
    }

    func defaultIcon(forProgID id: String) -> String? {
        query(id, ASSOCSTR_DEFAULTICON, ASSOCF(ASSOCF_INIT_FIXED_PROGID))
    }

    func expandEnvironmentStrings(_ path: String) -> String? {
        var buffer = [WCHAR](repeating: 0, count: 32768)
        let count = path.withCString(encodedAs: UTF16.self) { ExpandEnvironmentStringsW($0, &buffer, 32768) }
        guard count > 0, count <= buffer.count else { return nil }
        return String(decoding: buffer.prefix(Int(count) - 1), as: UTF16.self)
    }

    func rasters(for source: WindowsIconSource, list: WindowsIconList) -> [PlatformImage] {
        let edge = Int32(list.rawValue)
        var icon: HICON?
        switch source {
        case let .resource(path, index):
            let count = path.withCString(encodedAs: UTF16.self) {
                PrivateExtractIconsW($0, index, edge, edge, &icon, nil, 1, 0)
            }
            guard count == 1 else { return [] }
        case .systemIndex, .genericDocument:
            icon = withShellInfo(.useFileAttributes(""), small: list == .small) { images, generic in
                let index: Int32
                if case let .systemIndex(value) = source { index = value } else { index = generic }
                return ImageList_GetIcon(images, index, UINT(ILD_TRANSPARENT))
            }
        }
        guard let icon else { return [] }
        defer { DestroyIcon(icon) }
        guard let image = raster(icon, edge: edge) else { return [] }
        return [image]
    }

    private func raster(_ icon: HICON, edge: Int32) -> PlatformImage? {
        guard let dc = CreateCompatibleDC(nil) else { return nil }
        defer { DeleteDC(dc) }
        var info = BITMAPINFO()
        info.bmiHeader.biSize = DWORD(MemoryLayout<BITMAPINFOHEADER>.size)
        info.bmiHeader.biWidth = edge
        info.bmiHeader.biHeight = -edge
        info.bmiHeader.biPlanes = 1
        info.bmiHeader.biBitCount = 32
        var bits: UnsafeMutableRawPointer?
        guard let bitmap = CreateDIBSection(dc, &info, UINT(DIB_RGB_COLORS), &bits, nil, 0) else { return nil }
        defer { DeleteObject(bitmap) }
        guard let bits, let previous = SelectObject(dc, bitmap) else { return nil }
        defer { SelectObject(dc, previous) }
        let count = Int(edge * edge * 4)
        func draw(_ background: UInt8) -> Bool {
            memset(bits, Int32(background), count)
            return DrawIconEx(dc, 0, 0, icon, edge, edge, 0, nil, UINT(DI_NORMAL)) && GdiFlush()
        }
        // Drawing on black and white also recovers alpha for icons with a monochrome mask.
        guard draw(0) else { return nil }
        var rgba = Data(bytes: bits, count: count)
        guard draw(255) else { return nil }
        let white = bits.assumingMemoryBound(to: UInt8.self)
        for i in stride(from: 0, to: count, by: 4) {
            let alpha = UInt8(clamping: 255 - Int(white[i]) + Int(rgba[i]))
            rgba.swapAt(i, i + 2)
            rgba[i + 3] = alpha
        }
        return PlatformImage(width: Int(edge), height: Int(edge), pixels: PlatformPixels(premultipliedRGBA: rgba))
    }
}
#endif
