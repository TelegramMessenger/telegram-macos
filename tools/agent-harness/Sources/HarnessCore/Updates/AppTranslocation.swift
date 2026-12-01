import Foundation

public enum AppTranslocation {
    public static func isTranslocated(_ url: URL) -> Bool {
        return url.path.contains("/AppTranslocation/")
    }

    public static func original(_ url: URL) -> URL? {
        guard isTranslocated(url), let security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY), let symbol = dlsym(security, "SecTranslocateCreateOriginalPathForURL") else {
            return nil
        }
        typealias Create = @convention(c) (CFURL, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFURL>?
        let create = unsafeBitCast(symbol, to: Create.self)
        guard let created = create(url as CFURL, nil) else {
            return nil
        }
        let original = created.takeRetainedValue() as URL
        return isTranslocated(original) ? nil : original
    }
}
