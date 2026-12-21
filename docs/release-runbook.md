# Token Meter リリース手順書

次の依頼を受けたときに使う、署名・公証・Sparkle 更新・GitHub Release までを含む手順です。

> 更新を反映してzipを作って、commit/pushおよび、github releaseまで作成して。aboutページ更新も忘れずに

この手順は `v1.1.4` と同じ `scripts/release.sh` のフローで、`v1.1.8` の公開時に検証済みです。

## 前提条件

- `main` がリモートと同期していること
- Xcode、XcodeGen、GitHub CLI（`gh`）を利用できること
- Developer ID の署名証明書、Apple Developer アカウント、Sparkle の Keychain キー `com.tokenmeter.app` がこの Mac に設定済みであること
- `gh auth status` が成功し、対象リポジトリへの push・Release 作成権限があること

リリース対象外のローカルメモや作業中ファイルがあれば、事前に `git status --short` で確認し、コミットに含めないでください。

## 1. バージョンとリリースノートを更新する

次のバージョンを決めます。通常のパッチリリースでは `1.1.8` のように PATCH を 1 つ上げ、build number も 1 つ上げます。

1. `project.yml` の `MARKETING_VERSION` と `CURRENT_PROJECT_VERSION` を更新する。
2. `docs/releases/v<version>.md` を追加する。リリースノートは多言語対応で、1 ファイル内に全言語のセクションを持たせる。
   - 先頭に `# Token Meter <version>` のタイトル行を 1 つ置く。
   - その下に `## English` / `## 日本語` / `## 中文` / `## 한국어` の 4 セクションを、この順で並べる。各セクション内の小見出しは `### ` を使う（`docs/releases.html` が描画時に 1 段繰り上げる）。
   - 各言語に変更内容、動作環境、インストール手順を記載する。`docs/releases.html` は該当言語セクションが空のときだけ English にフォールバックするため、原則すべての言語を翻訳する。
   - `docs/release-notes/v<version>.html` も追加する。これは Sparkle 更新ダイアログ専用の自己完結した静的 HTML で、同じ 4 言語の本文を含める。JavaScript、外部スクリプト、`fetch` に依存させない（Sparkle は HTML を属性付きテキストへ変換するため、JavaScript を実行しない）。
     ダークモードでも読めるよう、直前の版の `<style>`（`color-scheme: light dark` と `prefers-color-scheme: dark` の文字色）をそのまま使う。`body` の文字色だけを固定すると、Sparkle がダークモードで差し込む白い文字色が上書きされて黒文字になる。
3. 公開サイト（About ページ）とリリース一覧を更新する。
   - `docs/releases/v<version>.md` を `TakeruF/me` の `src/content/token-meter/releases/` に同期する。takeruf.com の一覧はファイル名を数値順に列挙するため、手動の versions 配列は不要。
   - `TakeruF/me/scripts/verify-export.mjs` のリリース件数を更新し、全4言語の静的出力を検証する。
   - ダウンロード先は GitHub Releases の最新版を使う。バージョン固定の ZIP URL がある場合は新バージョンに更新する。
   - `docs/index.html` と `docs/releases.html` は takeruf.com への転送ページとして維持する。
   - 旧互換ページ `docs/release-notes.html` の `versions` 配列と CSS キャッシュバスター、および `docs/localization.js` の全言語の `downloadVersion` も更新する。

   GitHub Pages の公開全体は停止しない。`appcast.xml` と `scripts/release.sh` が Sparkle 用の `docs/release-notes/v<version>.html` を引き続き参照している。紹介・履歴・プライバシー・サインインガイドの移行先は takeruf.com、使用データの調査記録は GitHub リポジトリに残す。

まだ Release は存在しないため、新しいリリースノート内の ZIP 名に対応するアセットは未公開です。Release 作成後に takeruf.com 側を commit/push して配信し、公開確認します。

## 2. 事前検証する

```zsh
xcodegen generate
swift test --package-path TokenMeterCore
xcodebuild build \
  -project TokenMeter.xcodeproj \
  -scheme TokenMeter \
  -configuration Release \
  -destination 'platform=macOS' \
  CODE_SIGNING_ALLOWED=NO
git diff --check
```

テストまたはビルドが失敗した場合は、リリース作業を進めず修正します。

## 3. Developer ID 署名と Apple 公証を申請する

```zsh
scripts/release.sh prepare
```

このコマンドは、テスト、archive、Developer ID 署名済み export、署名検証、Apple Notary Service への upload を実行します。

`finish` はarchive内のSparkleと同じバージョンの`generate_appcast`と`generate_keys`だけを使用します。
`build/`とXcodeのDerivedDataにあるSPM成果物を検索し、古いバージョンのツールは除外します。
`SPARKLE_BIN_DIR`を指定する場合も、対応するSparkle配布物の`bin`ディレクトリを使ってください。

`Config/ExportOptions-Notarize.plist` の `destination=upload` は Apple へ直接アップロードするため、`build/notarize-upload` が残らないことがあります。これは正常です。`xcrun notarytool` の別プロファイルを作る必要はありません。

Apple の処理が完了したら、次を実行します。

```zsh
scripts/release.sh finish
```

成功時には以下が生成・検証されます。

- `build/notarized/TokenMeter.app` — ステープル済みアプリ
- `build/TokenMeter-<version>.zip` — 公証済み配布 ZIP
- `appcast.xml` — EdDSA 署名済みの Sparkle 更新フィード
- `build/updates/TokenMeter<build>-*.delta` — Sparkle 差分更新

`finish` は `codesign`、`stapler validate`、`spctl` も実行します。`accepted` と `source=Notarized Developer ID` を確認してください。Sparkle のシンボリックリンク権限に関する delta の警告は、これまでのリリースと同様に許容されます。

## 4. 生成物と appcast を確認する

```zsh
VERSION=1.1.8
BUILD=11

plutil -extract CFBundleShortVersionString raw \
  build/notarized/TokenMeter.app/Contents/Info.plist
plutil -extract CFBundleVersion raw \
  build/notarized/TokenMeter.app/Contents/Info.plist
shasum -a 256 "build/TokenMeter-$VERSION.zip"
du -h "build/TokenMeter-$VERSION.zip"
git diff -- appcast.xml docs/index.html docs/releases.html docs/localization.js project.yml
```

確認項目:

- app の version/build と `project.yml` が一致する
- `appcast.xml` の full ZIP の URL、サイズ、EdDSA 署名が新バージョンを指す
- `appcast.xml` の新しい item に `sparkle:releaseNotesLink` があり、`https://takeruf.github.io/token_meter/release-notes/v<version>.html` を指す。ページは JavaScript を使わない自己完結した静的 HTML である
- `docs/release-notes/v<version>.html` が存在し、`<script>` を含まない（`scripts/release.sh finish` もこの条件を検証する）
- `appcast.xml` に新 build から過去 build への delta がある
- About ページの全 ZIP URL と全言語の表示バージョンが新バージョンになっている
- `docs/releases/v<version>.md` に 4 言語すべてのセクションがある
- 紹介ページとリリースノートは takeruf.com（`TakeruF/me` リポジトリ）が配信する。`docs/index.html` と `docs/releases.html` は takeruf.com への転送ページで、更新は不要
- `docs/releases/v<version>.md` を `TakeruF/me` の `src/content/token-meter/releases/` へ同期し、takeruf.com を再ビルドする

## 5. コミット、タグ付け、push する

リリースに必要な変更だけを明示的に stage します。`build/` は `.gitignore` 済みなので stage しません。

```zsh
VERSION=1.1.8

git add \
  TokenMeterApp \
  TokenMeterWidget \
  appcast.xml \
  docs/index.html \
  docs/releases.html \
  docs/release-notes.html \
  "docs/release-notes/v$VERSION.html" \
  docs/localization.js \
  docs/release-runbook.md \
  "docs/releases/v$VERSION.md" \
  scripts/release.sh \
  project.yml
git diff --cached --check
git switch -c "release/v$VERSION"
git commit -m "Release Token Meter $VERSION"
git push -u origin "release/v$VERSION"
# PR 本文をファイルに用意し、required check の成功後に main へ取り込む。
gh pr create --base main --head "release/v$VERSION" \
  --title "Release Token Meter $VERSION" --body-file /tmp/tokenmeter-release-pr.md
gh pr checks --watch
gh pr merge --squash
# 取り込み後の main をタグ付けする。保護設定を迂回しない。
git switch main
git pull --ff-only
git tag -a "v$VERSION" -m "Release Token Meter $VERSION"
git push origin "v$VERSION"
```

プッシュ後に確認します。

```zsh
git status --short --branch
git log -1 --oneline --decorate
git ls-remote --tags origin "refs/tags/v$VERSION"
```

## 6. GitHub Release を公開する

full ZIP と、appcast に記載したすべての delta を同じ Release に添付します。

```zsh
VERSION=1.1.8
BUILD=11

gh release create "v$VERSION" \
  "build/TokenMeter-$VERSION.zip" \
  build/updates/TokenMeter"$BUILD"-*.delta \
  --title "Token Meter $VERSION" \
  --notes-file "docs/releases/v$VERSION.md"

gh release view "v$VERSION" --json url,isDraft,isPrerelease,assets
```

Release は draft / prerelease ではなく公開状態にします。asset 数、ファイル名、サイズが `appcast.xml` と一致することを確認してください。

## 7. 公開後の最終確認

```zsh
curl -fsSL --max-time 20 https://takeruf.com/ja/projects/token-meter/releases \
  | rg "Token Meter.*$VERSION"
```

以下を最終報告します。

- リリース URL
- version / build
- ZIP の SHA-256
- 実行したテスト・署名・公証検証
- リリース対象から除外したローカルファイル（存在する場合）
