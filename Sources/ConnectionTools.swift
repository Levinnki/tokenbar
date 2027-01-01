import Foundation

/// Search only known installation directories. Preserve the entry-point name
/// when following a symlink, since CLI wrappers can dispatch on argv[0].
enum ConnectionTools {
    static func find(_ name: String, home: URL, systemBins: [URL]) -> URL? {
        let special: String
        switch name {
        case "claude": special = ".claude/local"
        case "opencode": special = ".opencode/bin"
        default: return nil
        }
        let userBins = local(home) ? [".local/bin", special, ".npm-global/bin"].map {
            home.appendingPathComponent($0, isDirectory: true)
        } : []
        for directory in userBins + systemBins where local(directory) {
            let tool = directory.appendingPathComponent(name, isDirectory: false)
            if isExecutable(tool) { return tool }
        }
        return nil
    }

    static func isExecutable(_ url: URL) -> Bool {
        guard local(url), FileManager.default.isExecutableFile(atPath: url.path) else { return false }
        return (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
    }

    private static func local(_ url: URL) -> Bool {
        guard url.isFileURL, url.baseURL == nil,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              ["", "localhost"].contains(parts.host?.lowercased() ?? ""),
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.query == nil, parts.fragment == nil,
              let path = parts.percentEncodedPath.removingPercentEncoding else { return false }
        return path.hasPrefix("/") && path.rangeOfCharacter(from: .controlCharacters) == nil
    }

    static func openCodeScript(_ executable: URL) -> String? {
        guard local(executable), executable.lastPathComponent == "opencode" else { return nil }
        let path = executable.path.replacingOccurrences(of: "'", with: #"'\''"#)
        return """
        #!/bin/sh
        /bin/rm -f "$0"
        cd "$HOME" || exit 1
        exec '\(path)' auth login

        """
    }
}
