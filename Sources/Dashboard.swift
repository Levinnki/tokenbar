import AppKit
import SwiftUI
import ServiceManagement
import UserNotifications

enum Format {
    static func token(_ count: Int64) -> String {
        if count < 10_000 { return String(count) }
        let yi = count >= 100_000_000
        let scaled = Double(count) / (yi ? 100_000_000 : 10_000)
        return String(format: scaled >= 1000 ? "%.0f" : (scaled >= 100 ? "%.1f" : "%.2f"), scaled)
            + (yi ? "亿" : "万")
    }
    static func money(_ value: Double) -> String { String(format: "¥%.2f", value) }
    static func date(_ value: Date, _ format: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = format
        return f.string(from: value)
    }
    static func percent(_ fraction: Double) -> String {
        if fraction > 0 && fraction < 0.005 { return "<1%" }
        return String(format: "%.0f%%", fraction * 100)
    }
}

struct DayPoint: Identifiable {
    let id: Date
    let count: Int64
    let label: String
    let tooltip: String
}

@MainActor final class Dashboard: ObservableObject {
    let chart = ChartViewport()
    @Published var readout: Readout? {
        didSet { rebuildUsage() }
    }
    @Published var weekly: [Quota] = []
    @Published var inbox = Inbox()
    @Published var lunaEnabled = UserDefaults.standard.bool(forKey: "lunaEnabled") {
        didSet {
            guard oldValue != lunaEnabled else { return }
            UserDefaults.standard.set(lunaEnabled, forKey: "lunaEnabled")
            stopLuna()
            if lunaEnabled { restoreLuna() }
            saveInbox()
            if !localOnly && !fetching { fetchNews(Channel.allCases, manual: true) }
        }
    }
    @Published private(set) var lunaReview = [PublicPost]()
    @Published private(set) var analyzingLuna = false
    @Published private(set) var lunaError: String?
    private var archive = LunaArchive()
    private var lunaTask: Task<Void, Never>?
    @Published private(set) var navigation = PanelNavigation()
    typealias Page = PanelNavigation.Page
    var page: Page { navigation.page }
    var backTarget: Page { navigation.backTarget }
    var isEditingService: Bool { navigation.isEditingService }
    @Published var panelOpened: Date?
    @Published var theme = Theme.system {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: "style") }
    }
    @Published var connection = ConnectionHealth()
    @Published var fetching = false
    @Published var lastFeedSuccess: Date?
    private var lastFetch = Date.distantPast
    private var useBackup = false
    private var retry: Task<Void, Never>?
    private var feedTask: Task<Void, Never>?
    private var lastTrim = ""
    @Published var loading = false
    @Published var checking = false
    @Published var selected: Date? {
        didSet { chart.reveal(selected); updateSummary() }
    }
    @Published var service = SMAppService.mainApp.status
    @Published var warning = ""
    @Published private(set) var reminderMinimum = UserDefaults.standard.object(forKey: "codexReminderMinimum") as? Int ?? -1
    @Published private(set) var reminderMessage = ""
    private var sendingReminder = false
    @Published var showTotal: Bool {
        didSet { UserDefaults.standard.set(showTotal, forKey: "showTotal"); updateStatus?() }
    }
    @Published var showCodex = UserDefaults.standard.bool(forKey: "showCodex") {
        didSet { UserDefaults.standard.set(showCodex, forKey: "showCodex"); updateStatus?() }
    }
    @Published var localOnly: Bool {
        didSet {
            guard localOnly != oldValue else { return }
            UserDefaults.standard.set(localOnly, forKey: "localOnly")
            retry?.cancel()
            feedTask?.cancel()
            stopLuna()
            fetching = false
            connection = ConnectionHealth()
            updateStatus?()
            if !localOnly { refresh(manual: true) }
        }
    }
    @Published private(set) var agyInstalled = FileManager.default.isExecutableFile(atPath: agyExecutable.path)
    @Published private(set) var catalog: ServiceCatalog
    private(set) var discovered: Set<ServiceID> = []
    private(set) var visible: Readout?
    private(set) var summary = Report()
    private(set) var details: [ServiceUsage] = []
    var services: [UsageService] { catalog.list(discovered) }
    var hasUsage: Bool { !details.isEmpty }
    var updateStatus: (() -> Void)?
    var showAccountSetup: (() -> Void)?
    private var lastCheck = Date.distantPast
    private let reader = MeterReader()
    private let queue = DispatchQueue(label: "TokenBar.usage", qos: .utility)
    private var cal: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    init(serviceDefaults: UserDefaults = .standard) {
        catalog = ServiceCatalog(serviceDefaults)
        let defaults = UserDefaults.standard
        theme = Theme(rawValue: defaults.string(forKey: "style") ?? "") ?? .system
        lastFeedSuccess = defaults.object(forKey: "feedDate") as? Date
        if let data = defaults.data(forKey: "noticeInbox"),
           var saved = try? JSONDecoder().decode(Inbox.self, from: data) {
            saved.update([], now: Date())
            inbox = saved
        }
        showTotal = (defaults.object(forKey: "showTotal") as? Bool) ?? true
        localOnly = defaults.bool(forKey: "localOnly")
        if let data = defaults.data(forKey: "agyWeekly"),
           let quotas = try? JSONDecoder().decode([Quota].self, from: data),
           let checked = quotas.first?.checked, Date().timeIntervalSince(checked) < 86400 {
            weekly = quotas
            lastCheck = checked
        }
        if lunaEnabled { restoreLuna() }
    }

    private var todayStart: Date {
        cal.startOfDay(for: readout?.updated ?? Date())
    }

    private func addDays(_ n: Int, to day: Date) -> Date {
        cal.startOfDay(for: cal.date(byAdding: .day, value: n, to: day)!)
    }

    func selectDay(_ date: Date) {
        let day = cal.startOfDay(for: date)
        let target: Date? = day < todayStart ? day : nil
        if let target {
            if let selected, cal.isDate(selected, inSameDayAs: target) { return }
        } else if selected == nil {
            return
        }
        selected = target
    }

    var asOf: Date {
        let now = readout?.updated ?? Date()
        guard let selected else { return now }
        let day = cal.startOfDay(for: selected)
        guard day < cal.startOfDay(for: now) else { return now }
        return addDays(1, to: day).addingTimeInterval(-0.001)
    }

    func report(at date: Date) -> Report {
        let plan = catalog[.volcano].enabled ? catalog[.volcano].activePlan : nil
        return summarize(visible?.samples ?? [], now: date, timeZone: .current,
                         monthlyYuan: plan?.monthly ?? 0, pricePerYi: plan?.price ?? 0)
    }

    private func updateSummary() {
        let date = asOf
        summary = report(at: date)
        details = details(at: date)
    }

    func details(at date: Date) -> [ServiceUsage] {
        ServiceUsage.group(visible?.samples ?? [], services: services, known: discovered,
                           now: date, timeZone: .current)
    }

    private func rebuildUsage() {
        var data = readout
        discovered.removeAll(keepingCapacity: true)
        for sample in data?.samples ?? [] { discovered.insert(sample.serviceID) }
        if services.contains(where: { !$0.enabled }) {
            data?.samples.removeAll { !catalog.enabled($0.serviceID) }
        }
        if !catalog.subscribed(.codex) { data?.codex = [] }
        if !catalog.enabled(.agy) { data?.failures[.agy] = nil }
        if !catalog.enabled(.claude) { data?.failures[.claude] = nil }
        visible = data
        updateSummary()
        chart.update(visible, selected: selected)
    }

    private func setService(_ service: UsageService?, for id: ServiceID) {
        let wasActive = catalog.subscribed(id)
        catalog.set(service, for: id)
        if id == .agy && !catalog.subscribed(id) {
            connection.record(Self.quotaKey, success: true)
        }
        rebuildUsage()
        updateStatus?()
        if id == .agy, !wasActive, catalog.subscribed(id), !localOnly, !checking, panelOpened != nil {
            fetchQuota()
        }
    }

    func saveService(_ service: UsageService) {
        setService(service, for: service.id)
    }

    func resetService(_ id: ServiceID) {
        setService(nil, for: id)
    }

    func toggleService(_ id: ServiceID) {
        var service = catalog[id]
        service.enabled.toggle()
        saveService(service)
    }

    var days: [DayPoint] { Array(chart.strip.suffix(7)) }

    func step(_ n: Int) {
        let day = cal.startOfDay(for: asOf)
        selectDay(addDays(n, to: day))
    }

    private func updateNavigation(_ change: (inout PanelNavigation) -> Void) {
        var updated = navigation
        change(&updated)
        guard updated != navigation else { return }
        navigation = updated
    }

    func open(_ next: Page) {
        updateNavigation { $0.open(next) }
    }

    func back() {
        updateNavigation { $0.back() }
        if navigation.page == .inbox {
            markInboxRead()
        }
    }

    func resetNavigation() {
        updateNavigation { $0.reset() }
    }

    func beginServiceEdit(adding: Bool) {
        updateNavigation { $0.beginServiceEdit(adding: adding) }
    }

    func cancelServiceEdit() {
        updateNavigation { $0.cancelServiceEdit() }
    }

    private(set) var focusedService: ServiceID?

    func openDetails(_ id: ServiceID? = nil) {
        focusedService = id
        open(.details)
    }

    let txray = TxrayService()
    @Published private(set) var proxy = TxraySnapshot()
    @Published private(set) var proxyBusy = false

    func openTxray(test: Bool = false) {
        open(.txray)
        performTxray(test ? (localOnly ? .validate : .checkAll) : .refresh)
    }

    func performTxray(_ action: TxrayAction, confirmedOnce: Bool = false) {
        guard !proxyBusy else { return }
        switch action {
        case .test: guard !localOnly || confirmedOnce else { return }
        case .checkAll: guard !localOnly else { return }
        default: break
        }
        proxyBusy = true
        DispatchQueue.global(qos: .userInitiated).async { [proxy, txray] in
            let updated = proxy.applying(action, using: txray)
            DispatchQueue.main.async {
                self.proxy = updated
                self.proxyBusy = false
            }
        }
    }
    enum Theme: String, CaseIterable {
        case system = "跟随系统", day = "白天", night = "黑夜"
        var icon: String {
            switch self { case .system: return "circle.lefthalf.filled"; case .day: return "sun.max.fill"; case .night: return "moon.stars.fill" }
        }
        var next: Theme { switch self { case .system: return .day; case .day: return .night; case .night: return .system } }
    }

    var feedFailed: Bool { Channel.allCases.contains { connection.attempts[$0.name] != nil } }
    @Published private(set) var agySignedOut = false
    var usingCachedAGY: Bool { localOnly || !agyInstalled || agySignedOut || connection.attempts[Self.quotaKey] != nil }
    var failedSources: String { connection.blocked.joined(separator: "、") }
    var inFlight: Bool { checking || fetching }

    private func markInboxRead() {
        for item in inbox.items { inbox.markRead(item.id) }
        saveInbox()
    }

    func openInbox() {
        open(.inbox)
        markInboxRead()
    }

    private func restoreLuna() {
        if let data = UserDefaults.standard.data(forKey: "lunaArchive"),
           let saved = try? JSONDecoder().decode(LunaArchive.self, from: data) {
            archive = saved
        }
        archive.rememberRead(inbox)
        refreshLunaInbox(inbox.items.map(\.post) + [inbox.recentAGY].compactMap { $0 })
    }

    private func refreshLunaInbox(_ posts: [PublicPost]) {
        let now = Date()
        archive.ingest(posts, now: now)
        inbox = archive.inbox(now: now)
        lunaReview = archive.review
    }

    private func stopLuna() {
        lunaTask?.cancel()
        lunaTask = nil
        analyzingLuna = false
        lunaError = nil
    }

    private func saveInbox() {
        if lunaEnabled {
            archive.rememberRead(inbox)
            UserDefaults.standard.set(try? JSONEncoder().encode(archive), forKey: "lunaArchive")
        }
        UserDefaults.standard.set(try? JSONEncoder().encode(inbox), forKey: "noticeInbox")
        updateStatus?()
    }

    func launchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            warning = ""
        } catch { warning = "更改登录项失败，请在系统设置中检查。" }
        service = SMAppService.mainApp.status
    }

    func setReminderMinimum(_ value: Int) {
        reminderMinimum = value
        reminderMessage = ""
        UserDefaults.standard.set(value, forKey: "codexReminderMinimum")
        guard value >= 0 else { return }
        Task {
            let granted = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            guard reminderMinimum == value else { return }
            guard granted == true else {
                setReminderMinimum(-1)
                reminderMessage = "未获通知权限，请在系统设置中允许 TokenBar 通知。"
                return
            }
            checkReminders()
        }
    }

    private func checkReminders() {
        guard reminderMinimum >= 0, !sendingReminder, let quotas = visible?.codex else { return }
        let now = Date()
        let minimum = reminderMinimum
        let defaults = UserDefaults.standard
        var sent = defaults.dictionary(forKey: "codexRemindersSent") as? [String: Date] ?? [:]
        let due = CodexReminder.due(in: quotas, minimum: minimum, now: now, sent: sent)
        guard !due.isEmpty else { return }
        sendingReminder = true
        Task {
            defer { sendingReminder = false }
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            guard reminderMinimum == minimum, catalog.subscribed(.codex) else { return }
            guard settings.authorizationStatus == .authorized else {
                reminderMessage = "请在系统设置中允许 TokenBar 通知。"
                return
            }
            let content = UNMutableNotificationContent()
            content.title = quotas.contains { $0.stale(at: now) } ? "Codex 即将重置 · 旧快照，请核对" : "Codex 即将重置"
            content.body = due.map {
                "\($0.quota.windowTitle)额度余 \(Format.percent($0.quota.remaining)) · \(Format.date($0.reset, "M/d HH:mm")) 重置"
            }.joined(separator: "\n")
            content.sound = .default
            let identifier = "codex-" + due.map { $0.key + "-" + String($0.reset.timeIntervalSince1970) }.joined(separator: "-")
            do {
                try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
                for reminder in due { sent[reminder.key] = reminder.reset }
                defaults.set(sent, forKey: "codexRemindersSent")
                reminderMessage = ""
            } catch {
                reminderMessage = "通知发送失败，将在下次刷新时重试。"
            }
        }
    }

    func refresh(manual: Bool = false) {
        if !loading {
            loading = true
            queue.async { [reader] in
                let result = reader.scan()
                DispatchQueue.main.async {
                    self.readout = result
                    self.loading = false
                    self.updateStatus?()
                    self.checkReminders()
                }
            }
        }
        let now = Date()
        if Pacific.day(now) != lastTrim {
            lastTrim = Pacific.day(now)
            if lunaEnabled { refreshLunaInbox([]) } else { inbox.update([], now: now) }
            saveInbox()
        }
        guard !localOnly else { return }
        if !checking && (manual || now.timeIntervalSince(lastCheck) >= 900) { fetchQuota() }
        if !fetching && (manual || now.timeIntervalSince(lastFetch) >= 299) { fetchNews(Channel.allCases, manual: manual) }
    }

    private static let quotaKey = "AGY 额度"

    private func fetchQuota() {
        guard catalog.subscribed(.agy) else { return }
        lastCheck = Date()
        agyInstalled = FileManager.default.isExecutableFile(atPath: agyExecutable.path)
        guard agyInstalled else {
            agySignedOut = false
            connection.record(Self.quotaKey, success: true)
            finishRefresh()
            return
        }
        checking = true
        Task {
            let result = await Task.detached(priority: .utility) { try? requestAgyQuotas() }.value
            // Skipping Google login is valid. Only diagnose a failed query, so
            // working accounts incur no additional process on normal refresh.
            var signedOut = false
            if result == nil, !localOnly, catalog.subscribed(.agy) {
                let status = await AccountLogin.run(.agy, executable: agyExecutable, timeout: 8)
                signedOut = status == .signedOut
            }
            checking = false
            guard !localOnly, catalog.subscribed(.agy) else { return }
            agySignedOut = signedOut
            if let result {
                weekly = result
                UserDefaults.standard.set(try? JSONEncoder().encode(result), forKey: "agyWeekly")
            }
            connection.record(Self.quotaKey, success: result != nil || signedOut)
            finishRefresh()
        }
    }

    private func fetchNews(_ channels: [Channel], manual: Bool = false) {
        fetching = true
        if channels.count == Channel.allCases.count { lastFetch = Date() }
        let backup = useBackup
        feedTask = Task {
            let result = await FeedClient.fetch(channels, backup: backup)
            guard !Task.isCancelled else { return }
            fetching = false
            useBackup = !result.failed.isEmpty && !backup
            for channel in channels {
                connection.record(channel.name, success: !result.failed.contains(channel))
            }
            if Channel.allCases.allSatisfy({ connection.attempts[$0.name] == nil }) {
                lastFeedSuccess = Date()
                UserDefaults.standard.set(lastFeedSuccess, forKey: "feedDate")
            }
            processPosts(result.posts, manual: manual)
            finishRefresh()
        }
    }

    func processPosts(_ posts: [PublicPost], manual: Bool) {
        guard !localOnly else { return }
        if lunaEnabled { refreshLunaInbox(posts) } else { inbox.update(posts, now: Date()) }
        if page == .inbox { openInbox() } else { saveInbox() }

        guard lunaEnabled, lunaTask == nil else { return }
        let batch = archive.batch(now: Date(), manual: manual)
        guard !batch.isEmpty else {
            if lunaReview.isEmpty { lunaError = nil }
            return
        }
        analyzingLuna = true
        lunaError = nil
        lunaTask = Task {
            do {
                let decisions = try await LunaClient.classify(batch)
                guard !Task.isCancelled, lunaEnabled, !localOnly else { return }
                archive.apply(decisions, for: batch)
            } catch {
                guard !Task.isCancelled, lunaEnabled, !localOnly else { return }
                archive.failed(batch, now: Date())
                lunaError = ((error as? LunaClient.Failure) ?? .unavailable).message
            }
            analyzingLuna = false
            lunaTask = nil
            refreshLunaInbox([])
            if page == .inbox { openInbox() } else { saveInbox() }
        }
    }

    func reconnect() {
        guard !localOnly else { return }
        retry?.cancel()
        retry = nil
        if !checking && connection.attempts[Self.quotaKey] != nil { fetchQuota() }
        let failed = Channel.allCases.filter { connection.attempts[$0.name] != nil }
        if !fetching && !failed.isEmpty { fetchNews(failed) }
    }

    private func finishRefresh() {
        updateStatus?()
        guard !inFlight else { return }
        retry?.cancel()
        guard connection.highest > 0 else { return }
        let delay: UInt64 = connection.blocked.isEmpty ? 15 : 60
        retry = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: delay * 1_000_000_000) }
            catch { return }
            self?.reconnect()
        }
    }
}
