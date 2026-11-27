import Foundation

struct UsageRecord: Codable, Hashable {
    let key: String        // message.id + requestId（重複除去用）
    let day: String        // ローカル日付 yyyy-MM-dd
    let account: String    // claude / claude-sub
    let model: String
    let project: String
    let session: String
    let sidechain: Bool
    let input: Int
    let output: Int
    let cacheRead: Int
    let cacheWrite5m: Int
    let cacheWrite1h: Int

    /// このリクエストで読んだ文脈の大きさ
    var context: Int { input + cacheRead + cacheWrite5m + cacheWrite1h }
    var isHaiku: Bool { model.contains("haiku") }
}

struct AgyRecord: Hashable {
    let day: String
    let kind: String
    let model: String
    let input: Int
    let output: Int
    let thinking: Int
    let cacheRead: Int
}

// MARK: - JSONL の行

private struct Line: Decodable {
    let timestamp: String?
    let requestId: String?
    let sessionId: String?
    let cwd: String?
    let isSidechain: Bool?
    let message: Msg?
    struct Msg: Decodable {
        let id: String?
        let model: String?
        let usage: Usage?
    }
    struct Usage: Decodable {
        let input_tokens: Int?
        let output_tokens: Int?
        let cache_read_input_tokens: Int?
        let cache_creation_input_tokens: Int?
        let cache_creation: CC?
    }
    struct CC: Decodable {
        let ephemeral_5m_input_tokens: Int?
        let ephemeral_1h_input_tokens: Int?
    }
}

private struct AgyLine: Decodable {
    let ts: String?
    let kind: String?
    let model: String?
    let usage: U?
    struct U: Decodable {
        let input_tokens: Int?
        let output_tokens: Int?
        let thinking_tokens: Int?
        let cache_read_tokens: Int?
    }
}

// MARK: - Scanner

struct Account {
    let name: String
    let root: URL
}

final class Scanner {
    static let accounts: [Account] = [
        Account(name: "claude", root: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")),
        Account(name: "claude-sub", root: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude-sub")),
    ]

    /// 何日前まで読むか
    static let lookbackDays = 35

    private struct FileEntry: Codable {
        let mtime: Double
        let size: Int
        let firstTimestamp: String   // ファイル内で最も古い記録の時刻（重複時に元の会話を決める）
        let records: [UsageRecord]
    }

    private let cacheURL: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TokenMeter", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("cache-v2.json")
    }()

    private var cache: [String: FileEntry] = [:]

    init() {
        if let data = try? Data(contentsOf: cacheURL),
           let c = try? JSONDecoder().decode([String: FileEntry].self, from: data) {
            cache = c
        }
    }

    /// 全アカウントを走査し、重複を除いた記録を返す。変わっていないファイルはキャッシュを使う。
    func scan() -> [UsageRecord] {
        let cutoff = Date().addingTimeInterval(-Double(Self.lookbackDays) * 86_400)
        var targets: [(Account, URL, Double, Int)] = []
        for acc in Self.accounts {
            let projects = acc.root.appendingPathComponent("projects")
            guard let en = FileManager.default.enumerator(
                at: projects,
                includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for case let url as URL in en where url.pathExtension == "jsonl" {
                guard let v = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                      let m = v.contentModificationDate, m >= cutoff else { continue }
                targets.append((acc, url, m.timeIntervalSince1970, v.fileSize ?? 0))
            }
        }

        var newCache: [String: FileEntry] = [:]
        var toParse: [(Account, URL, Double, Int)] = []
        for t in targets {
            if let e = cache[t.1.path], e.mtime == t.2, e.size == t.3 {
                newCache[t.1.path] = e
            } else {
                toParse.append(t)
            }
        }

        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: toParse.count) { i in
            let (acc, url, mtime, size) = toParse[i]
            let (recs, first) = Self.parse(url: url, account: acc.name)
            lock.lock()
            newCache[url.path] = FileEntry(mtime: mtime, size: size, firstTimestamp: first, records: recs)
            lock.unlock()
        }

        cache = newCache
        if let data = try? JSONEncoder().encode(newCache) {
            try? data.write(to: cacheURL, options: .atomic)
        }

        // 再開した会話は同じメッセージが別ファイル（別アカウントのこともある）にも入るので、
        // 古い記録から始まるファイル＝元の会話を優先して、全体で重複を除く
        var seen = Set<String>()
        var out: [UsageRecord] = []
        let ordered = newCache.sorted {
            ($0.value.firstTimestamp, $0.key) < ($1.value.firstTimestamp, $1.key)
        }
        for (_, e) in ordered {
            for r in e.records where seen.insert(r.key).inserted {
                out.append(r)
            }
        }
        return out
    }

    private static func parse(url: URL, account: String) -> ([UsageRecord], String) {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return ([], "") }
        let needle = Array("\"usage\"".utf8)
        let decoder = JSONDecoder()
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoNoFrac = ISO8601DateFormatter()
        let dayFmt = DateFormatter()
        dayFmt.dateFormat = "yyyy-MM-dd"
        dayFmt.timeZone = .current
        dayFmt.locale = Locale(identifier: "en_US_POSIX")

        var out: [UsageRecord] = []
        var first = ""
        data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            let bytes = buf.bindMemory(to: UInt8.self)
            var start = 0
            let n = bytes.count
            while start < n {
                var end = start
                while end < n && bytes[end] != 0x0A { end += 1 }
                let line = UnsafeBufferPointer(rebasing: bytes[start..<end])
                start = end + 1
                guard contains(line, needle) else { continue }
                guard let l = try? decoder.decode(Line.self, from: Data(line)),
                      let msg = l.message, let u = msg.usage, let ts = l.timestamp,
                      let model = msg.model, model != "<synthetic>" else { continue }
                guard let date = iso.date(from: ts) ?? isoNoFrac.date(from: ts) else { continue }
                if first.isEmpty || ts < first { first = ts }
                var cw5 = u.cache_creation?.ephemeral_5m_input_tokens
                let cw1 = u.cache_creation?.ephemeral_1h_input_tokens
                if cw5 == nil && cw1 == nil { cw5 = u.cache_creation_input_tokens }
                out.append(UsageRecord(
                    key: "\(msg.id ?? "")|\(l.requestId ?? "")",
                    day: dayFmt.string(from: date),
                    account: account,
                    model: model,
                    project: projectName(l.cwd),
                    session: l.sessionId ?? "",
                    sidechain: l.isSidechain ?? false,
                    input: u.input_tokens ?? 0,
                    output: u.output_tokens ?? 0,
                    cacheRead: u.cache_read_input_tokens ?? 0,
                    cacheWrite5m: cw5 ?? 0,
                    cacheWrite1h: cw1 ?? 0
                ))
            }
        }
        return (out, first)
    }

    private static func contains(_ hay: UnsafeBufferPointer<UInt8>, _ needle: [UInt8]) -> Bool {
        let m = needle.count
        guard hay.count >= m else { return false }
        var i = 0
        let last = hay.count - m
        while i <= last {
            if hay[i] == needle[0] {
                var j = 1
                while j < m && hay[i + j] == needle[j] { j += 1 }
                if j == m { return true }
            }
            i += 1
        }
        return false
    }

    /// cwd からプロジェクト名を作る。worktree は親リポジトリ名にまとめる。
    static func projectName(_ cwd: String?) -> String {
        guard let cwd, !cwd.isEmpty else { return "?" }
        var comps = cwd.split(separator: "/").map(String.init)
        if let i = comps.firstIndex(where: { $0 == "worktrees" || $0.hasSuffix("-worktrees") }), i > 0 {
            comps = Array(comps[..<i])
            if comps.last == ".claude" { comps.removeLast() }
            if let last = comps.last, last.hasSuffix("-worktrees") {
                comps[comps.count - 1] = String(last.dropLast("-worktrees".count))
            }
        }
        if cwd.hasPrefix("/private/tmp") || cwd.hasPrefix("/tmp") { return "(tmp)" }
        return comps.last ?? "?"
    }

    // MARK: agy

    static func scanAgy() -> [AgyRecord] {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/agy-usage.jsonl")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        let iso = ISO8601DateFormatter()
        let dayFmt = DateFormatter()
        dayFmt.dateFormat = "yyyy-MM-dd"
        dayFmt.locale = Locale(identifier: "en_US_POSIX")
        var out: [AgyRecord] = []
        for line in text.split(separator: "\n") {
            guard let l = try? decoder.decode(AgyLine.self, from: Data(line.utf8)),
                  let ts = l.ts, let d = iso.date(from: ts) else { continue }
            let u = l.usage
            out.append(AgyRecord(
                day: dayFmt.string(from: d),
                kind: l.kind ?? "?",
                model: l.model ?? "?",
                input: u?.input_tokens ?? 0,
                output: u?.output_tokens ?? 0,
                thinking: u?.thinking_tokens ?? 0,
                cacheRead: u?.cache_read_tokens ?? 0
            ))
        }
        return out
    }
}
