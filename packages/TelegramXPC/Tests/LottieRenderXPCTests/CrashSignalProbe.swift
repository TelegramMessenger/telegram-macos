import Darwin

enum CrashSignalProbe {
    static var sharedHandler: (@convention(c) (Int32) -> Void)?

    static func markCurrentAsCulprit() {
        var probe = sigaction()
        probe.__sigaction_u = __sigaction_u(__sa_handler: { number in
            CrashSignalProbe.sharedHandler?(number)
            signal(number, SIG_IGN)
        })
        sigemptyset(&probe.sa_mask)
        var shared = sigaction()
        sigaction(SIGTRAP, &probe, &shared)
        sharedHandler = shared.__sigaction_u.__sa_handler
        raise(SIGTRAP)
        sigaction(SIGTRAP, &shared, nil)
        sharedHandler = nil
    }
}
