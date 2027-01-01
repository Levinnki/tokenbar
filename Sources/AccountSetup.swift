import Foundation
import Combine

enum SetupPreferences {
    static let key = "completedAccountSetup.v1"

    static func needsWelcome(_ defaults: UserDefaults) -> Bool {
        if let done = defaults.object(forKey: key) as? Bool { return !done }
        // Previous versions saved noticeInbox on the first refresh, even offline.
        // Don't interrupt an upgrade or silently change an existing user's settings.
        let previous = ["noticeInbox", "usageServices.v1", "agyWeekly", "feedDate", "style",
                        "showTotal", "localOnly", "codexReminderMinimum", "showCodex"]
        return !previous.contains { defaults.object(forKey: $0) != nil }
    }
}

extension AccountProvider {
    var name: String { self == .codex ? "OpenAI" : "Google" }
    var tool: String { self == .codex ? "codex" : "agy" }
    var installGuide: URL {
        URL(string: self == .codex ? "https://developers.openai.com/codex/cli/"
            : "https://antigravity.google/docs/getting-started/?app=antigravity&tab=cli")!
    }
}

/// Exists only while the setup window is open. No account IDs, auth URLs or
/// CLI output enter the model. A successful login is verified by the CLI.
@MainActor final class AccountSetup: ObservableObject {
    enum State: Equatable {
        case checking, waiting, paused, ready(AccountLoginResult)
    }
    typealias Runner = @Sendable (AccountProvider, URL?, Bool, TimeInterval) async -> AccountLoginResult
    private let locate: (AccountProvider) -> URL?
    private let run: Runner
    private var jobs: [AccountProvider: Task<Void, Never>] = [:]
    private var paused = false
    @Published private(set) var states: [AccountProvider: State] = [:]

    init(locate: @escaping (AccountProvider) -> URL?,
         run: @escaping Runner = { await AccountLogin.run($0, executable: $1, signIn: $2, timeout: $3) }) {
        self.locate = locate
        self.run = run
    }

    var signingIn: Bool { states.values.contains(.waiting) }

    func check(localOnly: Bool) {
        guard localOnly || !signingIn else { return }
        stop()
        paused = localOnly
        for provider in AccountProvider.allCases {
            if localOnly { states[provider] = .paused }
            else { start(provider, signIn: false) }
        }
    }

    func signIn(_ provider: AccountProvider) {
        guard !paused, !signingIn, jobs[provider] == nil,
              case .ready(let status) = states[provider],
              status != .signedIn && status != .unavailable else { return }
        start(provider, signIn: true)
    }

    private func start(_ provider: AccountProvider, signIn: Bool) {
        guard let executable = locate(provider) else {
            states[provider] = .ready(.unavailable)
            return
        }
        states[provider] = signIn ? .waiting : .checking
        let execute = run
        jobs[provider] = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let result = await execute(provider, executable, signIn, signIn ? 180 : 8)
            guard !Task.isCancelled, let self else { return }
            self.jobs[provider] = nil
            self.states[provider] = .ready(result)
        }
    }

    func cancel(_ provider: AccountProvider) {
        jobs.removeValue(forKey: provider)?.cancel()
        states[provider] = .ready(.cancelled)
    }

    func stop() {
        jobs.values.forEach { $0.cancel() }
        jobs.removeAll()
        paused = true
        states.removeAll()
    }
}
