#ifndef CrashSignalMarker_h
#define CrashSignalMarker_h

void armCrashSignalMarker(const char * _Nonnull markerPath, const char * _Nonnull bundleVersion);
void disarmCrashSignalMarker(void);
#if defined(_WIN32) || defined(__linux__)
int armCrashReport(const char * _Nonnull path, const char * _Nonnull beginning);
#endif

#endif
