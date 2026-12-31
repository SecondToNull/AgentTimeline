import Foundation

let url = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let feed = TaskFeed(directory: url)
let tasks = try feed.changes()!
precondition(Set(tasks.map(\.source)) == ["Codex", "Claude Code", "Qoder"])
var display = Presentation()
precondition(display.apply(tasks).isEmpty && display.expanded)
precondition(display.overview?.statusText == "3 项 50%")

func finishing(_ row: TaskRecord) -> TaskRecord {
    TaskRecord(id: row.id, source: row.source, title: row.title, steps: row.steps,
               completed: row.steps.count, phase: .done, note: "", created: row.created,
               updated: row.updated + 1)
}
var mixed = tasks
mixed[0] = finishing(tasks[0])
precondition(display.apply(mixed).count == 1 && display.expanded)
let finished = tasks.map(finishing)
let file = url.appendingPathComponent(tasks[0].id + ".json")
Thread.sleep(forTimeInterval: 0.02)
try JSONEncoder().encode(finished[0]).write(to: file, options: .atomic)
let reread = try feed.changes()
precondition(reread?.first(where: { $0.id == tasks[0].id })?.phase == .done)
precondition(display.apply(finished).count == 2 && !display.expanded)
precondition(display.apply(finished).isEmpty)
precondition(display.overview?.recent.count == 3)
