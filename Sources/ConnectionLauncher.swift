import AppKit

enum ConnectionLauncher {
    static func executable(_ provider: AccountProvider,
                           home: URL = FileManager.default.homeDirectoryForCurrentUser,
                           bins: [URL] = ["/opt/homebrew/bin", "/usr/local/bin"].map { URL(fileURLWithPath: $0) },
                           applications: URL = URL(fileURLWithPath: "/Applications")) -> URL? {
        if let url = ConnectionTools.find(provider.tool, home: home, systemBins: bins) { return url }
        guard provider == .opencode else { return nil }
        // OpenCode Desktop can install its helper without a shell symlink.
        for directory in [home.appendingPathComponent("Applications"), applications] {
            let helper = directory.appendingPathComponent("OpenCode.app/Contents/Resources/opencode-cli")
            if ConnectionTools.isExecutable(helper) { return helper }
        }
        return nil
    }

    /// OpenCode needs a TTY for the picker, keys and device codes. Keep those
    /// inside the user's Terminal session. The script contains only the tool path.
    @MainActor static func openPicker(_ executable: URL) async -> Bool {
        do {
            let command = try prepareCommand(executable)
            let directory = command.deletingLastPathComponent()
            let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
            do {
                _ = try await NSWorkspace.shared.open([command], withApplicationAt: terminal, configuration: .init())
            } catch {
                try? FileManager.default.removeItem(at: directory)
                return false
            }
            // The command removes itself on launch. Also clean up the directory
            // and any leftover script if the user declined to open Terminal.
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 180) {
                try? FileManager.default.removeItem(at: directory)
            }
            return true
        } catch { return false }
    }

    static func prepareCommand(_ executable: URL, temporaryDirectory: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let fm = FileManager.default
        let directory = temporaryDirectory.appendingPathComponent("TokenBar-\(UUID().uuidString)", isDirectory: true)
        let ownerOnly: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        guard ConnectionTools.isExecutable(executable) else { throw CocoaError(.fileReadNoPermission) }
        try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: ownerOnly)
        do {
            var tool = executable
            if executable.lastPathComponent == "opencode-cli" {
                tool = directory.appendingPathComponent("opencode")
                try fm.createSymbolicLink(at: tool, withDestinationURL: executable)
            }
            let command = directory.appendingPathComponent("OpenCode.command")
            guard let script = ConnectionTools.openCodeScript(tool),
                  fm.createFile(atPath: command.path, contents: Data(script.utf8), attributes: ownerOnly)
            else { throw CocoaError(.fileWriteUnknown) }
            return command
        } catch {
            try? fm.removeItem(at: directory)
            throw error
        }
    }
}
