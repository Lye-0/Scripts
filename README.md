# Scripts

個人用スクリプト・開発支援ツール集です。

## ツール一覧

| ツール | 対象環境 | 機能 | 導入・操作方法 |
|---|---|---|---|
| LastOutput | Windows / PowerShell 7 | 直前の出力を再利用 | [README](./pwsh/LastOutput/README.md) |
| LastOutput | WSL / Linux 版 PowerShell 7 | 直前の出力を再利用 | [README](./wsl/LastOutput/README.md) |

## ディレクトリ構成

<details>
<summary>詳細を表示</summary>

```text
Scripts/
├── .github/workflows/
├── .gitattributes
├── .gitignore
├── README.md
├── pwsh/
│   └── LastOutput/   # Windows 版
└── wsl/
    └── LastOutput/   # WSL 版
```

</details>

## 開発・管理

<details>
<summary>詳細を表示</summary>

- `Scripts/` を Git 管理のルートとする。
- Windows 版と WSL 版は独立して開発・導入する。
- 開発用ソースとインストール先を分離する。
- テスト・インストール・アンインストールは各ツールの README を参照する。
- Windows 版の自動テストは GitHub Actions で実行する。

### コミット例

```text
feat(LastOutput): 出力補完機能を追加
```

### バージョンタグの例

```text
LastOutput/v0.2.6
wsl/LastOutput/v0.1.0
```

</details>
