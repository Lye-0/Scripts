# LastOutput 0.2.6

直前のコマンドの出力を次のコマンドの引数として再利用する PowerShell 7 用ツールです。番号指定と Ctrl+X の選択メニューを実装した、Windows 向けの入力フック・選択機能修正版です。

**重要：この版は配布ファイルを作成・レビューした段階であり、PowerShell 実行環境での検証は未実施です。先に下記のテストを実行してください。外部コマンドの直接コンソール出力はベストエフォートで、すべてのコマンドを完全に捕捉できる保証はありません。**

## 対象環境

- Windows 10/11、PowerShell 7.2 以降（`pwsh`）。Windows PowerShell 5.1 (`powershell.exe`) は対象外。
- PSReadLine が利用できる ConsoleHost、編集モード Windows。
- Windows Terminal または VS Code の統合ターミナル（実際に `pwsh` を実行するもの）。複数候補メニューには VT/ANSI の代替画面バッファが必要です。
- 管理者権限・追加パッケージ・ネットワークは不要。
- Vim 本体は不要。メニュー内部だけ HJKL が使えます。PSReadLine の Vi/Emacs 編集モード自体は Ctrl+X の既存機能との競合を避けるため現版では対象外です。

## 構成

- `src/LastOutput/` — 配布するモジュール。マニフェスト、ローダー、内部処理を含む。
- `scripts/` — インストール・アンインストール・プロファイル管理。
- `tests/` — 自動テスト（開発用）。

Windows 版のみ。WSL 内の Linux 版 pwsh は別実装予定。開発リポジトリはインストール先と分離します。

## 1. 導入前テスト

ZIP を展開して、そのフォルダーを pwsh で開きます。ダウンロードしたスクリプトの内容を確認してください。Windows によりブロックされている場合は、信頼できることを確認した上で展開した配布フォルダー内のスクリプトだけを解除します。

```powershell
Get-ChildItem -Recurse -File | Where-Object Extension -in '.ps1','.psm1','.psd1' | Unblock-File
pwsh -NoProfile -File ./tests/Run-Tests.ps1
```

テストが失敗した場合は、インストールせずエラーを確認してください。`-NoProfile` は既存プロファイルの影響を受けない検証用です。組織の実行ポリシーは変更しません。

## 2. インストール

同じフォルダーから実行します。

```powershell
./scripts/Install.ps1
```

- モジュール本体だけを `$PROFILE.CurrentUserAllHosts` の親ディレクトリにある `Modules/LastOutput/0.2.6` にコピーします（通常は `Documents/PowerShell/Modules/LastOutput/0.2.6`）。
- 現在のホスト用のユーザープロファイル (`$PROFILE.CurrentUserCurrentHost`) の末尾に、管理対象の読み込みブロックを追加します。
- 既存プロファイルがあれば変更前のコピーを隣に作成します。再実行してもブロックは重複しません。
- すべてのユーザーホスト用プロファイルへの登録が必要な場合のみ `./scripts/Install.ps1 -AllHosts` を使用してください。別のホスト固有プロファイルから上書きされる可能性があります。

**新しい pwsh ターミナルを開いてください。** プロファイル全体を再実行する必要はありません。

```powershell
Get-Command lo
Get-PSReadLineKeyHandler -Chord Ctrl+x
```

`lo` が `last` のエイリアス、Ctrl+X が `LastOutput` と表示されることを確認します。現在のセッションに存在する別の `last` / `lo`（PATH 上の外部コマンドを含む）、既存の `Out-Default` / `PSConsoleHostReadLine` の上書き、Ctrl+X のカスタム割り当てが存在するときは警告を出して有効化しません。非対話起動には原則読み込まれません。競合検査は Get-Command のワイルドカード検索に統一し、完全一致は検索結果に対して判定する設計です。未読み込みのモジュールを自動インポートしないことを回帰テストで確認してください。未読み込みの他モジュールとの将来的な名前競合は検出対象外です。

### 0.2.0 / 0.2.1 / 0.2.2 から更新する場合

新しいソースで上記のテストを行い、同じホストで `./scripts/Install.ps1` を再実行してください（以前 `-AllHosts` を使用した場合は今回も同じ指定）。管理ブロックが 0.2.6 のローダーを指すよう更新されます。開いている pwsh はすべて閉じ、新しいセッションで確認します。

```powershell
Get-Module LastOutput | Select-Object Name, Version, Path
Get-PSReadLineKeyHandler -Chord Ctrl+x
ls
lo -List
```

既にインストール済みの旧版はバージョン別ディレクトリに保持します。0.2.6 のアンインストーラーは旧版のファイルを削除しません。旧版を削除する場合は、他のホスト用プロファイルから参照されていないことを確認してから、旧バージョンのディレクトリだけを削除してください。

## 3. 使い方

### A. 番号指定

```powershell
ls
lo -List
cd (lo 2)
```

`ls` の候補が `README.md`, `experiments`, `pyproject.toml`, `uv.lock` の順であれば、2番目は `experiments` です。実際の番号は `lo -List` の一覧を確認してください。

| コマンド | 動作 |
|---|---|
| `last` / `lo` | 1件ならその値、複数なら選択メニュー、0件ならエラー |
| `lo -List` | 番号付き一覧を表示 |
| `lo 2` | 2番目の候補 |
| `lo -1` | 最後の候補 |
| `lo -2` | 最後から2番目 |
| `lo 1,3` | 複数の候補 |
| `lo (1..3)` | 範囲 |
| `lo -All` | 全候補 |
| `lo -Raw` | 捕捉した元オブジェクト、または画面から取得した行 |
| `lo -Clear` | 保存データを消去 |
| `lo -Status` | 件数・取得元・上限到達情報 |

番号は1始まり。0や範囲外はエラーとなり、複数指定で一部の番号が不正な場合は候補を返しません。`lo` を単独で実行しても候補を上書きしません。`lo -Clear` は例外として消去します。

### B. 選択メニュー

`ls` を実行した後に `cd ` と入力して、Ctrl+X を押します。

- 選択中の文字列があれば、通常の切り取りを優先します。
- 0件：何もしません。
- 1件：カーソル位置に候補を直接挿入します。
- 2件以上：横並び・ページ切り替え付きのメニューを表示します。

| 操作 | キー |
|---|---|
| 左 / 下 / 上 / 右 | 矢印キー または H / J / K / L |
| 次 / 前 | Tab / Shift+Tab |
| 番号指定 | 数字キー（例: 1, 2 で12番） |
| 番号の修正 | Backspace |
| 確定 | Enter |
| キャンセル | Esc / Ctrl+X |

数字の入力後、Enter で確定します。範囲外の番号は確定しません。移動キーを押すと数字入力をリセットします。通常入力時の HJKL・Tab・矢印キーの割り当ては変更しません。

メニューは既存のプロンプトやスクロールバックを壊しにくいように、VT の代替画面バッファ上で描画します。確定・キャンセルで元の画面に戻ります。長い候補の表示は省略されることがありますが、挿入する値は元の値です。

**Ctrl+X で開いた場合、1回目の Enter は候補の確定のみです。元のコマンドを実行するには、入力内容を確認して改めて Enter を押してください。**

### C. 番号を省略して選択

```powershell
ls
cd (last)
```

候補1件なら値を直接返し、複数件なら選択メニューを開きます。この場合は既にコマンドを実行しているため、メニューの Enter で選んだ値を外側のコマンドに渡します。候補が0件、Esc/Ctrl+Xでキャンセル、端末がメニュー非対応の場合は例外を発生させます。空の値を返して `cd` がホームへ移動することを防ぐ設計です。0.2.6 以降は選択のキャンセル・メニュー利用不可・範囲外の番号によるエラーの際、元の候補と元の出力・取得元を保持します。エラーメッセージ自体は次の候補になりません。一覧表示は `last -List` / `lo -List` に変更しました。`-List` は表示専用なので引数の取得には使わないでください。

起動時は入力フックをグローバルスコープへ明示登録します。内部実装は `Invoke-LOHostReadLine` とし、PSReadLine 標準の `PSConsoleHostReadLine` と名前を分離します。モジュール初期化時に保持した ScriptBlock を検証してから、グローバルの `PSConsoleHostReadLine` に設定します。`Remove-Module LastOutput` 時は自分のフック・Ctrl+X が残っている場合に限り元の状態を復元する設計です。端末を開き直す方法が確実です。

## 4. 対応範囲とデータの扱い

### 取得の仕組み

- PowerShell のトップレベルの対話出力を `Out-Default` のプロキシから捕捉し、標準のフォーマッターにそのまま渡します。
- PSReadLine の入力受付の境界で、前回出力を確定します。現在のコマンドの処理中も、前回の候補を `(lo 2)` のように参照できます。
- Windows の `RawUI.GetBufferContents()` が利用できる場合、直接コンソールに書かれた出力を読み取るフォールバックを試みます。画面から取得する際は、単一行プロンプト・通常の改行出力を想定しています。
- 外部 CLI の直接出力や、複数行プロンプト、スクロール、全画面アプリなどでは、画面取得に失敗したり、プロンプトが混入したりすることがあります。Windows Terminal / ConPTY でも利用可否は環境依存です。
- ネイティブコマンドを自動でパイプに書き換えたり、再実行したりしません。端末を直接利用するCLIの挙動を勝手に変えない方針です。

`git branch` などの直接出力が取得できなかった場合は、明示的に PowerShell の成功出力パイプラインへ渡します。

```powershell
git branch --format='%(refname:short)' | Write-Output
lo -List
# または
git status --short | Write-Output
```

`Write-Output` へのパイプは外部コマンドの標準出力をテキストとして受け取ります。TTY 判定・色・バッファリングなどが通常の直接実行と異なる場合があるため、対話型CLIには付けないでください。

### 分割と引用符

- 普通のテキスト：スペース・タブ・改行で分割。重複も出力順のまま保持。
- `FileInfo` / `DirectoryInfo`：ファイル単位で扱うため空白を含む名前を壊しません。別ディレクトリのファイルを列挙した場合は絶対パスを返す設計です。
- その他の複雑なオブジェクト：画面取得を優先し、できない場合は文字列表現を分割。`Format-*` の内部指示は直接候補化しません。
- 挿入時：必要に応じて PowerShell の単一引用符を付けます。`My Project` やアポストロフィ、`$()` を含む文字列を考慮します。引用符や単語の途中など、安全に挿入できない位置では挿入せず通知音を出します。
- 引用符は PowerShell の構文エスケープです。`-Path` のワイルドカードや CLI 独自のオプション解釈までは無効化しません。必要なら `Set-Location -LiteralPath (lo 2)` や CLI の `--` を使用してください。
- 出力のない通常コマンドの後は以前の候補を消去します。画面取得が不正確な場合は例外があります。空入力は保持します。

### 上限・プライバシー

保存先はプロセス内のメモリのみです。出力ログをファイルに保存したり、ネットワーク送信したりしません。候補は最大5,000件、元オブジェクト2,000件、捕捉文字列合計約512Ki文字、画面250行まで。オブジェクト自身のサイズには厳密な上限がありません。秘密情報が表示された後は `lo -Clear` またはセッション終了で消去してください。候補を入力欄に挿入し実行した場合、通常のPSReadLine履歴に残る可能性があります。

## 5. 実際のターミナルで確認する項目

安全な一時フォルダーを作って確認する例です。

```powershell
$demo = Join-Path ([IO.Path]::GetTempPath()) ('lo-demo-' + [guid]::NewGuid())
New-Item -ItemType Directory -Path $demo | Out-Null
Set-Location -LiteralPath $demo
New-Item -ItemType Directory -Path 'experiments','My Project' | Out-Null
New-Item -ItemType File -Path 'README.md','uv.lock' | Out-Null
ls
lo -List
```

1. `lo -List` の候補に4件があり、`My Project` が1件であること。`lo -Status` が `pipeline` を示すこと。
2. `cd ` と入力して Ctrl+X、数字またはHJKLで `experiments` を選択し、Enterで挿入、もう一度Enterで移動。
3. `cd ..` で戻り、`ls` を再実行。`My Project` の候補を選び、引用符付きで挿入されること。
4. `Write-Output 'alpha beta'` の後に `lo -List` で2候補。`Write-Output 'single'` の後に Ctrl+X で即時挿入（実行せず Esc などで入力を消去）。
5. `cmd.exe /c echo alpha beta` の後に `lo -Status` / `lo -List` で直接出力を確認。取得できなければ `cmd.exe /c echo alpha beta | Write-Output` で再確認。
6. テキストを Shift+矢印で選択して Ctrl+X、切り取りされること。Ctrl+X メニュー内で数字、Backspace、Esc、Tab、方向キー、HJKLを確認。
7. 通常のTab補完と、`cmd.exe /c exit 7` の直後の `$LASTEXITCODE` を確認。
8. `ls` → `cd (last)` → Esc でカレントディレクトリが変わらないこと、`ls` を再実行せず `cd (last)` を2回以上キャンセルし、`last -List` で元の候補が残ること、再度 `cd (last)` で選んだフォルダーへ移動することを確認。`last -Clear` → `cd (last)` でも移動しないことを確認。
9. 長い出力、改行、端末サイズ変更、既存のプロンプトとの共存を確認。問題があればアンインストールしてください。

テスト後、必要であれば一時フォルダーを削除してください（変数 `$demo` が上記の専用フォルダーであることを確認してから）。

```powershell
Set-Location $HOME
Remove-Item -LiteralPath $demo -Recurse -Force
```

## 6. アンインストール

インストールしたホストの pwsh で、開発リポジトリの `pwsh/LastOutput` から実行します。

```powershell
./scripts/Uninstall.ps1
```

登録したプロファイルの管理ブロックのみを削除し、元の内容を維持します。削除前にバックアップします。別ホストのプロファイルに管理ブロックが残っている場合はモジュールを保持します。`-KeepFiles` で明示的に保持することもできます。旧版の AppData のファイルは自動移行・削除しません。現在開いているセッションには既に読み込まれた機能が残るため、新しいターミナルを開き直してください。

## 7. 未検証事項

PowerShell の内部出力と PSReadLine の拡張点を利用するため、モジュールのバージョンやホストによって挙動が変わる可能性があります。とくに直接出力、エラー/警告/進捗、対話型CLI、プロンプトでの `$?`、コンソール描画、プロファイル共存は実機確認が必要です。別の `Out-Default` や `PSConsoleHostReadLine` を使っている場合は自動で上書きしません。

参考: [Out-Default](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/out-default), [PSReadLine functions](https://learn.microsoft.com/powershell/module/psreadline/about/about_psreadline_functions), [PowerShell NativeCommandProcessor](https://github.com/PowerShell/PowerShell/blob/master/src/System.Management.Automation/engine/NativeCommandProcessor.cs)


### 0.2.5 起動フックの確認

新しい pwsh で次を実行し、`True` と表示されることを確認してください。

```powershell
Get-Module LastOutput
(Get-Command PSConsoleHostReadLine).ScriptBlock.ToString() -match 'Complete-LOCapture'
```

その後 `ls` → `last -List`、`ls` → `cd (last 1)`、`ls` → Ctrl+X、`ls` → `cd (last)` と Esc の順に確認してください。v0.2.3 の手動修正を行ったセッションは閉じ、再起動してください。


### 0.2.5 の起動時エラー対策

0.2.4 のローダー44行目で `InvokeMethodOnNull` が発生する問題に対応し、登録直後の確認に `Get-Command` を使用します。テスト成功後に再インストールし、再起動後の `Get-Module LastOutput` と `ls` → `last -List` を確認してください。警告が残る場合は `$Error[0] | Format-List * -Force` の結果を確認してください。
