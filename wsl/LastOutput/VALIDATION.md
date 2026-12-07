# LastOutput 0.2.4 — 検証記録

## 1. 結果

2026-12-07、Linux コンテナ（GNU Bash 5.2.37、Python 3.13.5）で一時 HOME と実際の PTY を使用。

```bash
bash ./tests/run-tests.sh
```

```text
Ran 24 tests in 117.806s
OK (skipped=1)
```

**既存 12 件成功、追加 11 件成功、追加の実ログインプロファイル検証 1 件スキップ。**
Bash の構文検査と Python のコンパイル検査も成功。Windows 版は修正対象外。

## 2. 既存機能の回帰テスト

| 検証項目 | 結果 |
|---|---|
| ANSI 色、改行、日本語、非対応制御文字の解析 | PASS |
| PTY 出力境界、候補保持・消去、出力上限 | PASS |
| ファイル名・絶対パス、隠しファイルの除外 | PASS |
| 既存 Alt+O バインド保持 | PASS |
| インストール、自動起動、再実行、アンインストール | PASS |
| 終了ステータス、Ctrl+C、対話入力 | PASS |
| ネイティブ ls、番号指定、Alt+O、選択・キャンセル | PASS |
| コマンド置換、空白付きパス、親ディレクトリ | PASS |
| `ls ../`、別ディレクトリの絶対パス補正、曖昧な一覧の拒否 | PASS |
| `lo cd`（1件・複数・0件、キャンセル、親ディレクトリ） | PASS |
| 未管理のインストール先との競合 | PASS |
| `lo 1 cd`、複数指定、`-Pick`、`-All`、特殊文字、エラー | PASS |

## 3. 起動関連の追加テスト

| テスト | 検証内容 | 結果 |
|---|---|---|
| `test_system_python_and_normal_exit` | システム Python、正常終了コード 125 の伝播、再起動なし | PASS |
| `test_late_path_user_python` | 初期 PATH に Python がなく、任意のユーザー領域の記録済み Python を使用。rc 後半の PATH 設定・本文1回実行・出力取得 | PASS |
| `test_shim_fallback_and_multiple_python` | 初期化が必要な shim を模擬し、実体パスへフォールバック。PATH の先頭に使用不能な Python があっても後続を選択 | PASS |
| `test_unavailable_unsupported_and_broken_python` | Python 不在、バージョン検査失敗（模擬）、壊れたリンク、実行権限なし、不正 shebang で通常 Bash を維持 | PASS |
| `test_late_path_after_invalid_record_falls_back` | 記録済み Python が消失し後半 PATH だけに新 Python がある場合、通常 Bash を維持し手動起動可能 | PASS |
| `test_startup_failure_fallback` | ランチャー・本体・統合ファイルの消失、本体・統合ファイルの構文エラー、準備完了前の exit 0、準備通知なし、PTY 失敗（注入）、長い UNIX ソケットパスによる bind 失敗 | PASS |
| `test_bootstrap_timeout_and_runtime_failure` | Python 本体の初期化停止、中継の例外（注入）後に通常 Bash に復帰 | PASS |
| `test_disabled_noninteractive_and_recursion` | 無効化、非対話シェル、管理ブロック再読込時の再帰防止 | PASS |
| `test_legacy_migration_idempotence_and_uninstall` | v0.2.3 形式のリンク・管理ブロックを更新、独自設定・バックアップ維持、再実行、削除 | PASS |
| `test_existing_lo_is_not_overwritten` | ユーザー定義 lo がある場合は自動起動せず通常 Bash で維持 | PASS |
| `test_login_flow_isolated_profile` | 実際の Bash のログインモードと隔離プロファイルを使用。ログイン設定の後半、未 export 変数、rc 本文1回、出力取得、exit 7 | PASS（プロファイル読み込みは模擬） |
| `test_real_login_shell` | 実システムの `/etc/profile` を経由するログイン起動 | SKIP |

### 検証方法の補足

- Python 不在のケースは、初期 PATH と記録ファイルを隔離して再現した。コンテナのシステム Python 自体を削除してはいない。
- 旧バージョン Python は実際の旧インタープリターではなく、バージョン検査が失敗する実行ファイルで模擬した。shim も管理ツールそのものではなく模擬実行ファイルを使用した。
- PTY の失敗、中継の例外、初期化タイムアウトは一時 HOME にインストールしたコピーへの故障注入。タイムアウト検証は待機時間を短縮して実行した。
- コンテナの `/etc/profile` が HOME を強制変更するため、実際のログインプロファイルを使うテストはスキップした。通常のテストでは `--noprofile --login` と隔離した `.bash_profile` の読み込みを利用してログイン分岐を検証した。
- Python 3.13 の `pty.fork()` で DeprecationWarning が表示された。失敗はなかった。テストの子プロセスでは、起動元から継承される SIGINT/SIGQUIT の無視設定を標準へ戻している。

実際の `/etc/profile` が隔離 HOME を保持する環境でのみ、以下の追加テストを有効にできる。

```bash
LASTOUTPUT_TEST_REAL_LOGIN=1 bash ./tests/run-tests.sh StartupTests.test_real_login_shell
```

## 4. 設計上の判断

- `.bashrc` の末尾移動は採用しない。親の rc 本文を先に実行すると、独立した PTY 内の子 Bash でも設定を読み直す必要が生じるため。管理ブロックを先頭に置き、Python の解決を rc 初期化順から分離した。
- インストール時のパス固定だけでは更新・削除に弱い。起動時の PATH を優先し、記録した起動パス、`sys.executable`、実体パス、ユーザー bin をフォールバックにする。候補ごとに実行・バージョン・標準ライブラリを検査する。
- Python 候補の検査には coreutils の `timeout` を使う（候補ごとに5秒、強制終了猶予1秒）。自動起動する Python 本体は30秒の起動アラームを設定し、PTY 内での準備通知は20秒を上限とする。準備完了後はアラームを解除する。
- 元の Bash はランチャーを通常の子プロセスとして実行し、専用の一時ファイルで「準備完了後、正常にセッションを終了した」という通知を受け取った場合だけ終了する。終了コードだけで正常・失敗を判定しない。
- Python ランチャーや中継のエラー時は通常 Bash を継続する。可能な場合は端末の設定も復元する。これは想定される故障に対する設計であり、任意の破損・OS 障害・強制終了・全てのハングからの復旧を保証するものではない。
- ログイン時は子もログインシェルとする。`.profile` 等が `.bashrc` を読む前の処理は親子で重複する可能性がある。初期化途中で失敗した場合にも設定が再実行され得る。`.profile` は編集せず、特殊な設定には手動起動を推奨する。
- Python を変更して記録パスが無効になり、新しい Python が初期化後にしか利用できない場合は自動で再試行しない。通常 Bash を継続し、手動起動または再インストールで記録を更新する。

## 5. 未検証・残課題

- Ubuntu 26.04.1 / Debian 13.7 の実 WSL 2 環境、apt / uv / mise / pyenv の実際のインストール・バージョン切替。実 WSL のテストを実施済みとはしない。
- 実際のログインプロファイル、複雑なプロンプトやログイン設定、SSH、Windows Terminal / VS Code の高度な端末統合、ジョブ制御や全画面アプリとの全組合せ。
- 一般テキストの取得は端末上の表示単位で、任意の構造化データ・空白付きパスを復元するものではない。複雑な一覧には `lo -Files` を使用する。
- 全 Python を削除した環境での通常 Bash 起動は検証したが、公式アンインストーラーには引き続き有効な Python が必要。復旧手順は README を参照。
- Windows 版 v0.2.8 は変更しておらず、実行テスト対象外。
