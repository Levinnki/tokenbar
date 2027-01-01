import Foundation
import Darwin

enum AccountProvider: CaseIterable, Hashable, Sendable {
    case codex, agy
}

enum AccountLoginResult: Equatable, Sendable {
    case signedIn, signedOut, unavailable, failed, timedOut, cancelled
}

/// Runs only the caller-provided local CLI, with fixed arguments and no output capture.
enum AccountLogin {
    private static let safePath = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"

    private final class CancellationFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var stopped = false
        let wake = DispatchSemaphore(value: 0)

        func cancel() {
            lock.lock()
            stopped = true
            lock.unlock()
            wake.signal()
        }

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return stopped
        }
    }

    private enum ProcessOutcome {
        case exited(status: Int32, reason: Process.TerminationReason)
        case launchFailed
        case cancelled
        case timedOut
    }

    static func run(_ provider: AccountProvider, executable: URL?, signIn: Bool = false,
                    timeout: TimeInterval) async -> AccountLoginResult {
        if Task.isCancelled { return .cancelled }

        let now = ProcessInfo.processInfo.systemUptime
        let deadline: TimeInterval
        if timeout.isFinite {
            deadline = now + max(0, timeout)
        } else if timeout > 0 {
            deadline = .greatestFiniteMagnitude
        } else {
            deadline = now
        }

        let cancellation = CancellationFlag()
        return await withTaskCancellationHandler(operation: {
            if Task.isCancelled { cancellation.cancel() }
            return await withCheckedContinuation { (continuation: CheckedContinuation<AccountLoginResult, Never>) in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(returning: AccountLogin.perform(provider, executable: executable,
                                                                        signIn: signIn, deadline: deadline,
                                                                        cancellation: cancellation))
                }
            }
        }, onCancel: {
            cancellation.cancel()
        })
    }

    private static func perform(_ provider: AccountProvider, executable: URL?, signIn: Bool,
                                deadline: TimeInterval,
                                cancellation: CancellationFlag) -> AccountLoginResult {
        if cancellation.isCancelled { return .cancelled }
        guard let executable = usableExecutable(executable) else { return .unavailable }
        if let stopped = stopReason(deadline: deadline, cancellation: cancellation) { return stopped }

        let environment = childEnvironment()
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("TokenBar-AccountLogin-\(UUID().uuidString)",
                                                                isDirectory: true)
        do {
            try fm.createDirectory(at: work, withIntermediateDirectories: false,
                                   attributes: [.posixPermissions: 0o700])
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: work.path)
        } catch {
            try? fm.removeItem(at: work)
            return .failed
        }
        defer { try? fm.removeItem(at: work) }

        if signIn {
            let login = runProcess(executable: executable, arguments: ["login"],
                                   environment: environment, workDirectory: work,
                                   deadline: deadline, cancellation: cancellation)
            switch login {
            case .cancelled: return .cancelled
            case .timedOut: return .timedOut
            case .launchFailed: return .failed
            case .exited(let status, let reason):
                switch (reason, status) {
                case (.exit, 0): break
                default: return .failed
                }
            }
            if let stopped = stopReason(deadline: deadline, cancellation: cancellation) { return stopped }
        }

        let check = runProcess(executable: executable, arguments: statusArguments(provider),
                               environment: environment, workDirectory: work,
                               deadline: deadline, cancellation: cancellation)
        return statusResult(check)
    }

    private static func statusArguments(_ provider: AccountProvider) -> [String] {
        switch provider {
        case .codex: return ["login", "status"]
        case .agy: return ["login", "--status"]
        }
    }

    private static func usableExecutable(_ url: URL?) -> URL? {
        guard let url, url.isFileURL, ["", "localhost"].contains(url.host?.lowercased() ?? "") else { return nil }
        let path = url.path
        guard path.hasPrefix("/") else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
              !isDirectory.boolValue,
              FileManager.default.isExecutableFile(atPath: path) else { return nil }
        return url
    }

    private static func childEnvironment() -> [String: String] {
        let parent = ProcessInfo.processInfo.environment
        let home = parent["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
        let temporary = parent["TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? NSTemporaryDirectory()
        return ["HOME": home, "TMPDIR": temporary, "PATH": safePath]
    }

    private static func stopReason(deadline: TimeInterval,
                                   cancellation: CancellationFlag) -> AccountLoginResult? {
        if cancellation.isCancelled { return .cancelled }
        if ProcessInfo.processInfo.systemUptime >= deadline { return .timedOut }
        return nil
    }

    private static func runProcess(executable: URL, arguments: [String], environment: [String: String],
                                   workDirectory: URL, deadline: TimeInterval,
                                   cancellation: CancellationFlag) -> ProcessOutcome {
        if let stopped = stopReason(deadline: deadline, cancellation: cancellation) {
            return stopped == .cancelled ? .cancelled : .timedOut
        }

        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = workDirectory
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        // If the OS delays termination past our cleanup deadline, leave the
        // helper registered until Foundation actually reaps it.
        process.terminationHandler = { finished in
            ManagedSubprocesses.finished(finished)
            cancellation.wake.signal()
        }
        do {
            try ManagedSubprocesses.run(process)
        } catch {
            return .launchFailed
        }

        // Both commands consume exactly one termination signal on success. Don't
        // poll while a person is choosing an account in the browser.
        let left = max(0, deadline - ProcessInfo.processInfo.systemUptime)
        let limit: DispatchTime = deadline == .greatestFiniteMagnitude ? .distantFuture : .now() + left
        let expired = cancellation.wake.wait(timeout: limit) == .timedOut
        if expired || stopReason(deadline: deadline, cancellation: cancellation) != nil {
            stopProcess(process)
            return cancellation.isCancelled ? .cancelled : .timedOut
        }
        return .exited(status: process.terminationStatus, reason: process.terminationReason)
    }

    private static func stopProcess(_ process: Process) {
        let pid = process.processIdentifier
        guard process.isRunning, pid > 1 else { return }
        // A launcher such as npm can leave a worker behind even when the
        // launcher exits promptly. Never signal the application's own group.
        let grouped = getpgid(pid) == pid && getpgrp() != pid
        let target = grouped ? -pid : pid
        func alive() -> Bool {
            grouped ? Darwin.kill(target, 0) == 0 : process.isRunning
        }
        guard alive() else { return }
        _ = Darwin.kill(target, SIGTERM)
        let grace = ProcessInfo.processInfo.systemUptime + 0.12
        while alive(), ProcessInfo.processInfo.systemUptime < grace { usleep(10_000) }
        if alive() { _ = Darwin.kill(target, SIGKILL) }
        let end = ProcessInfo.processInfo.systemUptime + 1.0
        while process.isRunning || alive() {
            if ProcessInfo.processInfo.systemUptime >= end { break }
            usleep(10_000)
        }
    }

    private static func statusResult(_ outcome: ProcessOutcome) -> AccountLoginResult {
        switch outcome {
        case .cancelled: return .cancelled
        case .timedOut: return .timedOut
        case .launchFailed: return .failed
        case .exited(let status, let reason):
            switch (reason, status) {
            case (.exit, 0): return .signedIn
            case (.exit, 1): return .signedOut
            default: return .failed
            }
        }
    }
}
