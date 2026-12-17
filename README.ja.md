# StealthSleep

**AI のスクショ認識・マウス／キーボード操作・自律作業を一切邪魔しない、macOS 向け「偽装スリープ」ツール。画面は完全消灯＆（任意で）スピーカーも無音化、絶対にスリープせず、あなたの Mac ログインパスワードを入れるまで解除されません。**

[![macOS](https://img.shields.io/badge/macOS-14%2B%20(Apple%20Silicon%20%26%20Intel)-black?logo=apple)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-Native%20Zero--Dep-F05138?logo=swift&logoColor=white)](https://swift.org/)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

**[English (README.md)](README.md)** | 日本語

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

## 対応する Mac

* **◎ 完璧に動作（ハードウェア完全消灯＋スクショ 100% 無傷）**
  * **MacBook Air / MacBook Pro**（Apple Silicon は `DisplayServices`、Intel Mac は `IOKit` フォールバック対応）
  * **iMac**（内蔵ディスプレイ）
  * **Apple Studio Display / Pro Display XDR**
* **△ 一般的な外付けモニター**
  * サードパーティ製 HDMI / DisplayPort / USB-C モニターは macOS 側からバックライトを完全消灯できない機種が多いため、本ツールは MacBook / iMac の内蔵ディスプレイおよび Apple 製ディスプレイを主な対象としています。
* **蓋は開けたまま運用**
  * MacBook の蓋を閉じるとハードウェア仕様でスリープに入るため、開けたまま使ってください。液晶もキーボードも完全消灯するため、見た目は電源 OFF と区別がつきません。

---

## インストール

macOS 14 以降および Xcode Command Line Tools（`xcode-select --install`）が必要です。

```bash
git clone https://github.com/amannsan/StealthSleep.git
cd StealthSleep
./build.sh
```

以下がゼロ依存のネイティブ Swift でビルド・署名・配置されます：
* アプリ本体：`~/Applications/StealthSleep.app`（`INSTALL_DIR=/Applications ./build.sh` でシステム全体へも配置可）
* CLI コマンド：`~/.local/bin/stealth-sleep`（書き込み可能なら `/opt/homebrew/bin` または `/usr/local/bin` にも自動リンク）

### 初回セットアップ（アクセシビリティ権限の許可）

1. **`~/Applications/StealthSleep.app`** を開きます（メニューバーに 🌙 アイコンが表示されます）。
2. **🌙 → 「アクセシビリティ設定を開く...」** をクリックします。
3. **システム設定 → プライバシーとセキュリティ → アクセシビリティ** で **`StealthSleep`** を **ON** にします（一覧になければ `＋` または Finder から `StealthSleep.app` をドラッグ＆ドロップで追加）。
4. 必要であれば一度 `StealthSleep` を終了して Finder から起動し直し、メニューバーに **`アクセシビリティ権限: 許可済み ✓`** と表示されれば準備完了です（`stealth-sleep doctor` でも確認できます）。

> **安全設計**：アクセシビリティ権限が許可され、入力イベントタップが正常に有効化できたことを確認するまで、**絶対に画面を暗くしません**。

---

## 使い方

### メニューバーアプリ
* **偽装スリープ開始**：**🌙 → 「偽装スリープ開始」**、またはグローバルショートカット（初期値：**`⌃⌥L`**）。
* **スピーカーをミュート（オプション）**：**🌙 → 「偽装スリープ中はスピーカーをミュート」** を ON にすると、ロック中は完全無音になり、解除時に元のミュート状態へ自動で戻ります。
* **ショートカットの自由変更**：**🌙 → 「ショートカット設定...」** から好きなキー組み合わせを押すだけで変更・無効化できます。
* **ログイン時に自動起動**：**🌙 → 「ログイン時に自動起動」** を ON にすると Mac 起動時に自動常駐します。

### 解除方法
* 画面が真っ暗なまま、**Mac のログインパスワードを入力して `Enter`** を押すだけ。
  * `Esc`：入力途中の文字をリセット / `Delete`：1文字削除
  * 日本語入力モード（あ）のままでも英数字として読み取ります。

### CLI コマンド

```bash
stealth-sleep lock                        # パスワード保護つきの偽装スリープを開始
stealth-sleep lock --mute                 # スピーカーもミュートして偽装スリープを開始
stealth-sleep lock --no-mute              # スピーカーはミュートせずに開始
stealth-sleep lock --timeout 30           # 30秒後に自動復帰するタイマー付きで開始
stealth-sleep dark [--mute]               # アクセシビリティ不要のライト暗転（解除: ⌃⌥U または unlock）
stealth-sleep unlock                      # 即座に解除＆輝度・音声を復元（SSH 緊急解除対応）
stealth-sleep status                      # 状態・モード・輝度・ミュート・権限を JSON で出力
stealth-sleep doctor                      # 輝度API・CoreAudioミュート・権限を一発診断
stealth-sleep start                       # メニューバーアプリを起動
stealth-sleep quit                        # 安全に解除してアプリを終了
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
