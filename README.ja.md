# Token Meter

[English](README.md) · **日本語** · [简体中文](README.zh-CN.md) · [한국어](README.ko.md)

Claude Code、Codex、Copilot CLI、Antigravity CLI、Kimi Code CLI、ZCodeの利用状況を確認するmacOSネイティブアプリ。

> [!IMPORTANT]
> **Windows版の開発は凍結しました。** Windowsのソースは参照用としてこのリポジトリに残しますが、新規リリース、更新、保守、サポート、Microsoft Storeへの提出、直接配布は行いません。Windowsのコードや過去の資料をサポート対象の製品と受け取らないでください。現在サポートしているのはmacOS版のみです。

[<img src="https://raw.githubusercontent.com/machiav3lli/oandbackupx/main/badge_github.png" alt="GitHubで入手" height="60">](https://github.com/TakeruF/token_meter/releases/latest)

[公式ページ・ダウンロード](https://takeruf.com/projects/token-meter) · [GitHub Releases](https://github.com/TakeruF/token_meter/releases/latest)

## スクリーンショット

**メニューバーとウィジェットで、残量をひと目で。**

![メニューバーのポップオーバーと3サイズのウィジェットでClaudeとCodexの残量を表示するMac](docs/screenshots/promo-at-a-glance.jpg)

**ダッシュボードで、日別・モデル別の内訳まで。**

![日別の推移、トークン内訳、モデル別使用量を表示するToken Meterのダッシュボード](docs/screenshots/promo-dashboard.jpg)

**日本語 / English / 中文 / 한국어に対応。**

![英語・日本語・中国語・韓国語を選べるToken Meterの設定画面](docs/screenshots/promo-languages.jpg)

macOS版はSwift / SwiftUI / WidgetKit。WebViewもElectronも使っていない。
トークン履歴はローカルで集計する。ユーザーが明示的に有効化した場合だけ、Claudeプランの
使用量確認のためAnthropicのOAuth使用量エンドポイントへ通信する。

---

## ⚠️ 最初に読んでほしいこと（このアプリで取得できるもの・できないもの）

実機調査の結果（詳細は [docs/data-sources.md](docs/data-sources.md)）:

| | Claude Code | Codex | Copilot CLI | Antigravity CLI |
|---|---|---|---|---|
| トークン使用量（入力 / キャッシュ / 出力） | ✅ | ✅ | ✅ セッション終了時 | ✅ モデル呼び出しごと |
| 推論トークン | ❌ 分離されていない | ✅ | ❌ 報告されない | ✅ (thinking) |
| 使用モデル | ✅ | ✅ | ✅ | ✅ |
| 履歴・日別集計 | ✅ | ✅ | ✅ | ✅ |
| **5時間枠のトークン数** | ⚠️ 実測（枠の区切りは推定） | ✅ Codexが5h枠を報告した時のみ | ❌ 枠の概念が無い | ✅ 利用枠照会が有効時（Geminiモデル） |
| **週次のトークン数** | ⚠️ 実測（直近7日のローリング） | ✅ 実際の週次枠 | ❌ | ✅ 利用枠照会が有効時（無効時は直近7日） |
| **利用率（%）** | ✅ OAuth連携有効時 | ✅ | ❌ ローカルに無い | ✅ 利用枠照会が有効時 |
| **残り利用可能量** | ✅ OAuth連携有効時 | ✅ | ❌ | ✅ 利用枠照会が有効時 |
| **利用枠のリセット時刻** | ✅ OAuth連携有効時（ローカル値は推定） | ✅ 報告値 | ❌ | ✅ 利用枠照会が有効時 |
| コンテキスト窓サイズ | ❌ 取得不可 | ✅ | ❌ | ❌ |

Kimi Code CLI と ZCode は、モデル呼び出しごとの実測トークン数（入力 / キャッシュ / 出力、ZCode は推論も）と
使用モデルを記録しており、履歴・日別集計も表示できる。どちらも利用枠をローカルに公開していないため、
Copilot CLI と同じく枠・使用率・残量・リセット時刻は表示しない。

**Claude Code は利用率・残量・リセット時刻をローカルログには書き出していない。**
`claude` CLI に `usage` サブコマンドは存在せず（`--help` の全コマンドを確認済み）、
`/usage` は対話セッション内のスラッシュコマンドのみ。設定ファイルにも該当する値は無い。

設定でClaude OAuth使用量チェックを有効にすると、macOS Keychainの
`Claude Code-credentials`をSecurity Frameworkで読み、`GET https://api.anthropic.com/api/oauth/usage`
から5時間・7日・任意のSonnet 7日枠を取得する。無効時や取得不能時に推定の割合は表示しない。

### なぜ「プランを選んで%を出す」ができないのか

Anthropic は**プランごとのトークン上限を公開していない**。
制限は「会話の長さ・複雑さ・使用モデル・effort」で変動すると説明されており、固定の数値が無い。
さらに (1) Opus は Sonnet の数倍のコストで数えられる（倍率は非公開）、
(2) 利用枠は claude.ai (Web/デスクトップ/モバイル) と共有で、他のマシンの利用も同じ枠を消費する。

分母が存在せず、分子（このMacのClaude Codeログ）も不完全なので、ローカル値から割合を計算しない。
表示する割合はAnthropicの使用量レスポンスに含まれる値だけである。

### 代わりに出しているもの（すべて実測）

| | 中身 | リセット時刻 |
|---|---|---|
| Claude Code · 5時間枠 | 現在のセッションブロックのトークン数 | ⚠️ **推定**（下記） |
| Claude Code · 直近7日 | 7日間のローリング合計 | なし（週次の起点が不明なため） |
| Codex · 5時間枠 / 週次枠 | その枠の中で消費したトークン数 | ✅ Codex の報告値 |
| Copilot CLI · 今日 / 履歴 | セッション終了時に確定したモデル別トークン数 | なし（利用枠を公開していないため） |
| Antigravity CLI · Gemini 5時間枠 / 週間枠 | その枠内のGeminiモデルのトークン数 | ✅ `agy usage` の報告値（利用枠照会が有効時） |
| Kimi Code CLI / ZCode · 今日 / 履歴 | リクエストごとのトークン数 | なし（利用枠が公開されていない） |

Anthropic は「5時間のセッション枠は最初のメッセージで始まり5時間続く」と説明している。
Claude Code の5時間リセット時刻は、**この規則をローカルのログに当てはめて再現したもの**であり、
Anthropic が出力した値ではない。UI 上では常に *estimated* と明記され、
「このMacの Claude Code のログのみを集計」という注記が付く。

Codex は `rate_limits`（`used_percent` / `resets_at` / `window_minutes`）をログに書き出しているので、
利用率・残量・リセット時刻をすべて実データとして表示できる。
枠の開始時刻も `resets_at - window_minutes` で確定するため、枠内のトークン数も実測値になる。

Copilot CLI は利用枠をローカルへ書き出していないため、割合・残量・リセット時刻はいずれも表示しない。
トークン数は `session.shutdown` イベントのモデル別累積値から求めるので、**セッションを終了した時点で反映される**
（実行中のセッションはまだ計上されない）。

Antigravity CLI（`agy`）はモデル呼び出しごとの実測使用量をローカルの会話データベースに記録するため、
会話の実行中でもトークン数が反映される。利用枠は Google のサーバー側にあり、ローカルには書き出されない。
**設定 > Antigravityの利用枠** を有効にすると、`agy usage --json` を実行し（最短でも約5分おき）、
Gemini と Claude・GPT の5時間枠・週間枠を Google の報告値どおりに表示する。Claude プラン利用状況と同じオプトイン方式。

これらの表示は **設定 > Time windows** で個別にオフにできる。

---

## 対応環境

| | |
|---|---|
| macOS | 14.0 以降（開発・動作確認は macOS 26.5） |
| Xcode | 15 以降（動作確認は Xcode 26.2） |
| Swift | 5.9 以降（動作確認は 6.2.3） |
| 生成ツール | [XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`） |

`Windows/`配下には凍結済みの実装を参照用として残していますが、サポート・配布はしません。
そこにある過去のビルド、署名、インストール資料は、リリース手順として扱わないでください。

## ビルド

```bash
# 1. Xcodeプロジェクトを生成（project.yml から）
xcodegen generate

# 2. ビルド
open TokenMeter.xcodeproj    # Xcode から ⌘R

# またはコマンドラインで
xcodebuild -project TokenMeter.xcodeproj -scheme TokenMeter \
  -configuration Debug -destination 'platform=macOS' build
```

### 署名について（Widget を使うなら必須）

Developer Team `B97M43J5TT` とAutomatic Signingを`project.yml`に設定している。
両ターゲットはApp Group `group.com.tokenmeter.b97m43j5tt.shared`を使用する。

初回ビルドではXcodeにApple Accountを追加したうえで、Provisioning Profileの作成を許可する:

```bash
xcodebuild -project TokenMeter.xcodeproj -scheme TokenMeter \
  -configuration Debug -destination 'platform=macOS' \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration build
```

署名を無効にしたローカルビルドではApp Groupを利用できず、アプリ本体だけローカルディレクトリへ
フォールバックする。利用状況は **設定 > Diagnostics** の`App Group: Active` / `Unavailable`で確認できる。

### Developer ID配布

Release Archive、Developer ID署名、Notarization、配布用ZIP作成をスクリプト化している。

```bash
# テスト、Archive、Developer ID署名、Notary Serviceへのアップロード
./scripts/release.sh prepare

# AppleのNotarization承認後、チケット付きアプリとZIPを書き出す
./scripts/release.sh finish
```

出力は`build/TokenMeter-<version>.zip`。ZIPを展開し、`TokenMeter.app`を`/Applications`へ移動する。
DMGで配布する場合は、アプリだけでなく最終DMGコンテナにもDeveloper ID署名とNotarizationを行うこと。
プライバシーポリシーは[docs/privacy.md](docs/privacy.md)を参照。

### アプリ内アップデート

Sparkle 2を使用し、起動中に更新を自動確認する。更新があれば標準の通知画面からリリースノートを確認し、
署名済みZIPをダウンロードしてアプリを置き換えられる。Settings > Updatesまたはアプリメニューの
`Check for Updates…`から手動確認も可能。

更新フィードはリポジトリ直下の`appcast.xml`、配布ZIPはGitHub Releasesに置く。
`./scripts/release.sh finish`は、Keychain内のSparkle EdDSA鍵（account: `com.tokenmeter.app`）でZIPへ署名し、
`appcast.xml`を更新する。秘密鍵はリポジトリへ保存しない。

公開時は[docs/release-runbook.md](docs/release-runbook.md)の全手順に従う。
バージョン・ビルド番号、4言語のリリースノートと紹介サイトの更新、検証、署名・公証、
PRレビュー、タグ付け、公開までを含む。GitHub Releaseには完全版ZIPと`appcast.xml`が参照する
すべての差分ファイルを添付し、公開後のダウンロードリンクも確認する。

## テスト

パーサーとストアのテストは Swift Package 側にある。

```bash
swift test --package-path TokenMeterCore
```

カバーしている内容:

- Claude Code / Codex / Copilot CLI / Antigravity CLI / Kimi Code CLI / ZCode パーサー（実ログから作った匿名化 fixture を使用）
- **時間枠**（5時間ブロックの区切り、期限切れ枠は表示しない、報告された枠の開始時刻の算出、
  ローリング枠にリセット時刻を付けない、推定/報告の区別がWidget JSONを越えても失われない）
- **重複排除**（Claude Code の同一メッセージ重複、Codex の同値イベント）
- **累積トークンの差分計算**（セッション再開時の二重計上防止、カウンタリセット）
- **Claude OAuth 使用量照会**（Keychain JSONの形状変化、期限切れトークン、401/403/429/500・
  ネットワーク断・API形式変更の分類、メモリキャッシュと同時リクエストの集約、
  Widget JSONに資格情報が載らないこと）
- **利用枠リセットの検出**（5時間枠のロールオーバーを週次と誤認しない、消費や初回観測をリセットとしない）
- 不完全なJSON / 未知のフィールド / 空ファイル / 壊れたJSONL
- 日付変更・タイムゾーン処理（UTCログ → ローカル日付）
- Widget用JSONの読み書き（並行書き込み・破損ファイル）
- データソース未検出時・増分読み込み

fixture は実データから生成しているが、**プロンプト本文・応答本文・認証情報・個人情報は完全に除去**してある
（`TokenMeterCore/Tests/TokenMeterCoreTests/Fixtures/`）。

Windows版のテストは`Windows/`配下に参照用として保管しており、CIでは実行しない。
保管範囲は[Windows/README.md](Windows/README.md)を参照。

## 初期設定

初回起動時はオンボーディングが開く。その後は本体ウィンドウの「接続」で各プロバイダーの
接続状態と対処用コマンドを確認し、「設定」でプロバイダー・表示・Claudeプラン利用状況の照会を変更できる。

### プロバイダーの表示設定（1.3.0）

- **設定 > 表示場所**で、有効なプロバイダーごとにメニューバーとポップオーバーへの表示を個別に選べる。
  ここで非表示にしても使用量の収集は続き、ダッシュボードやウィジェットのデータには影響しない。
  小・中ウィジェットは有効なプロバイダーの先頭2つ、大ウィジェットはすべてを表示する。
- メニューバーのリセットまでのカウントダウンは、メニューバーに表示しているプロバイダーだけを対象にする。
- 初回はコンパクト表示でMeterアイコンを非表示にし、Copilot CLI、Antigravity CLI、Kimi Code CLI、ZCode、Claudeの利用枠照会は無効。
  Antigravityの利用枠照会はデフォルトで有効（Antigravityを有効にした場合のみ実行）で、オンボーディングや設定で無効にできる。
  保存済みの設定は維持する。
- Codex Pro 100 / 200 / 500は、メニューバーとカードに週次のアカウント枠を表示する。
  プラン名と利用枠はCodexのログに基づき、モデル別の短時間枠を週次のアカウント枠の代わりには使わない。

詳細は[1.3.0のリリースノート](docs/releases/v1.3.0.md)を参照。

### Claude Code との接続

**設定は不要。** Claude Code を1回でも使っていれば自動的に検出される。

- 読み取り先: `~/.claude/projects/<プロジェクト>/<セッションID>.jsonl`
- `claude` CLI が PATH に無くても動く（ログファイルだけを読むため）
- 何も表示されない場合は、Claude Code でセッションを1回実行する

### Codex との接続

- 読み取り先: `~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl`
- 未インストールなら: `brew install --cask codex`
- 未ログインなら: `codex login`
- ログイン後、Codex を1回実行するとログが書かれ、利用率が表示される

**認証ファイル（`~/.codex/auth.json`）は開かない。** ログイン判定はファイルの存在確認のみ。

### Copilot CLI との接続

- 読み取り先: `~/.copilot/session-state/<セッションID>/events.jsonl`
- 未インストールなら: `npm install -g @github/copilot`
- `copilot` CLI が PATH に無くても動く（セッションログだけを読むため）
- トークン数は`session.shutdown`に書かれるので、**セッションを1回終了する**と表示される
- Copilot は利用枠をローカルへ公開していないため、利用率・残量・リセット時刻は表示しない

### Antigravity CLI との接続

- 読み取り先: `~/.gemini/antigravity-cli/conversations/<会話ID>.db`（SQLite、読み取り専用で開く）
- [antigravity.google](https://antigravity.google) からインストールし、`agy` を一度実行する
- `agy` が PATH に無くても動く（会話データベースだけを読むため）
- トークン数はモデル呼び出しごとに反映され、実行中の会話も含む
- `~/.gemini` 配下のそれ以外（`oauth_creds.json` を含む）は開かない
- 利用枠照会（**設定 > Antigravityの利用枠**、デフォルトはオン・オフにできる）: `agy usage --json` を実行し、5分間キャッシュする。
  Google への問い合わせは agy が自身のサインインで行い、Token Meter はそれを読まない。agy は最小限の `PATH` で
  起動するため、設定済みの MCP サーバーは起動されない
- メニューバー・ウィジェット・通知は Gemini 枠を基準にする。Claude・GPT 枠は並べて表示し、
  **Claude・GPTの利用枠を表示** で隠せる

### Kimi Code CLI との接続

- 読み取り先: `~/.kimi-code/sessions/<workspace>/<session>/agents/<agent>/wire.jsonl`（`usage.record` 行）
- [kimi.com/code](https://www.kimi.com/code) からインストールし、`kimi` を一度実行する
- `kimi` が PATH になくても動作する（セッションログを読むだけ）
- トークン数はモデル呼び出しごとに反映される（サブエージェントとコンテキスト圧縮も含む）
- `~/.kimi-code` 内のほかのファイル（`credentials`、`oauth`、`server.token` を含む）は開かない

### ZCode との接続

- 読み取り先: `~/.zcode/cli/db/db.sqlite`（`model_usage` テーブル。SQLite を読み取り専用で開く）
- [zcode.z.ai](https://zcode.z.ai) からインストールし、タスクを一度実行する
- トークン数はモデルリクエストの完了ごとに反映される（実行中のリクエストは数えない）
- `~/.zcode` 内のほかのファイルは開かない

### Widget の追加

1. アプリを1回起動する（スナップショットが書かれる）
2. デスクトップを右クリック →「ウィジェットを編集」
3. Token Meter を選び、Small / Medium / Large から選択
4. Widget をクリックするとアプリのダッシュボードが開く

Widget は**ログを直接読まない**。本体アプリが App Group に書いた JSON スナップショットだけを読む。

| サイズ | 表示内容 |
|---|---|
| Small | Claude / Codex の残量（またはトークン数）、最終更新時刻 |
| Medium | プログレスバー、次の5時間リセットまでの時間、今日のトークン |
| Large | 上記 + 5時間枠 / 今日 / 週次（または直近7日）のトークン、簡易グラフ |

推定のリセット時刻には Widget 上でも `est.` が付く。

## データ保存場所

| データ | 場所 |
|---|---|
| 履歴DB（SQLite） | `~/Library/Application Support/TokenMeter/history.sqlite` |
| Widget用スナップショット | `~/Library/Group Containers/group.com.tokenmeter.b97m43j5tt.shared/snapshot.json` |
| （App Group未使用時） | `~/Library/Application Support/TokenMeter/snapshot.json` |
| 設定 | UserDefaults |

スナップショットは一時ファイルに書いてからアトミックに置換するため、書き込み中の破損は起きない。

## セキュリティ方針

- **認証トークンを保存しない。** DB にも UserDefaults にも書かない
- Claude連携を有効にした場合だけ、Security Frameworkの`SecItemCopyMatching`で
  `Claude Code-credentials`を読み、アクセストークンをAnthropicの固定エンドポイントだけへ送る
- **CLIの認証ファイルを読まない・コピーしない。** `~/.codex/auth.json` は存在確認のみ、中身は開かない
- **プロンプト本文・応答本文を保存しない。** パース対象は `usage` / `token_count` 相当のフィールドのみ
- 保存するのは **トークン数・日時・モデル名・利用率・リセット時刻** だけ
- Claude OAuth使用量照会、GitHubへのアプリ更新確認、有効時の `agy usage`（agy 自身が Google へ送信）以外の外部送信は行わない。Analytics・クラッシュレポートは使用しない
- ファイルアクセスは `~/.claude/projects`、`~/.codex/sessions`、`~/.copilot/session-state`、
  `~/.gemini/antigravity-cli/conversations`、`~/.kimi-code/sessions`、`~/.zcode/cli/db/db.sqlite`、
  任意連携時のKeychain項目だけ
- ログに秘密情報を出力しない
- Widget はサンドボックス内で動作し、App Group の JSON しか読めない

本体アプリは App Sandbox を無効にしている。`~/.claude`・`~/.codex`・`~/.copilot`・`~/.gemini`・`~/.kimi-code`・`~/.zcode` はサンドボックス
コンテナの外にあり、読み取りに必要なため。書き込みは自身の Application Support と App Group のみ。

Token MeterはClaude Codeが保存した項目を読み、その**アクセストークン**（有効期限つき。リフレッシュトークンは
含まない）とプラン表示用の項目（`subscriptionType`・`rateLimitTier`）だけを自分専用のKeychain項目 `com.tokenmeter.app.claude-access-token` に保持する。Claude Codeの項目を開くのは、
保持したトークンが無い・期限切れ・Anthropicに拒否されたときだけで、更新のたびには開かない。そのため
アプリ更新や1回だけの「許可」のたびにmacOSのパスワード入力を求められることはない。Claude使用量チェックを
オフにすると保持したトークンは削除する。トークンの更新（リフレッシュ）は従来どおり行わない。

### Keychain / Sandbox / 配布上の制約

- 現在の本体ターゲットは`ENABLE_APP_SANDBOX=NO`で、Keychain access groupは指定していない。
  直接配布版では一般のGeneric Passwordを`SecItemCopyMatching`で照会できるが、項目のACLによって
  初回アクセス確認が出る、または拒否される場合がある。
- WidgetはSandbox有効だがKeychainにもネットワークにも触れず、本体が資格情報を除いて書いた
  App Groupスナップショットだけを読む。
- Sandboxを有効にすると、Claude Codeとは署名チーム／Keychain access groupを共有していないため、
  Claude Codeが作成した項目を通常は読めない。勝手にSandboxを無効化するフォールバックは行わない。
- Mac App Store版はSandboxが原則必要なうえ、現在のローカルログ読み取りにも同じ制約があるため、
  この方式のClaude連携をそのまま提供するのは現実的ではない。Anthropicが公式API／共有access group／
  安全なIPCを提供しない限り、直接配布の非Sandbox版が実用的な構成となる。
- トークン手入力は実装しない。Sandbox版が必要なら、ユーザーが明示的に起動する非Sandboxの
  署名済みヘルパーまたはClaude Code側の公式ローカル連携が必要だが、現時点では採用していない。

## 更新のタイミング

| 経路 | 実装 |
|---|---|
| アプリ起動時 | `applicationDidFinishLaunching` |
| CLIログ更新時 | FSEvents（3秒デバウンス） |
| 一定間隔 | タイマー（既定5分。最短1分） |
| 手動更新 | メニューバー / ダッシュボードの更新ボタン |
| macOS復帰時 | `NSWorkspace.didWakeNotification` |
| 日付変更時 | `NSCalendarDayChanged` |

更新は直列化してあり、同時実行しない。タイムアウトあり。
ログは**追記分だけ**を読む（ファイルオフセットを永続化）ので、2回目以降は軽い。
Claude OAuthの成功値はメモリに5分キャッシュし、失敗時も前回値とその更新時刻を維持する。

## トラブルシューティング

**メニューバーに何も出ない**
→ まず 設定 > メニューバー >「Show Token Meter in the menu bar」を確認。
これをオフにすると Dock アイコンに切り替わる（ウィンドウを開けなくならないように）。

→ オンなのに見えない場合、**メニューバーの空きが足りずに macOS が項目を隠している**可能性が高い。
ノッチ付きMacで、前面アプリのメニューが多いときに起きる。実機で確認した挙動として、
このときステータス項目自体は生成されている（`NSStatusBarWindow` が画面外座標に配置される）。
メニューバーの `•••` をクリックするか、他のメニューバー常駐アプリを減らすと表示される。
表示形式を Compact / Icon only にすると幅が縮むので改善することがある。

**Claude Code の利用率が出ない**
→ 設定 > Claudeプラン利用状況 でOAuth使用量チェックを有効にし、Claude Codeでログイン済みか確認する。
Keychain拒否、401/403、レート制限、オフライン、API形式変更は画面上で区別して表示する。
連携を無効にした場合も5時間枠・直近7日のローカルトークン数は表示できる。

**Claude Code の5時間リセット時刻がずれている気がする**
→ その可能性はある。この時刻は Anthropic が出力した値ではなく、
「セッションは最初のメッセージで始まり5時間続く」という公開仕様を
**このMacのログに当てはめて再現した推定値**（UI では *estimated* と表示）。
claude.ai のブラウザ利用や他のマシンでの Claude Code 利用で枠が始まっていた場合、
こちらの推定は実際より遅くなる。正確な値は Claude Code 内の `/usage` で確認できる。

**Codex の5時間枠が表示されない**
→ Codex は `rate_limits` に5時間枠を常に含めるわけではない（週次枠のみのセッションがある）。
報告が無いときは推測せず、行ごと表示しない。

**Codex の利用率が出ない**
→ `codex login` 済みか、Codex を1回でも実行したかを確認。
「接続」タブに具体的な対処が出る。

**Copilot CLI のトークン数が出ない**
→ セッションを1回**終了**したか確認する。Copilot は `session.shutdown` イベントでしか
トークン数を確定させないため、実行中のセッションは反映されない。
Copilot に利用率・リセット時刻の行が無いのは仕様（ローカルログに存在しない）。

**Widget にデータが出ない**
→ App Group には署名が必要。設定 > Diagnostics で `App Group: Unavailable` なら、
Xcode で開発チームを設定して再ビルドする。

**数字が古い**
→ 更新から1時間以上経過すると「Data may be outdated」と明示される。
古いデータを最新のように見せることはしない。

**表示がおかしい / 数字を疑うとき**
→ 設定 > Diagnostics に、DBパス・スナップショットパス・各プロバイダの検出状態・
読み取り元パス・最終更新時刻・直近のエラーがすべて出る。

## 構成

```
TokenMeterCore/          Swift Package（UI非依存・テスト対象）
  Models/                UsageSnapshot, UsageWindow, UsageEvent, TokenWindowUsage, 可用性・エラー
  Parsing/               ClaudeCodeLogParser, CodexLogParser, CopilotLogParser, AntigravityConversationParser, KimiCodeLogParser, ZCodeUsageParser, 増分JSONLリーダー
  Providers/             UsageProvider プロトコルと6実装 + Claude OAuth 使用量照会
  Persistence/           UsageStore(SQLite), SharedSnapshotStore(App Group)
  Aggregation/           日次集計・モデル別集計
  Monitoring/            FSEvents ディレクトリ監視
  Support/               パス定義、利用枠リセット検出、残量から求める警告レベル
TokenMeterApp/           メニューバー・ダッシュボード・設定・通知（英・日・簡体字中国語・韓国語）
TokenMeterWidget/        Small / Medium / Large
Windows/                 凍結済みのWindows参照ソース（C# / .NET 10 / WinUI 3）
docs/data-sources.md     データソース調査結果
docs/claude-sign-in.md   Claude Codeのサインイン・Keychain許可の手動手順
docs/release-runbook.md  macOSリリース手順
```

データ取得・ログ解析・UI は分離してある。Widget は Core のモデルだけを共有し、ログには触れない。
Windows版はmacOS版のソースに依存せず、匿名化fixtureだけを共有する。

## 既知の制限

- Claude使用量は非公開OAuthエンドポイントとClaude Codeの資格情報形式に依存し、予告なく動かなくなる可能性がある
- Keychain項目のアクセス制御によっては、Sandbox無効の直接配布版でもユーザー許可または再署名後の再許可が必要
- Claude Code の5時間枠の区切りは**推定**であり、claude.ai や他のマシンでの利用は見えない。
  トークン数そのものは実測だが、「このMacの Claude Code 分だけ」の合計である
- Codex の5時間枠は、Codex が `rate_limits` に含めたセッションでのみ表示される
- Copilot CLI はセッション終了時にしかトークン数を確定させないため、実行中のセッションは反映されない。
  利用枠をローカルへ公開していないので、利用率・残量・リセット時刻も表示できない
- Antigravity CLI の利用枠は任意の `agy usage` 照会が必要で、1回に数秒かかる。
  トークン数はこの Mac の `agy` のみ（Antigravity IDE は含まない）だが、利用枠はアカウント全体の値
- 小・中ウィジェットに入るのは2プロバイダー（有効な先頭2つ）。大ウィジェットは有効なすべてを表示する
- Kimi Code CLI と ZCode は利用枠をローカルに公開していないため、トークン数のみ表示する。
  ZCode のトークン数は CLI のデータベース（`~/.zcode/cli`）が対象
- 初回起動時は全ログを読むため数秒かかる（実測: 約4秒 / ログ約680MB）。2回目以降は差分のみ
- メニューバーの空きが無いと macOS が項目を隠す（上記トラブルシューティング参照）
- Developer ID署名済み・Notarization済みアプリでApp Groupコンテナ作成とスナップショット書き込みを確認済み。
  Widgetのデスクトップ上での最終描画は別Macでの配布テストが必要
- 目視確認済み: メニューバー項目・ポップオーバー・ダッシュボード・接続画面（ライト/ダーク両モード）。
  ただし時間枠の行（5時間枠・週次）はダークモードでのみ実機確認しており、ライトモードは未確認

## 貢献・報告

| | |
|---|---|
| プルリクエスト | [CONTRIBUTING.md](CONTRIBUTING.md) |
| 行動規範 | [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) |
| 脆弱性の報告 | [SECURITY.md](SECURITY.md)（GitHubの非公開報告を使用。公開Issueにはしない） |

Issue・PR・fixtureに、プロンプト本文・応答本文・認証情報・実際のパスなどの個人情報を含めないこと。

## ライセンス

Apache License 2.0。全文は [LICENSE](LICENSE) を参照。

```
Copyright 2026 TakeruF

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
```

「Token Meter」は TakeruF の商標であり、Apache License 2.0 第6条により本ライセンスは
商標の使用を許諾しない。フォークや派生物は別の名前を使用すること。

バイナリに同梱している第三者コンポーネント（Sparkle ほか）の著作権表示とライセンスは
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) にある。再配布時は [NOTICE](NOTICE) を
同梱すること（Apache License 2.0 第4条(d)）。

Token Meter は Anthropic、OpenAI、GitHub、Microsoft と提携しておらず、これらによる承認も受けていない。
