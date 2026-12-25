import CrashSignalMarkerCrashes
import Dispatch

let values = CommandLine.arguments + ["", ""]
crashThisProcess(values[1], values[2], values[3], values[4], Int32(values[5]) ?? 0, values[6], values[7], values[8])
