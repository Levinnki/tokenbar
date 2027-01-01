import Foundation

@main struct AccountLoginChecks {
    @MainActor static func main() async throws {
        let args = CommandLine.arguments
        let provider = AccountProvider(rawValue: args[1])!
        let executable = args[2] == "nil" ? nil : URL(fileURLWithPath: args[2])
        let mode = args[3]
        let timeout = Double(args[4])!
        let ready = args[5]

        // A second registered process detects accidental global shutdown.
        let sibling = Process()
        if mode == "cancel" || mode == "timeout" {
            sibling.executableURL = URL(fileURLWithPath: args[6])
            sibling.standardInput = FileHandle.nullDevice
            sibling.standardOutput = FileHandle.nullDevice
            sibling.standardError = FileHandle.nullDevice
            try ManagedSubprocesses.run(sibling)
        }
        defer {
            if sibling.isRunning {
                sibling.terminate()
                sibling.waitUntilExit()
            }
            ManagedSubprocesses.finished(sibling)
        }

        let task = Task { @MainActor in
            if mode == "preCancel" {
                withUnsafeCurrentTask { $0?.cancel() }
            }
            if mode == "check" || mode == "timeout" {
                return await AccountLogin.run(provider, executable: executable, timeout: timeout)
            }
            return await AccountLogin.run(provider, executable: executable, signIn: true, timeout: timeout)
        }
        if mode == "cancel" {
            let deadline = ProcessInfo.processInfo.systemUptime + 3
            while !FileManager.default.fileExists(atPath: ready),
                  ProcessInfo.processInfo.systemUptime < deadline {
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            task.cancel()
        }
        let result = await task.value
        if (mode == "cancel" || mode == "timeout") && !sibling.isRunning {
            print("unrelated process stopped")
        }
        switch result {
        case .signedIn: print("signedIn")
        case .signedOut: print("signedOut")
        case .providers(let count): print("providers=\(count)")
        case .unavailable: print("unavailable")
        case .failed: print("failed")
        case .timedOut: print("timedOut")
        case .cancelled: print("cancelled")
        }
    }
}
