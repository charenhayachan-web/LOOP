import Foundation

enum RepeatMode: Int, Codable, CaseIterable { case off, one, all
    var title: String { switch self { case .off: return "通常"; case .one: return "1曲"; case .all: return "全体" } }
}
struct QueueEntry: Codable, Equatable, Identifiable {
    var id = UUID()
    var trackID: UUID
}
struct PlaybackQueue: Codable {
    var entries: [QueueEntry] = []
    var currentID: UUID?
    var repeatMode = RepeatMode.off
    var shuffle = false
    var visited: Set<UUID> = []
    var currentIndex: Int? { entries.firstIndex { $0.id == currentID } }
    mutating func replace(_ ids: [UUID]) {
        entries = ids.map { QueueEntry(trackID: $0) }
        currentID = entries.first?.id
        visited = []
    }
    mutating func add(_ ids: [UUID], next: Bool = false) {
        let items = ids.map { QueueEntry(trackID: $0) }
        if next, let i = currentIndex { entries.insert(contentsOf: items, at: i+1) }
        else { entries += items }
        if currentID == nil { currentID = entries.first?.id }
    }
    mutating func next(automatic: Bool) -> QueueEntry? {
        guard !entries.isEmpty else { return nil }
        guard let i = currentIndex else {
            currentID = entries.first?.id
            return entries.first
        }
        if automatic && repeatMode == .one { return entries[i] }
        if shuffle {
            visited.insert(entries[i].id)
            var candidates = entries.filter { !visited.contains($0.id) }
            if candidates.isEmpty && repeatMode == .all {
                visited = []
                candidates = entries.filter { $0.id != currentID }
                if candidates.isEmpty { candidates = entries }
            }
            guard let next = candidates.randomElement() else { return nil }
            currentID = next.id; return next
        }
        let j = i+1
        if j < entries.count { currentID = entries[j].id; return entries[j] }
        if repeatMode == .all { currentID = entries[0].id; return entries[0] }
        return nil
    }
    mutating func previous() -> QueueEntry? {
        guard let i = currentIndex else { return nil }
        let j = max(0, i-1)
        currentID = entries[j].id
        visited.remove(entries[j].id)
        return entries[j]
    }
}
