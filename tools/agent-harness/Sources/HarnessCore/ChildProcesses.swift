import Foundation

enum ChildProcesses {
    static func finish(_ processes: [Process], grace: TimeInterval) {
        let running = processes.filter(\.isRunning)
        guard !running.isEmpty else {
            return
        }
        running.forEach { $0.terminate() }
        let deadline = Date().addingTimeInterval(grace)
        while running.contains(where: \.isRunning), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        for process in running where process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
    }
}
