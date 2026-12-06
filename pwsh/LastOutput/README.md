
# LastOutput 0.2.6

直前のコマンドの出力を次のコマンドの引数として再利用する PowerShell 7 用ツールです。

```powershell
ls
cd (lo)
```

## 対象環境

<details>
<summary>詳細を表示</summary>

- Windows 10 / 11
- PowerShell 7.2 以降
- PSReadLine（Windows 編集モード）
- Windows Terminal / VS Code 統合ターミナル
- VT / ANSI 対応ターミナル

管理者権限・追加パッケージ・Vim のインストールは不要です。

</details>

## ディレクトリ構成

<details>
<summary>詳細を表示</summary>

```text
LastOutput/
├── scripts/
├── src/LastOutput/
├── tests/
├── README.md
└── VALIDATION.md
```

</details>



## 1. テスト


`pwsh/LastOutput` ディレクトリで実行します。

```powershell
pwsh -NoProfile -File ./tests/Run-Tests.ps1
```

ダウンロードしたスクリプトがブロックされている場合は、内容を確認した上で解除してください。

```powershell
Get-ChildItem -Recurse -File |
    Where-Object Extension -in '.ps1','.psm1','.psd1' |
    Unblock-File
```

テストが成功したら、インストールに進んでください。

---

## 2. インストール

```powershell
./scripts/Install.ps1
```

インストール後、PowerShell を再起動してください。

### 確認

```powershell
Get-Module LastOutput
Get-PSReadLineKeyHandler -Chord Ctrl+x
```

<details>
<summary>インストールオプション・注意事項</summary>

- `-AllHosts`：すべてのユーザーホスト用プロファイルに登録
- 既存のプロファイルは変更前にバックアップ
- 再インストールによる設定の重複登録なし
- 既存コマンドやキーバインドと競合する場合は有効化しない
- 実行ポリシーは変更しない

</details>

---

## 3. インストール先

### モジュール

```text
~/Documents/PowerShell/Modules/LastOutput/0.2.6/
```

### プロファイル

```powershell
$PROFILE.CurrentUserCurrentHost
```

通常の構成：

```text
Documents/PowerShell/
├── Microsoft.PowerShell_profile.ps1
└── Modules/
    └── LastOutput/
        └── 0.2.6/
            ├── LastOutput.psd1
            ├── LastOutput.psm1
            ├── Load-LastOutput.ps1
            └── Private/
```

---

## 4. 操作方法

### A. 番号指定

```powershell
ls
lo -List
cd (lo 2)
```

### B. 選択メニュー

```powershell
ls
cd (lo)
```

候補が複数ある場合は選択メニューが表示されます。

### C. ショートカット

`ls` などを実行した後、コマンド入力中に **Ctrl + X** を押します。

| キー | 操作 |
|---|---|
| Ctrl + X | メニューを開く |
| ← / H | 左へ移動 |
| ↓ / J | 下へ移動 |
| ↑ / K | 上へ移動 |
| → / L | 右へ移動 |
| Tab | 次の候補 |
| Shift + Tab | 前の候補 |
| 0 ～ 9 | 番号指定 |
| Backspace | 番号の修正 |
| Enter | 選択確定 |
| Esc / Ctrl + X | キャンセル |

Ctrl + X で開いた場合、1回目の Enter で候補を挿入し、2回目の Enter でコマンドを実行します。

文字列を選択している場合は、通常の切り取りが優先されます。

### コマンド一覧

`last` と `lo` は同じコマンドです。

| コマンド | 動作 |
|---|---|
| `lo` | 候補を選択 |
| `lo -List` | 候補一覧を表示 |
| `lo 2` | 2番目の候補 |
| `lo -1` | 最後の候補 |
| `lo -2` | 最後から2番目の候補 |
| `lo 1,3` | 複数指定 |
| `lo (1..3)` | 範囲指定 |
| `lo -All` | 全候補 |
| `lo -Raw` | 分割前の出力 |
| `lo -Status` | 取得状況 |
| `lo -Clear` | 候補を消去 |

### 使用例

```powershell
# ディレクトリの移動
ls
cd (lo)

# 親ディレクトリ内の項目へ移動
ls ../
cd (lo)

# VS Code でファイルを開く
ls
code (lo)

# 複数ファイルを開く
ls
code (lo 1,3)

# ファイルの内容を表示
ls
cat (lo)
```

<details>
<summary>候補の取得・選択ルール</summary>

- 番号は1から開始
- 候補が1件の場合は直接取得
- 候補が複数の場合はメニューを表示
- キャンセル・範囲外指定時は元の候補を保持
- ファイル・ディレクトリはオブジェクト単位で取得
- カレントディレクトリ外の項目は絶対パスを使用
- 空白を含むファイル名にも対応
- テキストはスペース・タブ・改行で分割
- 入力欄への挿入時は必要に応じて引用符を付与
- 出力のない通常コマンドの後は原則として候補を消去

`-List` は表示専用です。コマンドの引数取得には使用しないでください。

</details>

<details>
<summary>外部コマンドの出力を取得できない場合</summary>

外部 CLI の直接出力は、環境によって取得できない場合があります。

取得できない場合は、PowerShell のパイプラインを経由させてください。

```powershell
git branch --format='%(refname:short)' | Write-Output
lo -List
```

対話型 CLI にはこの方法を使用しないでください。

</details>

---

## 5. アンインストール

`pwsh/LastOutput` ディレクトリで実行します。

```powershell
./scripts/Uninstall.ps1
```

アンインストール後、PowerShell を再起動してください。

<details>
<summary>アンインストールオプション・注意事項</summary>

- 登録したプロファイル設定のみを削除
- 既存のプロファイルは維持
- `-KeepFiles`：モジュール本体を保持
- 別ホストから参照されている場合はモジュールを保持

</details>

---

## 内部仕様・制約

<details>
<summary>詳細を表示</summary>

### 出力取得

- `Out-Default`：PowerShell オブジェクトの取得
- `PSConsoleHostReadLine`：入力受付・出力確定
- `RawUI.GetBufferContents()`：直接コンソール出力の取得補助
- PSReadLine：キーバインド・入力欄の編集
- VT / ANSI：選択メニューの描画

外部 CLI、全画面アプリ、複数行プロンプトなどの出力は、完全に取得できるとは限りません。

### 保存上限

| 項目 | 上限 |
|---|---:|
| 候補数 | 5,000件 |
| 元オブジェクト | 2,000件 |
| 捕捉文字列 | 約512 Ki文字 |
| コンソール画面 | 250行 |

### プライバシー

出力はセッション内のメモリにのみ保存します。
ファイルへのログ保存やネットワーク送信は行いません。

秘密情報を取得した場合は `lo -Clear` で消去してください。
実行したコマンドは通常の PSReadLine 履歴に残る場合があります。

### 検証

検証状況については [VALIDATION.md](./VALIDATION.md) を参照してください。

</details>
