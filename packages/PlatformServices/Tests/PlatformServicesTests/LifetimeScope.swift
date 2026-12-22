#if !canImport(ObjectiveC)
func autoreleasepool(_ body: () -> Void) {
    body()
}
#endif
