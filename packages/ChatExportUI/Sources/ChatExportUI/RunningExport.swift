
final class RunningExport {
    final class Preparation {}

    private(set) var session: AnyObject?

    func claim(_ session: AnyObject) -> Bool {
        if self.session != nil {
            return false
        }
        self.session = session
        return true
    }

    func release(_ session: AnyObject) {
        if self.session === session {
            self.session = nil
        }
    }
}

let runningExport = RunningExport()
