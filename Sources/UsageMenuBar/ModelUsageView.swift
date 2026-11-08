import SwiftUI

struct ModelUsageView: View {
    let provider: MenuBarProvider
    let back: () -> Void
    @StateObject private var store: ModelUsageStore
    @State private var period = UsagePeriod.week
    @State private var grouping = UsageGrouping.models

    init(provider: MenuBarProvider, scanner: ModelUsageScanner, back: @escaping () -> Void) {
        self.provider = provider
        self.back = back
        _store = StateObject(wrappedValue: ModelUsageStore(scanner: scanner))
    }

    private var rows: [ModelUsageRow] {
        guard let report = store.report else { return [] }
        return report.rows(since: period.start(now: report.capturedAt), until: report.capturedAt)
    }

    private var breakdownRows: [UsageBreakdownRow] {
        guard let report = store.report else { return [] }
        return report.breakdown(grouping: grouping, since: period.start(now: report.capturedAt), until: report.capturedAt)
    }

    var body: some View {
        let groupedRows = grouping == .models ? [] : breakdownRows
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button(action: back) { Label("Back", systemImage: "chevron.left") }
                Spacer()
                Text("\(provider.displayName) usage").font(.headline)
                Spacer()
                Button {
                    Task { await store.refresh(provider: provider) }
                } label: { Image(systemName: "arrow.clockwise") }
                .help("Refresh local usage")
                .accessibilityLabel("Refresh local usage")
                .disabled(store.loading)
            }
            Picker("Time period", selection: $period) {
                ForEach(UsagePeriod.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            Picker("Group usage by", selection: $grouping) {
                ForEach(UsageGrouping.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)

            if store.loading {
                HStack { ProgressView().controlSize(.small); Text("Reading local usage…").font(.caption) }
            }
            if let report = store.report {
                if rows.isEmpty {
                    Text(report.sourceAvailable ? "No recorded token usage in this period." : "No local usage files found for \(provider.displayName).")
                        .font(.subheadline).padding(.vertical, 12)
                } else {
                    summary
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            if grouping == .models {
                                ForEach(rows) { row in modelRow(row) }
                            } else {
                                ForEach(groupedRows) { row in
                                    breakdownRow(row, hasDuplicateName: groupedRows.contains { $0.id != row.id && $0.title == row.title })
                                }
                            }
                        }
                    }
                    .frame(height: 230)
                }
                Text("This Mac only · \(report.filesRead) local files · updated \(report.capturedAt.formatted(date: .omitted, time: .shortened))")
                    .font(.caption2).foregroundStyle(.secondary)
                if grouping != .models {
                    Text("Sorted by estimated cost. Missing project metadata appears as Unknown project. Subagent logs are separate sessions; these are token totals, not shares of your plan limit.")
                        .font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if report.incompleteFiles > 0 {
                    Text("Partial coverage: \(report.incompleteFiles) files or folders could not be fully read.")
                        .font(.caption2).foregroundStyle(.orange)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 5) {
                Text("API-equivalent estimate · USD").font(.caption.bold())
                Text("Standard short-context rates, checked \(ModelPricing.checkedDate). Includes recorded cache reads/writes. Excludes long-context and speed premiums, tool fees and tax. This is not your subscription bill.")
                    .fixedSize(horizontal: false, vertical: true)
                Text("Local records may omit web, cloud, other devices and older unsupported log formats. Unpriced models remain in token totals.")
                    .fixedSize(horizontal: false, vertical: true)
                if provider == .grok {
                    Text("Grok Build variants use the public Grok 4.6 rate for comparison.")
                }
                Link("View official API pricing", destination: pricingURL)
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
        .task { await store.refresh(provider: provider) }
    }

    private var summary: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text(rows.reduce(Int64(0)) { $0 + $1.tokens.total }.formatted()).font(.title2.bold().monospacedDigit())
                Text("tokens recorded").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                if rows.contains(where: { $0.cost != nil }) {
                    Text(money(rows.compactMap(\.cost).reduce(0, +))).font(.title2.bold().monospacedDigit())
                    Text(rows.contains(where: { $0.cost == nil }) ? "priced models only" : "API equivalent")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Price unavailable").font(.subheadline.bold())
                }
            }
        }
    }

    private func modelRow(_ row: ModelUsageRow) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.model).font(.subheadline.bold()).textSelection(.enabled)
                Spacer()
                Text(row.cost.map(money) ?? "Price unavailable").font(.subheadline.monospacedDigit())
            }
            Text("\(row.tokens.total.formatted()) tokens").font(.caption.bold())
            HStack(alignment: .top) {
                tokenColumn("Input", row.tokens.input)
                tokenColumn("Cached read", row.tokens.cachedInput)
                tokenColumn("Cache write", row.tokens.cacheWrite + row.tokens.cacheWriteHour)
                tokenColumn("Output", row.tokens.output)
            }
            if let rate = ModelPricing.rate(for: row.model) {
                Text("$/1M: input \(rate.input.formatted()) · cached \(rate.cached.formatted()) · output \(rate.output.formatted())")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(10)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private func breakdownRow(_ row: UsageBreakdownRow, hasDuplicateName: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.title).font(.subheadline.bold()).lineLimit(1)
                Spacer()
                Text(row.cost.map(money) ?? "Price unavailable").font(.subheadline.monospacedDigit())
            }
            HStack {
                Text(row.subtitle).lineLimit(1)
                if grouping == .projects && hasDuplicateName {
                    Text("folder \(row.id.prefix(6))").foregroundStyle(.tertiary)
                }
            }.font(.caption).foregroundStyle(.secondary)
            Text("\(row.tokens.total.formatted()) tokens · \(row.models.count) \(row.models.count == 1 ? "model" : "models")")
                .font(.caption.bold())
            HStack(alignment: .top) {
                tokenColumn("Input", row.tokens.input)
                tokenColumn("Cached read", row.tokens.cachedInput)
                tokenColumn("Cache write", row.tokens.cacheWrite + row.tokens.cacheWriteHour)
                tokenColumn("Output", row.tokens.output)
            }
            if row.hasUnpricedModels && row.cost != nil {
                Text("Cost includes priced models only").font(.caption2).foregroundStyle(.orange)
            }
            DisclosureGroup("Models in this \(grouping == .projects ? "project" : "session")") {
                ForEach(row.models) { model in
                    HStack {
                        Text(model.model).lineLimit(1)
                        Spacer()
                        Text(model.cost.map(money) ?? "Price unavailable").monospacedDigit()
                    }.font(.caption2)
                }
            }.font(.caption)
        }
        .padding(10)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private func tokenColumn(_ title: String, _ value: Int64) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).foregroundStyle(.secondary)
            Text(value.formatted()).monospacedDigit()
        }.font(.caption2).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func money(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").precision(.fractionLength(2...4)))
    }

    private var pricingURL: URL {
        switch provider {
        case .codex: return ModelPricing.openAIURL
        case .claude: return ModelPricing.claudeURL
        case .grok: return ModelPricing.grokURL
        }
    }
}
