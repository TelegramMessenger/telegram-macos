#import "LocalInstallerAgent.h"
#import <ApplicationServices/ApplicationServices.h>
#import <libproc.h>
#import <sys/proc_info.h>
#import <sys/proc.h>

@implementation TGLocalInstallerAgent {
    NSString *_bundlePath;
    NSString *_executablePath;
    NSMutableDictionary<NSNumber *, NSValue *> *_processes;
    NSMutableArray<dispatch_source_t> *_monitors;
    void (^_failure)(NSError *);
    void (^_termination)(void);
    BOOL _initiallyAlive;
    BOOL _invalidated;
}

- (instancetype)initWithFailure:(void (^)(NSError *))failure {
    self = [super init];
    if (self != nil) {
        _failure = [failure copy];
        _monitors = [NSMutableArray array];
        _processes = [NSMutableDictionary dictionary];
    }
    return self;
}

- (void)fail:(NSString *)message {
    if (!_invalidated && _failure != nil) {
        _failure([NSError errorWithDomain:@"SUSparkleErrorDomain" code:4005 userInfo:@{NSLocalizedDescriptionKey: message}]);
    }
}

- (void)registerApplicationBundlePath:(NSString *)path reply:(void (^)(BOOL))reply {
    if (_invalidated || _bundlePath != nil) { [self fail:@"Duplicate installation target"]; return; }
    NSBundle *bundle = [NSBundle bundleWithPath:path];
    _executablePath = bundle.executablePath.stringByResolvingSymlinksInPath;
    if (_executablePath == nil) { [self fail:@"Invalid installation target executable"]; return; }
    _bundlePath = path;
    int capacity = proc_listallpids(NULL, 0);
    if (capacity <= 0) { [self fail:@"Cannot enumerate installation target processes"]; return; }
    capacity = capacity * 2 + 64;
    NSMutableData *storage = [NSMutableData dataWithLength:(NSUInteger)capacity * sizeof(pid_t)];
    pid_t *pids = storage.mutableBytes;
    int count = proc_listallpids(pids, (int)storage.length);
    if (count <= 0 || count >= capacity) { [self fail:@"Cannot enumerate all installation target processes"]; return; }
    for (int i = 0; i < count; i++) {
        struct proc_bsdinfo info;
        if (proc_pidinfo(pids[i], PROC_PIDTBSDINFO, 0, &info, sizeof(info)) != sizeof(info) || info.pbi_uid != getuid() || info.pbi_status == SZOMB) { continue; }
        char executable[PROC_PIDPATHINFO_MAXSIZE];
        if (proc_pidpath(pids[i], executable, sizeof(executable)) <= 0) { continue; }
        if ([_executablePath isEqualToString:@(executable).stringByResolvingSymlinksInPath]) {
            _processes[@(pids[i])] = [NSValue valueWithBytes:&info objCType:@encode(struct proc_bsdinfo)];
        }
    }
    _initiallyAlive = _processes.count != 0;
    reply(!_initiallyAlive);
}

- (BOOL)isOriginalProcess:(NSNumber *)pid {
    NSValue *stored = _processes[pid];
    if (stored == nil) { return NO; }
    struct proc_bsdinfo previous, current;
    [stored getValue:&previous];
    return proc_pidinfo(pid.intValue, PROC_PIDTBSDINFO, 0, &current, sizeof(current)) == sizeof(current) && current.pbi_status != SZOMB && current.pbi_start_tvsec == previous.pbi_start_tvsec && current.pbi_start_tvusec == previous.pbi_start_tvusec;
}

- (void)completeTerminationIfNeeded {
    if (_processes.count == 0 && _termination != nil) {
        void (^completion)(void) = _termination;
        _termination = nil;
        completion();
    }
}

- (void)listenForTerminationWithCompletion:(void (^)(void))completion {
    if (_invalidated || _termination != nil) { [self fail:@"Duplicate termination observer"]; return; }
    _termination = [completion copy];
    for (NSNumber *pid in _processes.allKeys) {
        dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, pid.intValue, DISPATCH_PROC_EXIT, dispatch_get_main_queue());
        if (source == nil) { [self fail:@"Cannot observe installation target termination"]; return; }
        __weak TGLocalInstallerAgent *weakSelf = self;
        dispatch_source_set_event_handler(source, ^{
            TGLocalInstallerAgent *owner = weakSelf;
            if (owner == nil || owner->_invalidated) { return; }
            [owner->_processes removeObjectForKey:pid];
            [owner completeTerminationIfNeeded];
        });
        [_monitors addObject:source];
        dispatch_resume(source);
        if (![self isOriginalProcess:pid]) { [_processes removeObjectForKey:pid]; }
    }
    [self completeTerminationIfNeeded];
}

- (void)sendTerminationSignal {
    if (_invalidated) { return; }
    for (NSNumber *pid in _processes.allKeys) {
        if (![self isOriginalProcess:pid]) { continue; }
        pid_t target = pid.intValue;
        AEAddressDesc address = {typeNull, NULL};
        AppleEvent event = {typeNull, NULL};
        OSStatus status = AECreateDesc(typeKernelProcessID, &target, sizeof(target), &address);
        if (status == noErr) { status = AECreateAppleEvent(kCoreEventClass, kAEQuitApplication, &address, kAutoGenerateReturnID, kAnyTransactionID, &event); }
        if (status == noErr) { status = AESendMessage(&event, NULL, kAENoReply | kAENeverInteract, kAEDefaultTimeout); }
        AEDisposeDesc(&event);
        AEDisposeDesc(&address);
        if (status != noErr && [self isOriginalProcess:pid]) { [self fail:@"Cannot request installation target termination"]; return; }
    }
}

- (void)registerInstallationInfoData:(NSData *)data {}
- (void)showProgress {}
- (void)stopProgress {}

- (void)relaunchApplication {
    if (!_invalidated && _initiallyAlive && _bundlePath != nil) {
        OSStatus status = LSOpenCFURLRef((__bridge CFURLRef)[NSURL fileURLWithPath:_bundlePath isDirectory:YES], NULL);
        if (status != noErr) { [self fail:@"Cannot relaunch the installed application"]; }
    }
}

- (void)invalidate {
    _invalidated = YES;
    _termination = nil;
    _failure = nil;
    for (dispatch_source_t source in _monitors) { dispatch_source_cancel(source); }
    [_monitors removeAllObjects];
}

- (void)dealloc {
    for (dispatch_source_t source in _monitors) { dispatch_source_cancel(source); }
}
@end
