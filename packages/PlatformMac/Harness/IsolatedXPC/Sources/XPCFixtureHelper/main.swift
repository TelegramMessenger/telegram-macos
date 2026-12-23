import IsolatedServiceChecks
import IsolatedXPC

XPCIsolatedHelper.run(IsolatedFixture.concurrentHelper, work: IsolatedFixture.run)
