import Foundation

struct TaskShelf {
    private(set) var hidden: Set<String>
    private(set) var recent = [String]()
    private let defaults: UserDefaults
    private static let key = "timelineHiddenTasks"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        hidden = Set(defaults.stringArray(forKey: Self.key) ?? [])
    }
    mutating func hide(_ id: String) {
        guard hidden.insert(id).inserted else { return }
        recent.append(id)
        defaults.set(hidden.sorted(), forKey: Self.key)
    }
    mutating func restore(_ ids: [String]) {
        hidden.subtract(ids)
        recent.removeAll(where: ids.contains)
        defaults.set(hidden.sorted(), forKey: Self.key)
    }
    mutating func expire() { recent = [] }
    func label(for records: [TaskRecord]) -> String? {
        guard let last = recent.last else { return nil }
        if recent.count > 1 { return "已收起 \(recent.count) 项任务" }
        guard let row = records.first(where: { $0.id == last }) else { return nil }
        return (row.phase.finished ? "已归档「" : "已隐藏「") + row.title + "」"
    }
}

struct StopPrompt {
    let title: String
    let message: String
}
