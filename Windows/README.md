# Archived Windows reference source

> **Windows版の開発・サポートは終了しています。** このディレクトリは参照用です。
> 新規リリース、更新、保守、Microsoft Storeへの提出、直接配布は行いません。
> 現在の開発・配布・サポート対象はmacOS版のみです。

Windows専用のGitHub Actions、署名・配布スクリプト、署名ポリシーは削除しました。
過去のソース、テスト、依存関係のlockファイルは凍結時点の状態で残しています。
署名・配布手順の履歴が必要な場合はGitの履歴を参照してください。

## 残しているソース

| ディレクトリ | 内容 |
|---|---|
| `src/TokenMeter.Windows.Core` | パーサー、集計、SQLite、Claude利用枠照会、監視 |
| `src/TokenMeter.Windows.App` | WinUI 3のUI、通知領域、OS連携、MSIX manifest |
| `src/TokenMeter.Windows.Setup` | 過去のSetup実装 |
| `tests/` | 過去のCore・Setupテスト、C# API整合性確認 |

macOS版のソースには依存せず、`TokenMeterCore/Tests/TokenMeterCoreTests/Fixtures/`の
匿名化済みfixtureだけを共有しています。これらのテストはCIでは実行しません。

凍結時点の.NET SDK指定は、このディレクトリ内の`global.json`へ移しました。
依存パッケージは更新していません。

過去の依存関係は[Windows dependency and asset audit](../docs/windows-dependency-audit.md)、
過去のビルドの削除方法は[installation and uninstallation](../docs/windows-uninstall.md)を参照してください。
