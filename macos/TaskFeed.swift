import Foundation

// CLI writes replace a file atomically. Check the directory, not every task, while idle.
final class TaskFeed {
    private let directory: URL
    private var revision: Date?
    private var last = [TaskRecord]()
    private var minute = -1

    init(directory: URL) { self.directory = directory }

    func changes() throws -> [TaskRecord]? {
        // URL.resourceValues caches directory metadata across polls.
        let attributes = try FileManager.default.attributesOfItem(atPath: directory.path)
        let stamp = attributes[.modificationDate] as? Date
        let now = Int(Date().timeIntervalSince1970 / 60)
        if revision == stamp && revision != nil {
            guard now != minute && last.contains(where: { $0.steps.isEmpty && !$0.phase.finished }) else {
                return nil
            }
            minute = now
            return last
        }
        let files = try FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .isSymbolicLinkKey], options: .skipsHiddenFiles)
        let decoder = JSONDecoder()
        var records = [TaskRecord]()
        for file in files where file.pathExtension == "json" {
            let name = file.deletingPathExtension().lastPathComponent
            guard UUID(uuidString: name) != nil,
                  let attributes = try? file.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey]),
                  attributes.isSymbolicLink == false, (attributes.fileSize ?? Int.max) < 65536,
                  let data = try? Data(contentsOf: file),
                  let row = try? decoder.decode(TaskRecord.self, from: data),
                  row.id == name, row.completed >= 0, row.completed <= row.steps.count else { continue }
            records.append(row)
        }
        revision = stamp
        minute = now
        records.sort { $0.id < $1.id }
        if records == last && stamp != nil && !last.isEmpty { return nil }
        last = records
        return records
    }
}
