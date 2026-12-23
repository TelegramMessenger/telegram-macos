import Foundation
import IsolatedProcess
import IsolatedServiceChecks

#if !os(macOS)
if CommandLine.arguments.count == 1 {
    ProcessIsolatedHelper.run(IsolatedFixture.concurrentHelper, channels: IsolatedFixture.channels(), work: IsolatedFixture.run)
}
let checks = IsolatedBackendChecks(ProcessIsolatedBackend(directory: URL(fileURLWithPath: CommandLine.arguments[1])))
let service = checks.makeService()
let helper = checks.value(service, IsolatedFixture.processID)
service.submit(IsolatedFixture.spin, payload: Data([1]), timeout: 30) { _ in }
Thread.sleep(forTimeInterval: 0.2)
FileHandle.standardOutput.write(Data("\(helper ?? 0)\n".utf8))
Thread.sleep(forTimeInterval: 30)
#endif
