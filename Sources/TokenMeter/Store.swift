import Foundation
import SwiftUI

enum Period: Int, CaseIterable, Identifiable {
    case today = 1, week = 7, month = 30
    var id: Int { rawValue }
    var label: String {
        switch self {
        case .today: return "今日"
        case .week: return "7日"
        case .month: return "30日"
        }
    }
}

struct ModelRow: Identifiable {
    var id: String { model }
    let model: String
    let requests: Int
    let output: Int
    let cacheRead: Int
    let cost: Double
}

struct AccountSummary: Identifiable {
    var id: String { name }
    let name: String
    let cost: Double
    let requests: Int
    let models: [ModelRow]
}

struct DayCost: Identifiable {
    var id: String { "\(day.timeIntervalSince1970)|\(account)" }
    let day: Date
    let account: String
    let cost: Double
}

struct DayContext: Identifiable {
    var id: String { day.description }
    let day: Date
    let avgContext: Double
}

struct ProjectRow: Identifiable {
    var id: String { name }
    let name: String
    let cost: Double
    let avgContext: Double
}

struct AgyRow: Identifiable {
    var id: String { model }
    let model: String
    let runs: Int
    let input: Int
    let output: Int
    let cacheRead: Int
}

@MainActor
final class Store: ObservableObject {
    @Published var period: Period = .today {
        didSet { recompute() }
    }
    @Published private(set) var loading = false
    @Published private(set) var lastUpdated: Date?

    @Published private(set) var todayCost: Double = 0
    @Published private(set) var accounts: [AccountSummary] = []
    @Published private(set) var totalCost: Double = 0
    @Published private(set) var avgContext: Double = 0
    @Published private(set) var over150Ratio: Double = 0
    @Published private(set) var dailyCost: [DayCost] = []
    @Published private(set) var dailyContext: [DayContext] = []
    @Published private(set) var projects: [ProjectRow] = []
    @Published private(set) var agy: [AgyRow] = []

    private var records: [UsageRecord] = []
    private var agyRecords: [AgyRecord] = []
    private let scanner = Scanner()
    private var timer: Timer?

    static let contextLimit = 150_000

    private let dayFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() {
        guard !loading else { return }
        loading = true
        let scanner = self.scanner
        Task.detached(priority: .utility) {
            let recs = scanner.scan()
            let agy = Scanner.scanAgy()
            await MainActor.run {
                self.records = recs
                self.agyRecords = agy
                self.lastUpdated = Date()
                self.loading = false
                self.recompute()
            }
        }
    }

    private func startDay(_ days: Int) -> String {
        let d = Calendar.current.date(byAdding: .day, value: -(days - 1), to: Date())!
        return dayFmt.string(from: d)
    }

    private func recompute() {
        let today = dayFmt.string(from: Date())
        todayCost = records.filter { $0.day == today }.reduce(0) { $0 + Pricing.cost($1) }

        let from = startDay(period.rawValue)
        let inPeriod = records.filter { $0.day >= from }

        // アカウント別・モデル別
        var accs: [AccountSummary] = []
        for acc in Scanner.accounts.map(\.name) {
            let rs = inPeriod.filter { $0.account == acc }
            let byModel = Dictionary(grouping: rs, by: { Pricing.shortName($0.model) })
            let rows = byModel.map { m, rs in
                ModelRow(model: m,
                         requests: rs.count,
                         output: rs.reduce(0) { $0 + $1.output },
                         cacheRead: rs.reduce(0) { $0 + $1.cacheRead },
                         cost: rs.reduce(0) { $0 + Pricing.cost($1) })
            }.sorted { $0.cost > $1.cost }
            accs.append(AccountSummary(name: acc,
                                       cost: rows.reduce(0) { $0 + $1.cost },
                                       requests: rs.count,
                                       models: rows))
        }
        accounts = accs
        totalCost = accs.reduce(0) { $0 + $1.cost }

        // 文脈の長さ（メイン会話のみ：Haiku とサブエージェントを除く）
        let main = inPeriod.filter { !$0.isHaiku && !$0.sidechain }
        if main.isEmpty {
            avgContext = 0; over150Ratio = 0
        } else {
            avgContext = Double(main.reduce(0) { $0 + $1.context }) / Double(main.count)
            over150Ratio = Double(main.filter { $0.context > Self.contextLimit }.count) / Double(main.count)
        }

        // 日別グラフ（期間に関係なく直近30日）
        let from30 = startDay(30)
        let last30 = records.filter { $0.day >= from30 }
        var dc: [DayCost] = []
        for (key, rs) in Dictionary(grouping: last30, by: { "\($0.day)|\($0.account)" }) {
            let parts = key.split(separator: "|")
            guard let d = dayFmt.date(from: String(parts[0])) else { continue }
            dc.append(DayCost(day: d, account: String(parts[1]), cost: rs.reduce(0) { $0 + Pricing.cost($1) }))
        }
        dailyCost = dc.sorted { $0.day < $1.day }

        var dx: [DayContext] = []
        for (day, rs) in Dictionary(grouping: last30.filter { !$0.isHaiku && !$0.sidechain }, by: \.day) {
            guard let d = dayFmt.date(from: day), !rs.isEmpty else { continue }
            dx.append(DayContext(day: d, avgContext: Double(rs.reduce(0) { $0 + $1.context }) / Double(rs.count)))
        }
        dailyContext = dx.sorted { $0.day < $1.day }

        // プロジェクト別
        projects = Dictionary(grouping: inPeriod, by: \.project).map { name, rs in
            let m = rs.filter { !$0.isHaiku && !$0.sidechain }
            return ProjectRow(name: name,
                              cost: rs.reduce(0) { $0 + Pricing.cost($1) },
                              avgContext: m.isEmpty ? 0 : Double(m.reduce(0) { $0 + $1.context }) / Double(m.count))
        }.sorted { $0.cost > $1.cost }.prefix(6).map { $0 }

        // agy
        agy = Dictionary(grouping: agyRecords.filter { $0.day >= from }, by: \.model).map { m, rs in
            AgyRow(model: m,
                   runs: rs.count,
                   input: rs.reduce(0) { $0 + $1.input },
                   output: rs.reduce(0) { $0 + $1.output + $1.thinking },
                   cacheRead: rs.reduce(0) { $0 + $1.cacheRead })
        }.sorted { $0.input > $1.input }
    }
}

enum Fmt {
    static func usd(_ v: Double) -> String {
        v >= 100 ? String(format: "$%.0f", v) : String(format: "$%.2f", v)
    }
    static func tokens(_ v: Double) -> String {
        if v >= 1_000_000_000 { return String(format: "%.1fB", v / 1_000_000_000) }
        if v >= 1_000_000 { return String(format: "%.1fM", v / 1_000_000) }
        if v >= 1_000 { return String(format: "%.0fK", v / 1_000) }
        return String(format: "%.0f", v)
    }
    static func tokens(_ v: Int) -> String { tokens(Double(v)) }
}
