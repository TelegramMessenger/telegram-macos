#import <Foundation/Foundation.h>
#import <ServiceManagement/ServiceManagement.h>

static Boolean TGSubmitInstaller(CFStringRef domain, CFDictionaryRef job, AuthorizationRef authorization, CFErrorRef *error) {
#if TELEGRAM_UPDATE_LAB
    NSMutableDictionary *configuredJob = [(__bridge NSDictionary *)job mutableCopy];
    NSMutableDictionary *environment = [NSMutableDictionary dictionary];
    NSDictionary *current = NSProcessInfo.processInfo.environment;
    for (NSString *key in current) {
        if ([key hasPrefix:@"TG_UPDATE_ARCH_LAB"] || [key hasPrefix:@"TG_DELTA_LAB_"] || [key isEqualToString:@"CFFIXED_USER_HOME"]) {
            environment[key] = current[key];
        }
    }
    configuredJob[@"EnvironmentVariables"] = environment;
    return SMJobSubmit(domain, (__bridge CFDictionaryRef)configuredJob, authorization, error);
#else
    return SMJobSubmit(domain, job, authorization, error);
#endif
}

#define SMJobSubmit TGSubmitInstaller
#import "../../submodules/Sparkle/InstallerLauncher/SUInstallerLauncher.m"
