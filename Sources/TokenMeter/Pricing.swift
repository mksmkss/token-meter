import Foundation

/// API換算の単価（$ / 100万トークン）。キャッシュ書き込みは入力単価 ×1.25（5分）/ ×2（1時間）。
struct Price {
    let input: Double
    let output: Double
    let cacheRead: Double
}

enum Pricing {
    // 長いキーから順に照合する（"opus-5-5" が "opus-5" より先に当たるように）
    private static let table: [(String, Price)] = [
        ("fable-5-2", Price(input: 8, output: 40, cacheRead: 0.20)),
        ("fable-5-1", Price(input: 10, output: 50, cacheRead: 0.25)),
        ("fable-5", Price(input: 10, output: 50, cacheRead: 1.0)),
        ("opus-5-5", Price(input: 4, output: 20, cacheRead: 0.20)),
        ("opus-5", Price(input: 5, output: 25, cacheRead: 0.5)),
        ("opus-4", Price(input: 5, output: 25, cacheRead: 0.5)),
        ("sonnet-5-5", Price(input: 2, output: 10, cacheRead: 0.10)),
        ("sonnet-5", Price(input: 2, output: 10, cacheRead: 0.2)),
        ("sonnet-4", Price(input: 3, output: 15, cacheRead: 0.3)),
        // Haiku 5.5 のキャッシュ読み込み単価は未確認のため 0.1x と仮定
        ("haiku-5-5", Price(input: 0.10, output: 0.50, cacheRead: 0.01)),
        ("haiku-4", Price(input: 1, output: 5, cacheRead: 0.1)),
    ].sorted { $0.0.count > $1.0.count }

    static func price(for model: String) -> Price? {
        table.first { model.contains($0.0) }?.1
    }

    static func cost(_ r: UsageRecord) -> Double {
        guard let p = price(for: r.model) else { return 0 }
        let i = Double(r.input) * p.input
        let o = Double(r.output) * p.output
        let cr = Double(r.cacheRead) * p.cacheRead
        let cw = Double(r.cacheWrite5m) * p.input * 1.25 + Double(r.cacheWrite1h) * p.input * 2
        return (i + o + cr + cw) / 1_000_000
    }

    static func shortName(_ model: String) -> String {
        var s = model.replacingOccurrences(of: "claude-", with: "")
        if let r = s.range(of: #"-\d{8}$"#, options: .regularExpression) { s.removeSubrange(r) }
        return s
    }
}
