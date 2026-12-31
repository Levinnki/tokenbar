import Foundation

#if LEGACY_NAVIGATION
// Before navigation history, changing pages replaced the current page.
// The editor lived in the services view and disappeared when leaving it.
private struct PanelNavigation {
    enum Page { case usage, preferences, services, details, inbox, txray }
    var page = Page.usage
    var backTarget: Page { .usage }
    var isEditingService = false

    mutating func open(_ next: Page) {
        if next != .services { isEditingService = false }
        page = next
    }

    mutating func beginServiceEdit(adding: Bool) { isEditingService = true }
    mutating func cancelServiceEdit() { isEditingService = false }
    mutating func back() { open(.usage) }
    mutating func reset() { open(.usage) }
}
#endif

#if DASHBOARD_NAVIGATION
@main
struct DashboardNavigationChecks {
    private static func targetName<Page>(_ page: Page?) -> String {
        page.map { String(describing: $0) } ?? "-"
    }

    @MainActor
    static func main() {
        let defaults = UserDefaults.standard
        for key in ["noticeInbox", "lunaArchive", "lunaEnabled", "localOnly"] {
            defaults.removeObject(forKey: key)
        }
        let model = Dashboard()
        let now = Date()

        func persistedUnread() -> Int {
            guard let data = defaults.data(forKey: "noticeInbox"),
                  let inbox = try? JSONDecoder().decode(Inbox.self, from: data) else { return 0 }
            return inbox.unread
        }

        var nextPost = 0
        for action in CommandLine.arguments.dropFirst() {
            switch action {
            case "preferences": model.open(.preferences)
            case "services": model.open(.services)
            case "details": model.open(.details)
            case "txray": model.open(.txray)
            case "inbox": model.openInbox()
            case "post":
                nextPost += 1
                let channel: Channel = nextPost.isMultiple(of: 2) ? .google : .tibo
                let post = PublicPost(channel: channel, id: String(9000 + nextPost),
                                      text: "Reset tomorrow.",
                                      published: now.addingTimeInterval(-Double(nextPost)))
                model.processPosts([post], manual: false)
            case "back": model.back()
            case "reset": model.resetNavigation()
            default: fatalError("Unknown action \(action)")
            }
            let target = model.page == .usage ? "-" : targetName(model.backTarget)
            let busy = model.loading || model.checking || model.fetching ? "busy" : "idle"
            print(model.page, target, model.inbox.unread, persistedUnread(), busy)
        }
    }
}
#else
@main
struct NavigationChecks {
    private static func targetName<Page>(_ page: Page?) -> String {
        page.map { String(describing: $0) } ?? "-"
    }

    static func main() {
        var navigation = PanelNavigation()
        for action in CommandLine.arguments.dropFirst() {
            switch action {
            case "preferences": navigation.open(.preferences)
            case "services": navigation.open(.services)
            case "details": navigation.open(.details)
            case "inbox": navigation.open(.inbox)
            case "txray": navigation.open(.txray)
            case "add", "edit": navigation.beginServiceEdit(adding: action == "add")
            case "cancel": navigation.cancelServiceEdit()
            case "back": navigation.back()
            case "reset": navigation.reset()
            default: fatalError("Unknown action \(action)")
            }

            // Home has no visible back button.
            let target: String
            if navigation.page == .usage {
                target = "-"
            } else {
                target = targetName(navigation.backTarget)
            }
            print(navigation.page, target, navigation.isEditingService ? "editing" : "idle")
        }
    }
}
#endif
