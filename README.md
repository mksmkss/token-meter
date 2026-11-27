# Token Meter

Claude Code（`~/.claude` / `~/.claude-sub`）と agy のトークン使用量を、メニューバーに常駐して表示する macOS アプリ。

- メニューバー：今日の API 換算額
- パネル：期間別（今日 / 7日 / 30日）のアカウント・モデル・プロジェクト別の換算額、1リクエストあたりの文脈の平均と15万超えの割合、agy のモデル別トークン、直近30日のグラフ
- 5分ごとに再集計（変わったファイルだけ読み直し、キャッシュは `~/Library/Caches/TokenMeter/`）

金額は API 単価での換算値で、サブスクの実際の請求額ではありません。単価は `Sources/TokenMeter/Pricing.swift`。

## ビルド

```sh
./App/build-app.sh            # dist/Token Meter.app を作る
./App/build-app.sh --install  # ~/Applications に入れて起動
```

この Mac の Command Line Tools では SwiftPM のマニフェストがリンクできないため、`swiftc` で直接ビルドしている（`Package.swift` は Xcode / SwiftPM が直ったとき用）。
