import IsolatedServiceChecks
import IsolatedXPC

XPCIsolatedHelper.run(IsolatedFixture.concurrentHelper, channels: IsolatedFixture.channels(), work: IsolatedFixture.run)
