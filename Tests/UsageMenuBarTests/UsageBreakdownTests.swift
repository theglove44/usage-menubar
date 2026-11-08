import Foundation
import Testing
@testable import UsageMenuBar

struct UsageBreakdownTests {
    private let now = Date(timeIntervalSince1970: 1_788_588_000)

    @Test func everyGroupingReconcilesAfterDeduplicationAndPeriodFiltering() throws {
        var project = UsageAttribution(sessionID: "one")
        project.setProject(path: "/private/work/app")
        var second = project
        second.sessionID = "two"
        let original = event("request", model: "claude-opus-5", tokens: 10, attribution: project)
        let streamed = event("request", model: "claude-opus-5", tokens: 20, attribution: project)
        let unknown = event("unknown", model: "future-model", tokens: 30, attribution: second)
        var outside = event("old", model: "claude-opus-5", tokens: 900, attribution: project)
        outside = ModelUsageEvent(id: outside.id, model: outside.model, date: now.addingTimeInterval(-100),
                                  tokens: outside.tokens, attribution: outside.attribution)
        let report = ModelUsageReport(events: [original, streamed, streamed, unknown, outside])
        let start = now.addingTimeInterval(-10)
        let models = report.rows(since: start, until: now)
        let expectedCost = models.compactMap(\.cost).reduce(0, +)
        #expect(models.reduce(Int64(0)) { $0 + $1.tokens.total } == 50)
        for grouping in [UsageGrouping.projects, .sessions] {
            let rows = report.breakdown(grouping: grouping, since: start, until: now)
            #expect(rows.reduce(Int64(0)) { $0 + $1.tokens.total } == 50)
            #expect(abs(rows.compactMap(\.cost).reduce(0, +) - expectedCost) < 0.00000001)
        }
        let projects = report.breakdown(grouping: .projects, since: start, until: now)
        #expect(projects.count == 1)
        #expect(projects[0].sessionCount == 2)
        #expect(projects[0].hasUnpricedModels)
        let sessions = report.breakdown(grouping: .sessions, since: start, until: now)
        #expect(sessions[0].id == "one")
        #expect(sessions[1].cost == nil)
    }

    @Test func sameNamedFoldersStaySeparateAndMissingMetadataStaysVisible() {
        var first = UsageAttribution(sessionID: "one")
        first.setProject(path: "/work/client-a/app")
        var second = UsageAttribution(sessionID: "two")
        second.setProject(path: "/work/client-b/app")
        #expect(first.projectID != second.projectID)
        #expect(first.projectName == "app")
        #expect(first.projectID?.contains("/work") == false)
        let report = ModelUsageReport(events: [
            event("one", tokens: 1, attribution: first),
            event("two", tokens: 2, attribution: second),
            event("missing", tokens: 3, attribution: UsageAttribution(sessionID: "three"))
        ])
        let rows = report.breakdown(grouping: .projects, since: now.addingTimeInterval(-1), until: now)
        #expect(rows.count == 3)
        #expect(rows.filter { $0.title == "app" }.count == 2)
        #expect(rows.contains { $0.title == "Unknown project" && $0.tokens.total == 3 })
    }

    @Test func codexUsesSessionMetadataAndClaudeSubagentsKeepSeparateIdentities() throws {
        var codex = ModelUsageParser(provider: .codex, sessionID: "file")
        consume(&codex, ["type": "session_meta", "payload": ["id": "codex-session", "cwd": "/work/app"]])
        consume(&codex, ["type": "turn_context", "payload": ["model": "gpt-5.6-sol"]])
        consume(&codex, ["timestamp": now.timeIntervalSince1970, "payload": ["type": "token_count", "info": [
            "total_token_usage": ["total_tokens": 10, "input_tokens": 10], "last_token_usage": ["input_tokens": 10]]]])
        let codexUsage = try #require(codex.events.first)
        #expect(codexUsage.attribution.sessionID == "codex-session")
        #expect(codexUsage.attribution.projectName == "app")

        var parent = ModelUsageParser(provider: .claude, sessionID: "parent-file")
        var child = ModelUsageParser(provider: .claude, sessionID: "agent-one", isSubagent: true)
        let message: [String: Any] = ["type": "assistant", "sessionId": "parent-session", "cwd": "/work/app",
            "timestamp": now.timeIntervalSince1970, "message": ["id": "parent-request", "model": "claude-opus-5",
            "content": "SECRET PROMPT", "usage": ["input_tokens": 10]]]
        consume(&parent, message)
        var childMessage = message
        childMessage["message"] = ["id": "child-request", "model": "claude-opus-5", "usage": ["input_tokens": 20]]
        consume(&child, childMessage)
        #expect(parent.events[0].attribution.sessionID == "parent-session")
        #expect(child.events[0].attribution.sessionID == "agent-one")
        #expect(child.events[0].attribution.isSubagent)
        let report = ModelUsageReport(events: parent.events + child.events)
        #expect(report.breakdown(grouping: .sessions, since: now.addingTimeInterval(-1), until: now).count == 2)
        #expect(report.breakdown(grouping: .projects, since: now.addingTimeInterval(-1), until: now)[0].tokens.total == 30)
    }

    @Test func copiedRequestCanRecoverProjectMetadataWithoutDoubleCounting() {
        var known = UsageAttribution(sessionID: "session")
        known.setProject(path: "/work/app")
        let report = ModelUsageReport(events: [
            event("request", tokens: 10, attribution: UsageAttribution(sessionID: "session")),
            event("request", tokens: 20, attribution: known)
        ])
        let rows = report.breakdown(grouping: .projects, since: now.addingTimeInterval(-1), until: now)
        #expect(rows.count == 1)
        #expect(rows[0].title == "app")
        #expect(rows[0].tokens.total == 20)
    }

    private func event(_ id: String, model: String = "claude-opus-5", tokens: Int64, attribution: UsageAttribution) -> ModelUsageEvent {
        ModelUsageEvent(id: id, model: model, date: now, tokens: UsageTokens(input: tokens), attribution: attribution)
    }

    private func consume(_ parser: inout ModelUsageParser, _ object: [String: Any]) {
        parser.consume(object, since: now.addingTimeInterval(-30), now: now)
    }
}
