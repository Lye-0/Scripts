# Scripts

個人用スクリプト・開発支援ツール集。実行環境ごとに分類し、各ツールは独立して開発・導入します。

## ツール一覧

| ツール | 対象環境 | 説明 |
| --- | --- | --- |
| [pwsh-last-output](pwsh/pwsh-last-output/README.md) | Windows / PowerShell 7.2+ | 直前のコマンド出力を番号・Ctrl+X で再利用 |

## 構成

```text
Scripts/
├── .github/workflows/
├── .gitignore
├── .gitattributes
├── README.md
└── pwsh/
    └── pwsh-last-output/
        ├── src/LastOutput/
        ├── scripts/
        ├── tests/
        ├── README.md
        └── VALIDATION.md
```

WSL 用ツールは将来必要になったときに `wsl/` に追加します。Windows 版と WSL 版は独立した実装とし、OS 別の分岐処理をむやみに追加しません。

## 開発

Git 管理のルートは `Scripts/`。各ツールの README に従ってテスト・インストールします。開発ソースと実際のインストール先を分離します。

コミット例: `feat(pwsh-last-output): 出力補完機能を追加`。バージョンはツール単位（例: `pwsh-last-output/v0.2.0`）で管理します。

Windows 自動テストは GitHub Actions の `pwsh-last-output` ワークフローで実行します。端末操作の実機確認は別途必要です。
