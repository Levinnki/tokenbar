import Foundation
import Darwin

/// Tracks only helpers started by this app, so application shutdown cannot leave them behind.
enum ManagedSubprocesses {
    private static let lock = NSLock()
    private static var processes: [ObjectIdentifier: Process] = [:]
    private static var isShutDown = false

    static func run(_ process: Process) throws {
        lock.lock()
        defer { lock.unlock() }
        guard !isShutDown else {
            throw NSError(domain: "Txray", code: 40, userInfo: [
                NSLocalizedDescriptionKey: "Txray 正在退出，无法启动新的后台任务。"
            ])
        }
        // Launch and registration share the shutdown lock: no child can escape between them.
        try process.run()
        processes[ObjectIdentifier(process)] = process
    }

    static func finished(_ process: Process) {
        lock.lock()
        defer { lock.unlock() }
        processes.removeValue(forKey: ObjectIdentifier(process))
    }

    static func shutdown() {
        lock.lock()
        defer { lock.unlock() }
        guard !isShutDown else { return }
        isShutDown = true
        let registered = Array(processes.values)
        processes.removeAll()

        for process in registered where process.isRunning {
            Darwin.kill(process.processIdentifier, SIGTERM)
        }

        // One shared, short grace period keeps shutdown bounded even with several helpers.
        let deadline = ProcessInfo.processInfo.systemUptime + 0.12
        while registered.contains(where: { $0.isRunning }), ProcessInfo.processInfo.systemUptime < deadline {
            Thread.sleep(forTimeInterval: 0.005)
        }
        // Send the final signal synchronously: the application may exit immediately on return.
        for process in registered where process.isRunning {
            Darwin.kill(process.processIdentifier, SIGKILL)
        }
    }
}
