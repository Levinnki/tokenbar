import Foundation

@main enum ConnectionToolChecks {
    static let files = FileManager.default

    static func executable(_ url: URL) throws {
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: url)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    static func hosted(_ url: URL, _ host: String) -> URL {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        parts.host = host
        return parts.url!
    }

    static func checkSearch(_ root: URL, _ name: String, _ special: String, _ other: String) throws {
        let home = root.appendingPathComponent(name, isDirectory: true)
        let bins = ["second", "first"].map { root.appendingPathComponent($0, isDirectory: true) }
        let dirs = [".local/bin", special, ".npm-global/bin"].map {
            home.appendingPathComponent($0, isDirectory: true)
        } + bins
        let candidates = dirs.map { $0.appendingPathComponent(name) }
        func find() -> URL? {
            ConnectionTools.find(name, home: home, systemBins: bins)
        }

        // Decoys in PATH, the process home and the other tool's private directory.
        try executable(root.appendingPathComponent("path-bin/\(name)"))
        try executable(root.appendingPathComponent(".local/bin/\(name)"))
        try executable(home.appendingPathComponent("\(other)/\(name)"))
        precondition(find() == nil)
        for candidate in candidates.reversed() {
            try executable(candidate)
            precondition(find() == candidate, "Expected \(candidate)")
        }
        for candidate in candidates {
            precondition(find() == candidate)
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: candidate.path)
        }
        precondition(find() == nil)

        let local = candidates[0]
        let link = candidates[1]
        let fallback = candidates[2]
        try files.removeItem(at: local)
        try files.createDirectory(at: local, withIntermediateDirectories: false)
        try files.removeItem(at: link)
        let target = home.appendingPathComponent("target")
        try files.createSymbolicLink(at: link, withDestinationURL: target)
        try executable(fallback)
        precondition(find() == fallback)
        try executable(target)
        precondition(find() == link)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        precondition(find() == fallback)
        try files.removeItem(at: target)
        try files.createDirectory(at: target, withIntermediateDirectories: false)
        precondition(find() == fallback, "A link to a searchable directory is not a tool")
    }

    static func checkInputs(_ root: URL) throws {
        let home = root.appendingPathComponent("synthetic", isDirectory: true)
        let bin = home.appendingPathComponent(".local/bin", isDirectory: true)
        let tool = bin.appendingPathComponent("opencode")
        try executable(tool)
        try executable(bin.appendingPathComponent("unknown"))
        for name in ["", "OpenCode", "unknown", "./opencode", "../bin/opencode"] {
            precondition(ConnectionTools.find(name, home: home, systemBins: [bin]) == nil)
        }
        let fallback = root.appendingPathComponent("fallback", isDirectory: true)
        let backup = fallback.appendingPathComponent("opencode")
        try executable(backup)
        var web = URLComponents(url: home, resolvingAgainstBaseURL: false)!
        web.scheme = "https"
        web.host = "example.invalid"
        let invalid = [hosted(home, "remote.invalid"), URL(string: "file:synthetic")!, web.url!]
        for bad in invalid {
            let badBin = bad.appendingPathComponent(".local/bin", isDirectory: true)
            precondition(ConnectionTools.find("opencode", home: bad, systemBins: [badBin, fallback]) == backup)
            precondition(ConnectionTools.openCodeScript(badBin.appendingPathComponent("opencode")) == nil)
        }
        let localhost = hosted(bin, "localhost")
        precondition(ConnectionTools.find("opencode", home: fallback, systemBins: [localhost])?.path == tool.path)
        let script = ConnectionTools.openCodeScript(hosted(tool, "localhost"))
        precondition(script != nil && script == ConnectionTools.openCodeScript(tool))
    }

    static func checkScript() {
        let path = "/synthetic/a b'c$HOME`id`;$(id)'/opencode"
        let url = URL(fileURLWithPath: path, isDirectory: false)
        let expected = [
            "#!/bin/sh",
            #"/bin/rm -f "$0""#,
            #"cd "$HOME" || exit 1"#,
            #"exec '/synthetic/a b'\''c$HOME`id`;$(id)'\''/opencode' auth login"#,
        ].joined(separator: "\n")
        let script = ConnectionTools.openCodeScript(url)
        precondition(script == expected || script == expected + "\n")
        for relative in ["opencode", "bin/opencode", "file:bin/opencode"] {
            precondition(ConnectionTools.openCodeScript(URL(string: relative)!) == nil, relative)
        }
        for name in ["claude", "OpenCode", "myopencode", "opencode.sh", "opencode auth login"] {
            precondition(ConnectionTools.openCodeScript(url.deletingLastPathComponent()
                .appendingPathComponent(name)) == nil)
        }
        for control in ["%00", "%09", "%0A", "%0D", "%1B", "%7F", "%C2%85"] {
            let bad = URL(string: "file:///synthetic/a\(control)b/opencode")!
            precondition(ConnectionTools.openCodeScript(bad) == nil, control)
        }
    }

    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try checkSearch(root, "claude", ".claude/local", ".opencode/bin")
        try checkSearch(root, "opencode", ".opencode/bin", ".claude/local")
        try checkInputs(root)
        checkScript()
    }
}
