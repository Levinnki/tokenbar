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
    var name: String {
        switch self {
        case .codex: return "OpenAI"
        case .agy: return "Google"
        case .claude: return "Claude"
        case .opencode: return "OpenCode"
        }
    }
    var tool: String { rawValue }
    var loginCommand: String { ([tool] + loginArguments).joined(separator: " ") }
    var installGuide: URL {
        switch self {
        case .codex: return URL(string: "https://developers.openai.com/codex/cli/")!
        case .agy: return URL(string: "https://antigravity.google/docs/getting-started/?app=antigravity&tab=cli")!
        case .claude: return URL(string: "https://code.claude.com/docs/en/quickstart")!
        case .opencode: return URL(string: "https://opencode.ai/docs/")!
        }
    }
}

/// Exists only while the setup window is open. No account IDs, auth URLs or
/// CLI output enter the model. A successful login is verified by the CLI.
@MainActor final class AccountSetup: ObservableObject {
    enum State: Equatable {
        case checking, waiting, paused, terminal, ready(AccountLoginResult)
    }
    typealias Runner = @Sendable (AccountProvider, URL?, Bool, TimeInterval) async -> AccountLoginResult
    private let locate: (AccountProvider) -> URL?
    private let run: Runner
    private let openTerminal: @MainActor (URL) async -> Bool
    private var jobs: [AccountProvider: Task<Void, Never>] = [:]
    private var paused = false
    @Published private(set) var states: [AccountProvider: State] = [:]

    init(locate: @escaping (AccountProvider) -> URL?,
         openTerminal: @escaping @MainActor (URL) async -> Bool,
         run: @escaping Runner = { await AccountLogin.run($0, executable: $1, signIn: $2, timeout: $3) }) {
        self.locate = locate
        self.run = run
        self.openTerminal = openTerminal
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

    func returnedFromTerminal() {
        guard !paused, !signingIn, states[.opencode] == .terminal else { return }
        start(.opencode, signIn: false)
    }

    private func start(_ provider: AccountProvider, signIn: Bool) {
        guard let executable = locate(provider) else {
            states[provider] = .ready(.unavailable)
            return
        }
        states[provider] = signIn ? .waiting : .checking
        let execute = run, launch = openTerminal
        jobs[provider] = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let state: State
            if provider == .opencode && signIn {
                // Opening the picker does not prove a provider was connected.
                state = await launch(executable) ? .terminal : .ready(.failed)
            } else {
                state = .ready(await execute(provider, executable, signIn, signIn ? 180 : 8))
            }
            guard !Task.isCancelled, let self else { return }
            self.jobs[provider] = nil
            self.states[provider] = state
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
