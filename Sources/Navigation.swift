struct PanelNavigation: Equatable {
    enum Page: Equatable {
        case usage, preferences, services, details, inbox, txray
    }

    private static let historyLimit = 64

    private(set) var page: Page = .usage
    private var history: [Page] = []
    enum ServiceEdit { case add, edit }
    private(set) var serviceEdit: ServiceEdit?
    var isEditingService: Bool { serviceEdit != nil }

    var backTarget: Page {
        if isEditingService { return .services }
        return history.last ?? .usage
    }

    mutating func open(_ next: Page) {
        if next == .usage { reset(); return }
        guard next != page else { return }
        cancelServiceEdit()
        if page != .usage {
            history.append(page)
            if history.count > Self.historyLimit {
                history.removeFirst(history.count - Self.historyLimit)
            }
        }
        page = next
    }

    mutating func beginServiceEdit(adding: Bool) {
        guard page == .services else { return }
        serviceEdit = adding ? .add : .edit
    }

    mutating func cancelServiceEdit() {
        serviceEdit = nil
    }

    mutating func back() {
        if isEditingService {
            cancelServiceEdit()
            return
        }
        page = history.popLast() ?? .usage
    }

    mutating func reset() {
        page = .usage
        history.removeAll(keepingCapacity: true)
        serviceEdit = nil
    }
}
