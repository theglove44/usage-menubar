import CryptoKit
import Foundation

enum UsageGrouping: String, CaseIterable, Identifiable {
    case models = "Models", projects = "Projects", sessions = "Sessions"
    var id: String { rawValue }
}

// Hash the working directory to distinguish identically named projects without
// retaining full private paths in the usage report. Labels contain no prompts.
struct UsageAttribution: Sendable {
    var sessionID: String = ""
    var projectID: String?
    var projectName: String?
    var isSubagent = false

    mutating func setProject(path: String) {
        guard path.hasPrefix("/"), path.count <= 4096 else { return }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        let name = SessionRunwayParser.compactTitle(url.lastPathComponent, fallback: "Unnamed project", maxLength: 48)
        projectID = SHA256.hash(data: Data(url.path.utf8)).map { String(format: "%02x", $0) }.joined()
        projectName = name
    }
}

struct UsageBreakdownRow: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let models: [ModelUsageRow]
    let sessionCount: Int
    var tokens: UsageTokens { models.reduce(UsageTokens()) { $0 + $1.tokens } }
    var cost: Double? {
        let priced = models.compactMap(\.cost)
        return priced.isEmpty ? nil : priced.reduce(0, +)
    }
    var hasUnpricedModels: Bool { models.contains { $0.cost == nil } }
}

extension ModelUsageReport {
    func breakdown(grouping: UsageGrouping, since start: Date, until end: Date) -> [UsageBreakdownRow] {
        let groups = Dictionary(grouping: uniqueEvents(since: start, until: end)) { event in
            if grouping == .projects { return event.attribution.projectID ?? "unknown-project" }
            return event.attribution.sessionID.isEmpty ? "unknown-session" : event.attribution.sessionID
        }
        let rows = groups.map { key, events in
            let attribution = events.first!.attribution
            let sessionCount = Set(events.map { $0.attribution.sessionID }.filter { !$0.isEmpty }).count
            let models = ModelUsageReport(events: events).rows(since: start, until: end)
            let title: String
            let subtitle: String
            if grouping == .projects {
                title = attribution.projectName ?? "Unknown project"
                subtitle = sessionCount == 0 ? "Session identity unavailable" : "\(sessionCount) recorded \(sessionCount == 1 ? "session/agent" : "sessions/agents")"
            } else {
                let shortID = SessionRunwayParser.compactTitle(String(key.prefix(12)), fallback: "unknown", maxLength: 12)
                title = key == "unknown-session" ? "Unknown session" : "\(attribution.isSubagent ? "Subagent" : "Session") \(shortID)"
                let projects = Set(events.compactMap { $0.attribution.projectID })
                subtitle = projects.count > 1 ? "Multiple projects" : attribution.projectName ?? "Unknown project"
            }
            return UsageBreakdownRow(id: key, title: title, subtitle: subtitle, models: models, sessionCount: sessionCount)
        }
        return rows.sorted {
            if ($0.cost ?? -1) != ($1.cost ?? -1) { return ($0.cost ?? -1) > ($1.cost ?? -1) }
            if $0.tokens.total != $1.tokens.total { return $0.tokens.total > $1.tokens.total }
            return $0.id < $1.id
        }
    }
}
