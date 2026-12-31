import Foundation

enum Phase: String, Codable {
    case running, blocked, waiting, stopped, done

    var label: String {
        switch self {
        case .running: return "进行中"
        case .blocked: return "遇到阻塞"
        case .waiting: return "需要确认"
        case .stopped: return "已终止"
        case .done: return "已完成"
        }
    }

    var needsAttention: Bool { self == .blocked || self == .waiting }
    var finished: Bool { self == .done || self == .stopped }
}

struct TaskRecord: Identifiable, Codable, Equatable {
    let id: String
    let source: String
    let title: String
    let steps: [String]
    let completed: Int
    let phase: Phase
    let note: String
    let created: Int64
    let updated: Int64

    var time: Date { Date(timeIntervalSince1970: Double(updated) / 1000) }
    var headline: String { phase.label }
    var currentStep: String {
        if !note.isEmpty { return note }
        return !phase.finished && steps.indices.contains(completed) ? steps[completed] : phase.label
    }
    var progressLabel: String {
        if steps.isEmpty {
            let end = phase.finished ? time : Date()
            let duration = end.timeIntervalSince1970 - Double(created)/1000
            return "\(max(0, Int(duration / 60))) 分钟"
        }
        return "\(completed * 100 / steps.count)%"
    }
}

struct Overview {
    let active: [TaskRecord]
    let completed: [TaskRecord]
    var recent: [TaskRecord] { Array(completed.prefix(4)) }
    let percent: Int

    init(_ records: [TaskRecord]) {
        let sorted = records.sorted {
            if $0.phase.needsAttention != $1.phase.needsAttention {
                return $0.phase.needsAttention
            }
            if $0.updated != $1.updated { return $0.updated > $1.updated }
            return $0.id < $1.id
        }
        let open = sorted.filter { !$0.phase.finished }
        active = open
        completed = sorted.filter { $0.phase.finished }
        let finished = open.reduce(0) { $0 + $1.completed }
        let total = open.reduce(0) { $0 + $1.steps.count }
        percent = total == 0 ? 0 : 100 * finished / total
    }

    var statusText: String {
        let count = "\(active.count) 项"
        if active.isEmpty || active.contains(where: { $0.steps.isEmpty }) { return count }
        return count + " \(percent)%"
    }

    func cards(detailID: String?) -> [TaskRecord] {
        let visible = active.isEmpty ? recent : active
        guard let detailID, !visible.contains(where: { $0.id == detailID }),
              let selected = completed.first(where: { $0.id == detailID }) else {
            return visible
        }
        // A queued notification can refer to a result outside the last four.
        if active.isEmpty { return [selected] + recent.prefix(3) }
        return [selected] + active
    }
}

struct Presentation {
    var expanded = false
    var notice: TaskRecord?
    var detailID: String?
    private(set) var overview: Overview?
    private var completedIDs = Set<String>()

    // Only transitions notify. Restoring an existing session never repeats old alerts.
    mutating func apply(_ records: [TaskRecord]) -> [TaskRecord] {
        let old = overview
        let next = Overview(records)
        overview = next
        let previous = Dictionary(uniqueKeysWithValues: (old?.active ?? []).map { ($0.id, $0.phase) })
        if next.active.contains(where: { previous[$0.id] == nil }) { expanded = true }
        if !previous.isEmpty && next.active.isEmpty { expanded = false }
        if let selected = detailID, !records.contains(where: { $0.id == selected }) {
            detailID = nil
        }
        if let current = notice, !records.contains(where: { $0.id == current.id && $0.phase == current.phase }) {
            notice = nil
        }
        // A short task can start and finish between two refreshes.
        let completed = next.completed
        let completions = completed.filter { !completedIDs.contains($0.id) }
        completedIDs = Set(completed.map(\.id))
        guard old != nil else { return [] }
        let warnings = next.active.filter { $0.phase.needsAttention && previous[$0.id] != $0.phase }
        return warnings + completions
    }
}
