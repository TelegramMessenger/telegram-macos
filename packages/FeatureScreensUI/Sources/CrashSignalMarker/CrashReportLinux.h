#ifndef CrashReportLinux_h
#define CrashReportLinux_h

#include <signal.h>

void beginCrashReport(int signalNumber, const siginfo_t *info, const void *context);
int writeCrashReport(const char *queue);
void endFailedCrashReport(void);

#endif
