import AppKit
import SwiftSignalKit
public class WindowSaver : NSObject, NSCoding {
    public var rect:NSRect
    let requiredName:String
    var isFullScreen: Bool
    private static let archivedClassName = "TGUIKit.WindowSaver"
    private let disposable:MetaDisposable = MetaDisposable()
    init(name: String, rect:NSRect, isFullScreen: Bool) {
        self.rect = rect
        self.requiredName = name
        self.isFullScreen = isFullScreen
    }

    required public init?(coder aDecoder: NSCoder) {
        guard let name = aDecoder.decodeObject(forKey: "name") as? String else {
            return nil
        }
        self.rect = aDecoder.decodeRect(forKey: "rect")
        self.requiredName = name
        self.isFullScreen = aDecoder.decodeBool(forKey: "isFullScreen")
    }

    public func encode(with aCoder: NSCoder) {
        aCoder.encode(rect, forKey: "rect")
        aCoder.encode(self.requiredName, forKey: "name")
        aCoder.encode(self.isFullScreen, forKey: "isFullScreen")
    }

    public static func find(for window: Window) -> WindowSaver {
        let key = "window_saver_".appending(window.name)
        if let data = UserDefaults.standard.data(forKey: key), let saved = decode(data) {
            return saved
        }
        return WindowSaver(name: window.name, rect: window.frame, isFullScreen: window.isFullScreen)
    }

    static func decode(_ data: Data) -> WindowSaver? {
        guard let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: data) else {
            return nil
        }
        unarchiver.requiresSecureCoding = false
        unarchiver.decodingFailurePolicy = .setErrorAndReturn
        unarchiver.setClass(WindowSaver.self, forClassName: archivedClassName)
        unarchiver.setClass(WindowSaver.self, forClassName: "_TtC7TGUIKit11WindowSaver")
        defer { unarchiver.finishDecoding() }
        return unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? WindowSaver
    }

    func archivedData() -> Data {
        let archiver = NSKeyedArchiver(requiringSecureCoding: false)
        archiver.setClassName(Self.archivedClassName, for: WindowSaver.self)
        archiver.encode(self, forKey: NSKeyedArchiveRootObjectKey)
        return archiver.encodedData
    }

    public func save() {
        let single:Signal<Void,Void> = .single(Void()) |> delay(0.5, queue: Queue.mainQueue())

        disposable.set(single.start(next: { [weak self] in
            if let strongSelf = self {
                let user = UserDefaults.standard
                let data = strongSelf.archivedData()
                user.set(data, forKey: "window_saver_".appending(strongSelf.requiredName))
                user.synchronize()
            }
        }))
    }

    deinit {
        disposable.dispose()
    }
}
