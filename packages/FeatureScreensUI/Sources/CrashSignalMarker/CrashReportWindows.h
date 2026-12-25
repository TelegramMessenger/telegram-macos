#ifndef CrashReportWindows_h
#define CrashReportWindows_h

#include <windows.h>

void writeCrashReport(const EXCEPTION_RECORD *exception, const CONTEXT *context, const char *signalName, const char *queue);

#endif
