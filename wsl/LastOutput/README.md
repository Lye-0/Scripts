# LastOutput 0.1.0 — WSL版

直前のコマンドの出力を次のコマンドの引数として再利用する PowerShell 7 用ツールです。

```powershell
gci
cd (lo)
```

> [!NOTE]
> WSL 内の Linux 版 `pwsh` が対象です（Bash・Zsh は対象外）。
> 初期移植版のため、WSL 実機での動作確認は未実施です。

## 対象環境

<details>
<summary>詳細を表示</summary>

- WSL（Ubuntu / Debian など）
- Linux 版 PowerShell 7.2 以降
- PSReadLine（Emacs または Windows 編集モード）
- ConsoleHost / VT・ANSI 対応ターミナル

sudo・追加パッケージ・Vim のインストールは不要です（pwsh は別途必要）。

</details>

## ディレクトリ構成

<details>
<summary>詳細を表示</summary>

```text
LastOutput/
├── scripts/         # インストール・管理
├── src/LastOutput/  # モジュール本体
├── tests/           # 自動テスト
├── README.md
└── VALIDATION.md
```

Windows 版とは独立した実装です。

</details>

---

## 1. テスト

WSL 内で、リポジトリの `wsl/LastOutput` ディレクトリから実行します。

```bash
pwsh -NoProfile -File ./tests/Run-Tests.ps1
```

テストが成功したら、インストールに進んでください。

<details>
<summary>初回の準備（pwsh・Git）</summary>

WSL の Bash で Linux 版 pwsh の有無を確認します。

```bash
command -v pwsh
pwsh --version
```

未導入の場合は [Microsoft 公式のインストール手順](https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-linux) を参照してください。

WSL 版を GitHub にプッシュ済みであれば、Linux 側のホームディレクトリに clone できます。

```bash
mkdir -p ~/dev
cd ~/dev
git clone https://github.com/Lye-0/scripts.git Scripts
cd Scripts/wsl/LastOutput
```

clone 済みの場合は `git pull` で更新してください。

</details>

---

## 2. インストール

```bash
pwsh -NoProfile -File ./scripts/Install.ps1
```

新しい PowerShell を起動します。

```bash
pwsh
```

### 確認

```powershell
Get-Module LastOutput
Get-PSReadLineKeyHandler | Where-Object Function -eq 'LastOutput'
```

バージョンが `0.1.0` で、メニューのキーが登録されていることを確認してください。

<details>
<summary>インストールオプション・注意事項</summary>

- `-AllHosts`：全ユーザーホスト用プロファイルに登録するオプション。
- 既存プロファイルは変更前にバックアップし、設定の重複登録を防止します。
- 既存の同名関数・エイリアス、キー設定などと競合する場合は読み込みを中止します。
- Linux 標準の `/usr/bin/last` または `/bin/last` と同名の場合は、本モジュールの `last` を優先します。元のコマンドは絶対パスで実行できます。
- 別の WSL ディストリビューションには個別に導入してください。

</details>

---

## 3. インストール先

### モジュール

```text
~/.local/share/powershell/Modules/LastOutput/0.1.0/
```

### プロファイル

```text
~/.config/powershell/Microsoft.PowerShell_profile.ps1
```

通常のプロファイルパスです。実際のパスは pwsh 内で `$PROFILE.CurrentUserCurrentHost` を実行して確認できます。

---

## 4. 操作方法

WSL の pwsh では、ファイルの列挙に `gci`（`Get-ChildItem`）を使用してください。Linux の `ls` は外部コマンドの場合があり、自動取得できないことがあります。

### A. 番号指定

```powershell
gci
lo -List
cd (lo 2)
```

### B. 選択メニュー

```powershell
gci
cd (lo)
```

候補が1件なら直接取得し、複数ならメニューを表示します。

### C. ショートカット

`gci` などを実行した後、コマンド入力中に以下のキーを押します。

| 編集モード | メニュー起動 |
|---|---|
| Emacs（Linux 標準） | Alt + O |
| Windows | Ctrl + X |

| キー | 操作 |
|---|---|
| ← / H | 左へ移動 |
| ↓ / J | 下へ移動 |
| ↑ / K | 上へ移動 |
| → / L | 右へ移動 |
| Tab / Shift + Tab | 次 / 前の候補 |
| 0 ～ 9 | 番号指定 |
| Backspace | 番号の修正 |
| Enter | 選択確定 |
| Esc / Ctrl + X | キャンセル |

ショートカットで開いた場合、1回目の Enter は候補の挿入、2回目はコマンドの実行です。`cd (lo)` で開いた場合は、選択確定後に `cd` を続行します。

<details>
<summary>Windows と同じ Ctrl + X を使用する場合</summary>

pwsh のプロファイル内で、LastOutput の管理ブロックより前に追加します。

```powershell
Set-PSReadLineOption -EditMode Windows
```

PowerShell を再起動してください。通常の PSReadLine キー配置も Windows 編集モードに変わります。Vi 編集モードは対象外です。

</details>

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
gci
cd (lo)

# 親ディレクトリ内の項目へ移動
gci ../
cd (lo)

# ファイルの内容を表示
gci
Get-Content -LiteralPath (lo)
```

### 外部コマンドの出力

Linux の端末に直接書き込まれる出力の自動取得には対応していません。パイプラインへ明示的に渡してください。

```powershell
git branch --format='%(refname:short)' | Out-Default
lo -List
```

対話型 CLI にはこの方法を使用しないでください。

<details>
<summary>候補の取得・選択ルール</summary>

- 番号は1から開始します。
- 候補が0件の場合はエラーになります。
- キャンセル・範囲外指定時は元の候補を保持する設計です。
- ファイル・ディレクトリはオブジェクト単位で取得し、空白を含む名前も保持します。
- カレントディレクトリ外の項目は絶対パスを使用します。
- テキストはスペース・タブ・改行で分割します。
- 入力欄への挿入時は必要に応じて引用符を付与します。
- 出力のない通常コマンドの後は候補を消去します。
- `-List` は表示専用です。引数の取得には使わないでください。

</details>

<details>
<summary>ls を Get-ChildItem として使用する場合</summary>

必要であればプロファイルに以下を追加できます。

```powershell
Set-Alias -Name ls -Value Get-ChildItem
```

Linux 本来の `ls` のオプションや動作が変わるため、自動設定は行いません。元のコマンドは `/usr/bin/ls` などで呼び出せます。

</details>

---

## 5. アンインストール

`wsl/LastOutput` ディレクトリから実行します。

```bash
pwsh -NoProfile -File ./scripts/Uninstall.ps1
```

アンインストール後、PowerShell を再起動してください。

<details>
<summary>アンインストールオプション・注意事項</summary>

- 登録したプロファイルの管理ブロックと、この版の既知のインストールファイルを削除します。
- 既存のプロファイルは維持します。
- `-KeepFiles`：モジュール本体を保持します。
- 別ホストから参照されている場合はモジュールを保持します。
- 任意で追加した編集モードや `ls` エイリアスの設定は手動で取り除いてください。

</details>

---

## 内部仕様・制約

<details>
<summary>詳細を表示</summary>

### 出力取得

- `Out-Default`：PowerShell パイプラインの出力取得
- `PSConsoleHostReadLine`：入力受付・出力確定
- PSReadLine：キーバインド・入力欄の編集
- VT / ANSI：選択メニューの描画

Linux では Windows 版の画面バッファ取得を使用しません。外部 CLI の直接出力、`Write-Host`、進捗、全画面アプリなどの出力は取得できない場合があります。外部 CLI のパイプ接続で表示形式が変わる場合もあります。

### 保存上限

| 項目 | 上限 |
|---|---:|
| 候補数 | 5,000件 |
| 元オブジェクト | 2,000件 |
| 捕捉文字列 | 約512 Ki文字 |

### プライバシー

出力はセッション内のメモリにのみ保存します。ログの永続化やネットワーク送信は行いません。秘密情報は `lo -Clear` で消去できます。実行した引数は通常の PSReadLine 履歴に残る場合があります。

### 検証

検証状況は [VALIDATION.md](./VALIDATION.md) を参照してください。自動テストに加え、実際の端末で番号指定・メニュー・キャンセル後の再選択・親ディレクトリ・再起動時の読み込みを確認してください。

</details>
