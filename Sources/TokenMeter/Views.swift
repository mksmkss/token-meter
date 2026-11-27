import SwiftUI
import Charts
import ServiceManagement

struct PanelView: View {
    var body: some View {
        ScrollView { PanelContent() }
            .frame(width: 440, height: 680)
    }
}

/// パネルの中身（ScrollView なしで画像化して確認できるよう分けている）
struct PanelContent: View {
    @EnvironmentObject var store: Store
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                header
                Picker("", selection: $store.period) {
                    ForEach(Period.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                totals
                contextSection
                Divider()
                ForEach(store.accounts) { AccountSection(summary: $0) }
                Divider()
                projectSection
                Divider()
                agySection
                Divider()
                chartSection
                footer
            }
            .padding(14)
            .frame(width: 440)
    }

    private var header: some View {
        HStack {
            Text("Token Meter").font(.headline)
            Spacer()
            if store.loading { ProgressView().controlSize(.small) }
            Button { store.refresh() } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless)
                .help("今すぐ再集計")
        }
    }

    private var totals: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("API換算（\(store.period.label)）").font(.caption).foregroundStyle(.secondary)
                Text(Fmt.usd(store.totalCost)).font(.system(size: 28, weight: .semibold, design: .rounded))
            }
            Spacer()
            ForEach(store.accounts) { a in
                VStack(alignment: .trailing, spacing: 2) {
                    Text(a.name).font(.caption).foregroundStyle(.secondary)
                    Text(Fmt.usd(a.cost)).font(.title3.monospacedDigit())
                }
                .padding(.leading, 10)
            }
        }
    }

    private var contextSection: some View {
        let over = store.avgContext > Double(Store.contextLimit)
        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("1リクエストの文脈（平均）").font(.caption).foregroundStyle(.secondary)
                Text(Fmt.tokens(store.avgContext))
                    .font(.title3.monospacedDigit())
                    .foregroundStyle(over ? .orange : .primary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("15万超えの割合").font(.caption).foregroundStyle(.secondary)
                Text(String(format: "%.0f%%", store.over150Ratio * 100))
                    .font(.title3.monospacedDigit())
                    .foregroundStyle(store.over150Ratio > 0.5 ? .orange : .primary)
            }
            Spacer()
        }
        .help("Haiku とサブエージェントを除いたメイン会話の平均。15万を超えたら handoff の目安")
    }

    private var projectSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("プロジェクト別").font(.subheadline.bold())
            ForEach(store.projects) { p in
                HStack {
                    Text(p.name).lineLimit(1)
                    Spacer()
                    Text("文脈 \(Fmt.tokens(p.avgContext))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(p.avgContext > Double(Store.contextLimit) ? .orange : .secondary)
                        .frame(width: 80, alignment: .trailing)
                    Text(Fmt.usd(p.cost)).monospacedDigit().frame(width: 64, alignment: .trailing)
                }
                .font(.callout)
            }
        }
    }

    private var agySection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("agy（トークン）").font(.subheadline.bold())
            if store.agy.isEmpty {
                Text("この期間の実行なし").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(store.agy) { a in
                HStack {
                    Text(a.model).lineLimit(1)
                    Spacer()
                    Text("\(a.runs)回").foregroundStyle(.secondary)
                    Text("入 \(Fmt.tokens(a.input))").frame(width: 70, alignment: .trailing)
                    Text("出 \(Fmt.tokens(a.output))").frame(width: 62, alignment: .trailing)
                }
                .font(.caption.monospacedDigit())
            }
        }
    }

    private var chartSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("直近30日：日別のAPI換算").font(.subheadline.bold())
            Chart(store.dailyCost) {
                BarMark(x: .value("日", $0.day, unit: .day),
                        y: .value("$", $0.cost))
                    .foregroundStyle(by: .value("アカウント", $0.account))
            }
            .chartLegend(position: .top, alignment: .leading)
            .frame(height: 130)

            Text("直近30日：1リクエストの文脈（平均）").font(.subheadline.bold())
            Chart {
                ForEach(store.dailyContext) {
                    LineMark(x: .value("日", $0.day, unit: .day),
                             y: .value("文脈", $0.avgContext / 1000))
                    PointMark(x: .value("日", $0.day, unit: .day),
                              y: .value("文脈", $0.avgContext / 1000))
                        .symbolSize(14)
                }
                RuleMark(y: .value("目安", 150))
                    .foregroundStyle(.orange)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .annotation(position: .top, alignment: .leading) {
                        Text("150K").font(.caption2).foregroundStyle(.orange)
                    }
            }
            .chartYAxisLabel("K tokens")
            .frame(height: 120)
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("ログイン時に起動", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, on in
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    } catch {
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }
            HStack {
                if let t = store.lastUpdated {
                    Text("更新 \(t.formatted(date: .omitted, time: .shortened))・5分ごと")
                }
                Spacer()
                Button("終了") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.borderless)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Text("金額はAPI単価での換算値。サブスクの実際の請求額ではありません。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }
}

struct AccountSection: View {
    let summary: AccountSummary
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(summary.name).font(.subheadline.bold())
                Text("\(summary.requests)件").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(Fmt.usd(summary.cost)).font(.subheadline.monospacedDigit().bold())
            }
            ForEach(summary.models) { m in
                HStack {
                    Text(m.model).lineLimit(1)
                    Spacer()
                    Text("\(m.requests)件").foregroundStyle(.secondary).frame(width: 60, alignment: .trailing)
                    Text("読 \(Fmt.tokens(m.cacheRead))").foregroundStyle(.secondary).frame(width: 66, alignment: .trailing)
                    Text("出 \(Fmt.tokens(m.output))").foregroundStyle(.secondary).frame(width: 58, alignment: .trailing)
                    Text(Fmt.usd(m.cost)).frame(width: 64, alignment: .trailing)
                }
                .font(.caption.monospacedDigit())
            }
        }
    }
}
