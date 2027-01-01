import Foundation

/// Deliberately ignores cancellation until released, like a late browser callback.
private actor SimulatedCLI {
    var calls: [String] = []
    var pending: CheckedContinuation<AccountLoginResult, Never>?

    func run(_ provider: AccountProvider, executable: URL?, signIn: Bool,
             timeout: TimeInterval) async -> AccountLoginResult {
        precondition(executable?.lastPathComponent == provider.tool)
        precondition(timeout > 0 && timeout <= (signIn ? 180 : 10))
        calls.append(provider.tool + (signIn ? " login" : " status"))
        guard signIn else { return .signedOut }
        return await withCheckedContinuation { pending = $0 }
    }

    func complete(_ result: AccountLoginResult) {
        precondition(pending != nil)
        pending?.resume(returning: result)
        pending = nil
    }
}

@main enum AccountSetupChecks {
    @MainActor static func until(_ predicate: () async -> Bool) async throws {
        for _ in 0..<200 {
            if await predicate() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        fatalError("Setup did not reach expected state")
    }

    @MainActor static func main() async throws {
        let domain = "TokenBarTest." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        precondition(SetupPreferences.needsWelcome(defaults))
        defaults.set(Data(), forKey: "noticeInbox")
        precondition(!SetupPreferences.needsWelcome(defaults))
        defaults.removeObject(forKey: "noticeInbox")
        defaults.set(false, forKey: "localOnly")
        precondition(!SetupPreferences.needsWelcome(defaults))
        defaults.set(false, forKey: SetupPreferences.key)
        precondition(SetupPreferences.needsWelcome(defaults))
        defaults.set(true, forKey: SetupPreferences.key)
        precondition(!SetupPreferences.needsWelcome(defaults))
        precondition(AccountProvider.codex.installGuide.host == "developers.openai.com")
        precondition(AccountProvider.agy.installGuide.host == "antigravity.google")
        precondition(AccountProvider.claude.installGuide.host == "code.claude.com")
        precondition(AccountProvider.opencode.installGuide.host == "opencode.ai")
        precondition(AccountProvider.claude.loginCommand == "claude auth login")
        // A remote file URL must never be reduced to the same local path.
        let fake = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try "#!/bin/sh\nexit 0\n".write(to: fake, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: fake) }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fake.path)
        var remote = URLComponents(url: fake, resolvingAgainstBaseURL: false)!
        remote.host = "elsewhere.invalid"
        let rejected = await AccountLogin.run(.codex, executable: remote.url, timeout: 3)
        precondition(rejected == .unavailable, "Remote host accepted")

        let cli = SimulatedCLI()
        var installed: Set<AccountProvider> = [.codex]
        var launches = 0
        let setup = AccountSetup(locate: { provider in
            installed.contains(provider) ? URL(fileURLWithPath: "/synthetic/" + provider.tool) : nil
        }, openTerminal: { url in
            precondition(url.lastPathComponent == "opencode")
            launches += 1
            return launches == 1
        }, run: { await cli.run($0, executable: $1, signIn: $2, timeout: $3) })

        setup.check(localOnly: true)
        setup.signIn(.codex)
        setup.signIn(.opencode)
        precondition(launches == 0 && AccountProvider.allCases.allSatisfy { setup.states[$0] == .paused })
        setup.check(localOnly: false)
        setup.signIn(.agy)
        try await until { setup.states[.codex] == .ready(.signedOut) }
        precondition(setup.states[.agy] == .ready(.unavailable))
        let first = await cli.calls
        precondition(first == ["codex status"])

        installed.insert(.agy)
        setup.check(localOnly: false)
        try await until { setup.states == [.codex: .ready(.signedOut), .agy: .ready(.signedOut),
                                         .claude: .ready(.unavailable), .opencode: .ready(.unavailable)] }
        setup.signIn(.codex)
        setup.signIn(.codex)
        setup.signIn(.agy)
        setup.check(localOnly: false)
        precondition(setup.signingIn)
        try await until { await cli.pending != nil }
        let calls = await cli.calls
        precondition(calls.count == 4 && calls.last == "codex login")
        precondition(calls.filter { $0 == "agy status" }.count == 1)
        await cli.complete(.signedIn)
        try await until { setup.states[.codex] == .ready(.signedIn) }
        setup.signIn(.codex)
        precondition(!setup.signingIn)

        setup.signIn(.agy)
        try await until { await cli.pending != nil }
        setup.cancel(.agy)
        await cli.complete(.signedIn)
        try await Task.sleep(nanoseconds: 20_000_000)
        precondition(setup.states[.agy] == .ready(.cancelled))
        setup.signIn(.agy)
        try await until { await cli.pending != nil }
        await cli.complete(.timedOut)
        try await until { setup.states[.agy] == .ready(.timedOut) }
        setup.signIn(.agy)
        try await until { await cli.pending != nil }
        setup.stop()
        await cli.complete(.signedIn)
        try await Task.sleep(nanoseconds: 20_000_000)
        precondition(setup.states.isEmpty && !setup.signingIn)

        installed = [.claude, .opencode]
        setup.check(localOnly: false)
        try await until { setup.states[.claude] == .ready(.signedOut) && setup.states[.opencode] == .ready(.signedOut) }
        setup.signIn(.claude)
        setup.signIn(.opencode)
        try await until { await cli.pending != nil }
        precondition(launches == 0)
        await cli.complete(.signedIn)
        try await until { setup.states[.claude] == .ready(.signedIn) }
        setup.signIn(.opencode)
        setup.signIn(.opencode)
        try await until { setup.states[.opencode] == .terminal }
        precondition(launches == 1 && !setup.signingIn)
        setup.returnedFromTerminal()
        try await until { setup.states[.opencode] == .ready(.signedOut) }
        let allCalls = await cli.calls
        precondition(allCalls.filter { $0 == "opencode status" }.count == 2)
        precondition(!allCalls.contains("opencode login"))
        setup.signIn(.opencode)
        try await until { setup.states[.opencode] == .ready(.failed) }
        setup.stop()
    }
}
