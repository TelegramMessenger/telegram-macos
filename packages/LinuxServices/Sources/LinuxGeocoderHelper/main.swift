import IsolatedProcess
import PlatformLinux
#if os(Linux)

ProcessIsolatedHelper.run(PlatformLinux.LinuxGeocoderHelper.descriptor, work: PlatformLinux.LinuxGeocoderHelper.run)
#endif
