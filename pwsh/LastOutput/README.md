# LastOutput 0.2.8

直前のコマンドの出力を次のコマンドの引数として再利用する PowerShell 7 用ツールです。

```powershell
ls
cd (lo)
# または: lo cd
```

## 対象環境

<details>
<summary>詳細を表示</summary>

- Windows 10 / 11、PowerShell 7.2 以降（Windows PowerShell 5.1 は対象外）
- PSReadLine（Windows 編集モード）
- ConsoleHost / Windows Terminal / VS Code 統合ターミナル（VT / ANSI 対応）

管理者権限・追加パッケージ・Vim のインストールは不要です。
WSL の Bash では [WSL 版](../../wsl/LastOutput/README.md) を使用してください。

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

</details>

---

## 1. テスト

`pwsh/LastOutput` ディレクトリで実行します。

```powershell
pwsh -NoProfile -File ./tests/Run-Tests.ps1
```

<details>
<summary>スクリプトがブロックされている場合</summary>

内容を確認し、信頼できる場合は配布スクリプトのブロックを解除してください。

```powershell
Get-ChildItem -Recurse -File |
    Where-Object Extension -in '.ps1','.psm1','.psd1' |
    Unblock-File
```

実行ポリシー自体は変更しません。解除後にテストを再実行してください。

</details>

テストが成功したら、インストールに進んでください。

---

## 2. インストール

```powershell
./scripts/Install.ps1
```

インストール・更新後は、既存の PowerShell セッションを閉じて開き直してください。

### 確認

```powershell
Get-Module LastOutput
Get-PSReadLineKeyHandler -Chord Alt+o
```

バージョンが `0.2.8`、Alt + O の機能が `LastOutput` であることを確認してください。

<details>
<summary>インストールオプション・注意事項</summary>

- `-AllHosts`：すべてのユーザーホスト用プロファイルに登録
- 既存のプロファイルは変更前にバックアップし、重複登録を防止
- 既存コマンドや Alt + O のキーバインドと競合する場合は読み込みを中止
- 更新時は同じホスト・オプションでインストーラーを再実行
- 旧版は自動削除しない（他のプロファイルが参照していなければ削除可能）

旧版で Ctrl + X が割り当てられたセッションは閉じてください。新しいセッションでは LastOutput は Ctrl + X を変更しません。

</details>

---

## 3. インストール先

### モジュール

```text
~/Documents/PowerShell/Modules/LastOutput/0.2.8/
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
        └── 0.2.8/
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
# または: lo 2 cd
```

### B. 選択メニュー

```powershell
ls
cd (lo)
# または: lo cd
```

候補が1件なら直接取得し、複数件なら選択メニューを表示します。

### C. ショートカット

`ls` などを実行した後、コマンド入力中に **Alt + O** を押します。

| キー | 操作 |
|---|---|
| Alt + O | メニューを開く |
| ← / H | 左へ移動 |
| ↓ / J | 下へ移動 |
| ↑ / K | 上へ移動 |
| → / L | 右へ移動 |
| Tab | 次の候補 |
| Shift + Tab | 前の候補 |
| 0 ～ 9 | 番号指定 |
| Backspace | 番号の修正 |
| Enter | 選択確定 |
| Esc / Alt + O | キャンセル |

Alt + O で開いた場合、1回目の Enter で候補を挿入し、2回目の Enter でコマンドを実行します。
`cd (lo)` で開いた場合は、選択確定後に `cd` を続行します。
Ctrl + X は標準の切り取り操作のままです。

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
| `lo cd` | 選択した候補で移動 |
| `lo 2 cd` | 2番目の候補で移動 |
| `lo -Pick cd` | 選択して実行（明示指定） |
| `lo 1,3 code` | 複数候補で実行 |
| `lo (1..3) code` | 範囲指定で実行 |
| `lo -All code` | 全候補で実行 |

### 使用例

```powershell
# ディレクトリの移動
ls
lo cd

# 親ディレクトリ内の項目へ移動
ls ../
lo 1 cd

# VS Code で複数ファイルを開く
ls
lo 1,3 code

# Git ブランチ切り替え（候補を取得済みの場合）
lo 2 git switch
```

<details>
<summary>コマンド実行の仕様・注意事項</summary>

- 従来の `cd (lo 1)` と、新しい `lo 1 cd` の両方に対応。
- `lo [候補指定] コマンド [引数...]` の末尾に候補を個別の引数として渡す。
- 0件・不正番号・キャンセル時はコマンドを実行しない。
- `lo` から直接実行した場合、従来の管理コマンドと同様に元の候補を保持する。
- コマンドレットの名前付きパラメーター、配列として受け取るパラメーター、呼び出し元のローカル関数などには制約がある。必要なら `Set-Location -LiteralPath (lo 1)` のような従来の構文を使用する。
- 候補はコードとして再解釈しないが、ワイルドカードや外部 CLI のオプション解釈は対象コマンドの仕様に従う。

</details>

<details>
<summary>候補の取得・選択ルール</summary>

- 番号は1から開始。0や範囲外はエラー
- `lo` は候補0件の場合にエラー。Alt + O は0件なら何もしない
- キャンセル・範囲外指定時は元の候補を保持
- ファイル・ディレクトリはオブジェクト単位で取得し、空白を含む名前を保持
- カレントディレクトリ外の項目は絶対パスを使用
- テキストはスペース・タブ・改行で分割
- 入力欄への挿入時は必要に応じて引用符を付与。ワイルドカードは必要に応じて `-LiteralPath` で保護
- 出力のない通常コマンドの後は原則として候補を消去
- `-List` は表示専用。コマンドの引数取得には使用しない

</details>

<details>
<summary>外部コマンドの出力を取得できない場合</summary>

外部 CLI の直接出力は環境によって取得できない場合があります。明示的に PowerShell のパイプラインを経由させてください。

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

- 登録したプロファイル設定のみを削除し、既存の設定は維持
- `-KeepFiles`：モジュール本体を保持
- 別ホストから参照されている場合はモジュールを保持
- 旧バージョンや旧 AppData 配置は自動削除しない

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

外部 CLI、全画面アプリ、複数行プロンプトなどの出力は完全に取得できるとは限りません。

### 保存上限

| 項目 | 上限 |
|---|---:|
| 候補数 | 5,000件 |
| 元オブジェクト | 2,000件 |
| 捕捉文字列 | 約512 Ki文字 |
| コンソール画面 | 250行 |

### プライバシー

出力はセッション内のメモリにのみ保存します。ファイルへのログ保存やネットワーク送信は行いません。
秘密情報は `lo -Clear` で消去できます。実行した引数は通常の PSReadLine 履歴に残る場合があります。

### 検証

検証状況は [VALIDATION.md](./VALIDATION.md) を参照してください。
自動テストに加え、実際の端末で番号指定・Alt + O によるメニュー起動とキャンセル・Ctrl + X の標準動作・キャンセル後の再選択・親ディレクトリ・再起動時の読み込みを確認してください。

</details>
