#if DEBUG || LOOM_BENCH
import AppKit
import InputDataUI

public enum MainShellBench {
    public static func backdrop(environment: LoomUIEnvironment, compact: Bool) -> MainShellBackdrop? {
        MainShellBackdrop(context: nil, environment: environment, cornerRadius: MainShellLoomLibrary.shellCornerRadius(compact: compact))
    }
}
#endif
