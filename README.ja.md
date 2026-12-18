<p align="center">
  <img src="Resources/icon.png" width="128" height="128" alt="StealthSleep icon" />
</p>

<h1 align="center">StealthSleep</h1>

<p align="center">
  <strong>AI のスクショ認識・マウス／キーボード操作・自律作業を一切邪魔しない、macOS &amp; Windows 両対応の「偽装スリープ」ツール。</strong><br />
  画面は完全消灯＆（任意で）スピーカーも無音化、絶対にスリープせず、パスワードを入れるまで解除されません。
</p>

<p align="center">
  <a href="https://www.apple.com/macos/"><img src="https://img.shields.io/badge/macOS-14%2B%20(Apple%20Silicon%20%26%20Intel)-black?logo=apple" alt="macOS 14+" /></a>
  <a href="https://www.microsoft.com/windows"><img src="https://img.shields.io/badge/Windows-10%20(2004%2B)%20%2F%2011-0078D6?logo=windows&logoColor=white" alt="Windows 10/11" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="MIT License" /></a>
</p>

<p align="center">
  <a href="README.md"><strong>English (README.md)</strong></a> | 日本語
</p>

---

## AI の Computer Use を 1ミリも邪魔しない設計

Mac 上で **AI Computer Use エージェント**（Claude Computer Use、OpenClaw、Antigravity、CUA、PyAutoGUI、cliclick、各種 GUI 自動操作など）を走らせているとき、これまでは「画面をロックすると **AI の作業が止まる**」「ロックしないと **画面が点きっぱなしで眩しい・覗き見られる**」というジレンマがありました。

**StealthSleep は、AI の稼働を最優先しつつ物理的な見た目だけを完全スリープにします：**

* **スクショ認識を一切邪魔しない**：OS 上の描画や GPU は 100% 動かしたまま、**物理的な液晶バックライト LED だけ `0.0` に消灯**します。黒幕ウィンドウを被せる方式ではないため、`ScreenCaptureKit` / `screencapture` / Vision AI は常に明るく鮮明なフル解像度画面を認識できます。
* **AI のマウス・キーボード操作を一切邪魔しない**：`CGEventTap` 内でイベント発生元 PID を判別し、**AI プログラムの合成操作（`sourcePID > 0`）はそのまま 100% 通過**。人間の物理キーボード・トラックパッド・ジェスチャー・輝度ボタン（`sourcePID == 0`）だけを完全にブロックします。
* **絶対に本当のスリープ・OS 標準ロックに入らせない**：IOKit の `PreventUserIdleDisplaySleep` ＋ `PreventUserIdleSystemSleep` に加え、30秒ごとの `IOPMAssertionDeclareUserActivity`（カーネルのアイドルタイマーをリセットし続けるハートビート）＋物理の `⌃⌘Q`／ホットコーナー遮断の**三段構え**で、バッテリー駆動時や夜間の長時間稼働でも本当のスリープ・スクリーンセーバー・OS ロック画面へ移行させません。
* **通知音・警告音まで含む全スピーカー出力の完全ミュート（オプション）**：メニューバーのチェック 1 つ（または CLI `--mute`）で、通常出力だけでなくシステム警告音専用デバイス（`DefaultSystemOutputDevice`）を含む**すべての音声出力デバイス**を `CoreAudio` でミュート。AI が動画再生や通知を発生させても一切音が鳴らず、解除時に各デバイスの元のミュート状態へ自動で戻ります。
* **真っ暗なまま Mac ログインパスワードで解除**：Apple 標準の `OpenDirectory` で直接照合（パスワードの平文保存ゼロ）。日本語 IME が ON のままでも物理キーから英数字を正確に読み取ります（JIS / US 配列自動対応）。

### 比較表

| 方法 | AI のスクショ認識 | AI のマウス・キー操作 | 見た目が真っ暗 | スピーカー無音化 | のぞき見・誤操作ブロック | 絶対スリープしない |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| macOS 標準ロック (`⌃⌘Q`) | ❌（黒／ロック画面） | ❌（OS が遮断） | ✅ | ❌ | ✅ | ❌ |
| ディスプレイスリープ | ❌（停止／操作で点灯） | ⚠️（動かすと点灯） | ✅ | ❌ | ❌ | ⚠️ |
| 黒幕オーバーレイ方式 | ⚠️（スクショに写り込む恐れ） | ⚠️（クリックを吸う恐れ） | ✅ | ❌ | ⚠️ | ❌ |
| 輝度を 0 にするだけ | ✅ | ✅ | ✅ | ❌ | ❌（輝度キーで見える） | ❌ |
| **StealthSleep** | **✅ 100% 鮮明・フル解像度** | **✅ 100% そのまま通過** | **✅ 完全消灯** | **✅ オプション対応（自動復元）** | **✅ 物理入力遮断＋Mac PW解除** | **✅ IOKit で完全防止** |

### そのまま動く AI / 自動化ツール
画面キャプチャ＋標準的な合成イベント（`PID > 0`）を使うあらゆる macOS ツールに対応：
* **AI Computer Use**：Claude Computer Use、OpenClaw、Antigravity、CUA、カスタム Vision + MCP エージェント等
* **GUI 自動化**：`CGEvent`、`PyAutoGUI`、`cliclick`、AppleScript / JXA、Hammerspoon 等

---

## 対応プラットフォーム

| OS | 画面真っ暗の仕組み（スクショ 100% 無傷） | 入力分離（AI vs 人間） | 解除パスワード | スリープ防止 | スピーカー無音化 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **macOS 14+** (Apple Silicon & Intel) | ハードウェアバックライト `0.0`（`DisplayServices` / `IOKit`） | `CGEventTap`（`PID == 0` vs `> 0`） | Mac ログインパスワード（`OpenDirectory`） | IOKit 3段構え（30秒ハートビート付） | 全出力（`CoreAudio`） |
| **Windows 10 (2004+) / 11** | スクショ完全除外＋クリック透過の真っ黒カーテン（`WDA_EXCLUDEFROMCAPTURE`）を**全モニター**に展開 ＋ ラップトップ WMI 輝度 `0%` | `SetWindowsHookEx`（`INJECTED` フラグ） | 初回設定パスワード（PBKDF2-SHA256 保存） | `SetThreadExecutionState`（25秒ハートビート付） | 全アクティブ出力（Core Audio COM） |

### macOS の補足
* **◎ 完璧に動作**：MacBook Air / MacBook Pro（Apple Silicon & Intel）、iMac、Apple Studio Display / Pro Display XDR。
* **△ 一般的な外付けモニター**：サードパーティ製モニターは macOS 側からバックライトを完全消灯できない機種が多いため、内蔵ディスプレイおよび Apple 製ディスプレイが主な対象です。
* **基本は蓋を開けたまま運用（放熱面で推奨）**：AC 電源接続時に蓋を閉じても稼働させたい場合は、後述の [⚠️ オプション：蓋閉じクラムシェル稼働](#-オプション蓋閉じクラムシェル稼働ac電源時限定放熱注意) を自己責任で有効化できます。

### Windows の補足
* **ラップトップ＆マルチモニター両対応**：Windows 10 (2004+) / 11 公式の `WDA_EXCLUDEFROMCAPTURE` により、**外付けモニターを含む全画面**を真っ暗にしつつ、AI のスクショ（DXGI / WGC / BitBlt）には裏側の本来の画面がそのまま鮮明に写ります。ノート PC は WMI ＋ `\\.\LCD` IOCTL で内蔵液晶の輝度も `0%` に落とします（有機 EL パネルなら物理的にも完全消灯）。
* **再点灯（輝度ドリフト）の自動検知＆修正（v2.0.1+）**：一部のラップトップでは、`WUDFHost.exe` 等の電源ポリシーリセットによりロック中に実パネルの輝度が元に戻ってしまうことがあります。StealthSleep は電源イベント監視と定期的な `1% → 0%` 強制再同期（Nudge）によってドリフトを自動検知し（`DRIFT DETECTED → re-applied 0%`）、自動で `0%` へ叩き直します。
* **Windows での蓋閉じ運用**：Windows 標準の電源オプション「カバーを閉じたときの動作：何もしない（電源接続時）」を利用できます（ただしキーボード面からの放熱にはご注意ください。蓋を閉じると画面が切断される機種は仮想ディスプレイドライバと併用してください）。

### 実機検証済みの環境

| OS | 実機 / 環境 | 検証済みの動作 |
| :--- | :--- | :--- |
| **macOS** | MacBook Air (Apple Silicon) · macOS 26.5 | ハードウェア輝度 `0.0` 完全消灯、暗転中の `2940×1912` フル解像度 AI スクショ、物理入力ブロック中の AI 合成マウス／キー通過、IME 無視の Mac ログインパスワード解除を実機確認済み |
| **Windows** | Lenovo `21C4S0BH00` · Windows 10 | `WDA_EXCLUDEFROMCAPTURE` 黒幕＋WMI 輝度 `0%`、暗転中の AI 画面認識維持、および **`WUDFHost` 起因の輝度ドリフト（`0% → 80%`）の自動検知＆ `0%` 自動修正**を v2.0.1 実機で確認済み |

---

## インストール

### macOS（ソースからビルド）

macOS 14 以降および Xcode Command Line Tools（`xcode-select --install`）が必要です。

```bash
git clone https://github.com/amannsan/StealthSleep.git
cd StealthSleep
./build.sh
```

以下がゼロ依存のネイティブ Swift でビルド・署名・配置されます：
* アプリ本体：`~/Applications/StealthSleep.app`（`INSTALL_DIR=/Applications ./build.sh` でシステム全体へも配置可）
* CLI コマンド：`~/.local/bin/stealth-sleep`（書き込み可能なら `/opt/homebrew/bin` または `/usr/local/bin` にも自動リンク）

#### macOS 初回セットアップ（アクセシビリティ権限の許可）

1. **`~/Applications/StealthSleep.app`** を開きます（メニューバーに 🌙 アイコンが表示されます）。
2. **🌙 → 「アクセシビリティ設定を開く...」** をクリックします。
3. **システム設定 → プライバシーとセキュリティ → アクセシビリティ** で **`StealthSleep`** を **ON** にします（一覧になければ `＋` または Finder から `StealthSleep.app` をドラッグ＆ドロップで追加）。
4. 必要であれば一度 `StealthSleep` を終了して Finder から起動し直し、メニューバーに **`アクセシビリティ権限: 許可済み ✓`** と表示されれば準備完了です（`stealth-sleep doctor` でも確認できます）。

> **安全設計**：アクセシビリティ権限が許可され、入力イベントタップが正常に有効化できたことを確認するまで、**絶対に画面を暗くしません**。

### Windows 10 (2004+) / Windows 11

#### 方法 A：ビルド済み `.exe` をダウンロード（環境構築不要）
1. **[GitHub Releases](https://github.com/amannsan/StealthSleep/releases)** から `StealthSleep-v*-windows-x64.zip` をダウンロードして解凍します。
2. **`StealthSleep.exe`** を起動します（タスクトレイに常駐アイコンが出ます）。
3. トレイアイコンを右クリック → **「解除パスワードを設定...」** で好きなパスワードを設定します（CLI の `stealth-sleep.exe set-password` でも可）。
4. **`Ctrl+Alt+L`**（変更可）または **「偽装スリープ開始」** で開始！真っ暗なまま設定したパスワード＋`Enter` で解除できます。

#### 方法 B：ソースからビルド（.NET 8 SDK）
```powershell
git clone https://github.com/amannsan/StealthSleep.git
cd StealthSleep
.\windows\build.ps1
# 出力先: windows\dist\win-x64\StealthSleep.exe / stealth-sleep.exe
```

> **Windows 版の安全設計**：
> * 解除パスワード未設定のままや、`WDA_EXCLUDEFROMCAPTURE` 非対応 OS・フック失敗時は**絶対に画面を暗くしません**。
> * `Ctrl + Alt + Del` は Windows の仕様上ブロックされないため、いざというときの物理非常口としても機能します（SSH からの `stealth-sleep.exe unlock` にも対応）。

---

## 使い方

### メニューバーアプリ
* **偽装スリープ開始**：**🌙 → 「偽装スリープ開始」**、またはグローバルショートカット（初期値：**`⌃⌥L`**）。
* **全スピーカーをミュート（オプション）**：**🌙 → 「偽装スリープ中は全スピーカーをミュート」** を ON にすると、通知音専用出力を含む全スピーカーを無音化し、解除時に元のミュート状態へ自動で戻ります。
* **⚠️ 蓋閉じ稼働を許可（AC電源時限定・放熱注意）** *(上級オプション)*：放熱警告を確認した上で、AC 電源接続中に蓋を閉じても AI の画面認識＆操作を継続できるモードを有効化します（詳細は下記参照）。
* **ショートカットの自由変更**：**🌙 → 「ショートカット設定...」** から好きなキー組み合わせを押すだけで変更・無効化できます。
* **ログイン時に自動起動**：**🌙 → 「ログイン時に自動起動」** を ON にすると Mac 起動時に自動常駐します。

### 解除方法
* 画面が真っ暗なまま、**Mac のログインパスワードを入力して `Enter`** を押すだけ。
  * `Esc`：入力途中の文字をリセット / `Delete`：1文字削除
  * 日本語入力モード（あ）のままでも英数字として読み取ります。

### CLI コマンド

```bash
stealth-sleep lock                        # パスワード保護つきの偽装スリープを開始
stealth-sleep lock --mute                 # 全スピーカー（通知音含む）をミュートして開始
stealth-sleep lock --no-mute              # スピーカーはミュートせずに開始
stealth-sleep lock --clamshell            # ⚠️ 蓋閉じ稼働モードで開始（AC電源時限定・要セットアップ）
stealth-sleep lock --timeout 30           # 30秒後に自動復帰するタイマー付きで開始
stealth-sleep dark [--mute] [--clamshell] # アクセシビリティ不要のライト暗転（解除: ⌃⌥U）
stealth-sleep unlock                      # 即座に解除＆輝度・音声・スリープ設定を復元（SSH対応）
stealth-sleep status                      # 状態・モード・輝度・ミュート・クラムシェル状態を JSON 出力
stealth-sleep doctor                      # 輝度API・CoreAudioミュート・仮想画面・権限を一発診断
stealth-sleep reassert                    # (Windows) ロック中のまま黒幕＋輝度 0% を即座に強制再同期
stealth-sleep logs [行数]                 # (Windows) 診断ログ（電源イベント・輝度ドリフト修正履歴）を表示
stealth-sleep clamshell-setup             # ⚠️ (macOS) 蓋閉じ稼働用の初回最小権限セットアップ
stealth-sleep clamshell-remove            # (macOS) 蓋閉じ稼働用 sudoers を削除し disablesleep 0 を保証
stealth-sleep start                       # メニューバーアプリを起動
stealth-sleep quit                        # 安全に解除してアプリを終了
```

---

## ⚠️ オプション：蓋閉じクラムシェル稼働（AC電源時限定・放熱注意）

> **⚠️ 放熱に関する注意（自己責任の上級オプション）：**
> MacBook（特に**ファンレスの MacBook Air**）は**キーボード面からも放熱**しています。蓋を閉じたまま高負荷な AI 処理やブラウザ処理を長時間続けると、熱がこもって本体が高温になり、サーマルスロットリング（性能低下）やバッテリー劣化の原因になる場合があります。長時間の高負荷作業では、標準の「蓋を開けたまま輝度 0」モードの方が冷却面で安全です。

上記の放熱リスクを理解した上で、**AC 電源接続中のみ MacBook の蓋を閉じても AI のスクショ＆ Computer Use を止めたくない場合**に使える上級オプションです。

### 仕組みと安全装置
1. **仮想ディスプレイ（`CGVirtualDisplay`）で画面消滅を回避**：通常、蓋を閉じると内蔵ディスプレイが切断され画面が 0 枚になりスクショも座標も止まります。本モードでは裏に内蔵画面とミラーリングした仮想ディスプレイを生成するため、蓋を閉じても AI の画面認識・クリック・文字入力が途切れず動き続けます。また、蓋を開け直した瞬間も `CGDisplayRegisterReconfigurationCallback` で内蔵画面を即座に輝度 `0` に抑え込みます。
2. **多重の安全装置**：
   * **AC 電源接続時のみ有効**：バッテリー駆動時は起動を拒否（メニュー設定 ON 時は安全のため通常の蓋オープン動作へ自動フォールバック）。
   * **Power Protect（ケーブル抜け即復帰）**：稼働中に AC 電源ケーブルが抜かれた瞬間に自動で `pmset -a disablesleep 0` へ戻し仮想ディスプレイを破棄します（カバン内での熱暴走を防止）。
   * **クラッシュ時自動復元**：万が一アプリ本体が `kill -9` 等で強制終了しても、約 2 秒以内に自動で `disablesleep 0` へ戻します。
   * **最小権限 sudoers**：`clamshell-setup` は `visudo` 検証のうえ `/etc/sudoers.d/stealth-sleep` に `/usr/bin/pmset -a disablesleep 1` と `0` の **2コマンドだけ**を許可します。

### セットアップと削除
```bash
# 初回のみ（放熱警告の確認あり）
stealth-sleep clamshell-setup

# いつでも設定削除＆disablesleep 0 に完全復元
stealth-sleep clamshell-remove
```

---

## 安全装置（フェイルセーフ）

* **起動前ガード**：入力ガードの有効化に失敗した場合、画面は一切暗くしません。
* **終了時の完全復元**：解除・終了・`SIGINT` / `SIGTERM` 受信時に、画面輝度・自動輝度調整・キーボードバックライト・スピーカーのミュート状態・スリープ設定をすべて元の状態へ戻します。
* **緊急解除コマンド**：万が一のときも、SSH や別ターミナルから `stealth-sleep unlock` を実行すれば即解除できます（IPC 用 Unix ソケット `/tmp/stealth-sleep-<uid>.sock` は本人専用 `0600` 保護）。
* **非永続設計**：輝度 `0.0` は一時的な状態だけなので、最悪電源ボタン長押しで再起動すれば 100% 通常の Mac に戻ります。

---

## セキュリティモデルと注意点

* **想定用途**：自宅やオフィスで AI エージェントを稼働させている間の**のぞき見防止・画面の眩しさ／音漏れ防止・誤操作防止**向けです。
* **OS 標準ロック／FileVault の代替ではありません**：AI の GUI 操作を止めないため OS セッション自体はログイン状態のままです。悪意ある物理攻撃者がいる公共環境などでは macOS 標準ロックや VM 隔離をご使用ください。
* **Secure Event Input 時の制約**：AI が macOS のパスワード欄などにフォーカスを当てたまま停止した場合、OS 仕様により一時的にイベントタップへキーが届かなくなります。その場合は SSH から `stealth-sleep unlock` を実行するか再起動で復帰できます。
* **再ビルド時の注意**：`./build.sh` はアドホック署名を使用しているため、再ビルドするとバイナリハッシュが変わります。「アクセシビリティ」の `StealthSleep` スイッチを一度 OFF → ON（または入れ直し）してください。

---

## アンインストール

```bash
./uninstall.sh
```

## ライセンス

[MIT License](LICENSE)
