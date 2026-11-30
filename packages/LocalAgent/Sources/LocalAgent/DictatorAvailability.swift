#if HARNESS && (STABLE || APP_STORE)
#error("Dictator can't be built into Stable or App Store builds")
#endif

public enum DictatorAvailability {
    #if HARNESS && !STABLE && !APP_STORE
    public static let isIncluded = true
    #else
    public static let isIncluded = false
    #endif

    #if STABLE || APP_STORE
    public static let canReachDictator = false
    #else
    public static let canReachDictator = true
    #endif
}
