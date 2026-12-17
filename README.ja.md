# StealthSleep

**macOS 向け「偽装スリープ」— 画面を真っ暗＆パスワード解除ガードしつつ、AI の Computer Use・画面認識・スリープ防止を 100% 維持する常駐アプリ＆CLI。**

[![macOS](https://img.shields.io/badge/macOS-14%2B%20(Apple%20Silicon%20%26%20Intel)-black?logo=apple)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-Native%20Zero--Dep-F05138?logo=swift&logoColor=white)](https://swift.org/)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

**[English (README.md)](README.md)** | 日本語

---

## なぜ作ったのか？

Mac 上で自律型の **AI Computer Use エージェント**（Claude Computer Use、CUA、OpenClaw、各種 GUI 自動操作など）を走らせているとき、従来の方法にはジレンマがありました：

| 方法 | 画面が真っ暗 | AI のスクショ認識 | AI のマウス・キー操作 | のぞき見・誤操作ブロック | スリープしない |
| :--- | :---: | :---: | :---: | :---: | :---: |
| macOS 標準ロック (`⌃⌘Q`) | ✅ | ❌（黒画面／ロック画面になる） | ❌（OS に遮断される） | ✅ | ❌ |
| ディスプレイスリープ (`pmset displaysleepnow`) | ✅ | ❌（描画停止／入力で点灯） | ⚠️（動かすと画面が点く） | ❌ | ⚠️ |
| 輝度を 0 にするだけ | ✅ | ✅ | ✅ | ❌（輝度キーを押すとすぐ見える） | ❌ |
| **StealthSleep** | **✅ 完全消灯** | **✅ 100% 鮮明・フル解像度** | **✅ 100% そのまま通過** | **✅ 物理入力遮断＋MacログインPW解除** | **✅ IOKit で完全防止** |

### 仕組み

OS の画面ロックやディスプレイスリープを使わず、**OS 上は完全に起きたまま**、以下を組み合わせて実現しています：

1. **ハードウェアのバックライト LED だけ `0.0` に消灯**（GPU の画面描画はそのまま動いているため、スクショは常に明るく鮮明に撮れます）。同時に環境光センサーによる自動輝度調整も一時停止し、キーボードバックライトも消灯します。
2. **`IOPMAssertion` でディスプレイ＆システムのスリープを完全防止**（バッテリー駆動時でもスリープ・自動ロックしません）。
3. **`CGEventTap` で人間の物理操作（`sourcePID == 0`）だけ完全ブロック**し、AI プログラムが発行する合成操作イベント（`sourcePID > 0`）はそのまま OS に通します。
4. **解除は真っ暗なまま「Mac のログインパスワード ＋ Enter」だけ**。Apple 標準の `OpenDirectory` で直接照合するため、パスワードのファイル保存はゼロ。日本語 IME が ON のままでも物理キーから英数字を直接読み取ります（JIS / US 配列自動対応）。

---

## 対応する Mac

* **◎ 完璧に動作（ハードウェア完全消灯＋スクショ100%無傷）**
  * **MacBook Air / MacBook Pro**（Apple Silicon は `DisplayServices`、Intel Mac は `IOKit` フォールバック対応）
  * **iMac**（内蔵ディスプレイ）
  * **Apple Studio Display / Pro Display XDR**
* **△ 一般的な外付けモニター**
  * サードパーティ製の HDMI / DisplayPort / USB-C モニターは macOS 側からバックライトを完全消灯できない機種が多いため、本ツールは MacBook / iMac の内蔵ディスプレイおよび Apple 製ディスプレイを主な対象としています。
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

以下がビルド・署名・配置されます：
* アプリ本体：`~/Applications/StealthSleep.app`（`INSTALL_DIR=/Applications ./build.sh` でシステム全体にも配置可）
* CLI コマンド：`~/.local/bin/stealth-sleep`（書き込み可能なら `/opt/homebrew/bin` または `/usr/local/bin` にも自動リンク）

### 初回セットアップ（アクセシビリティ権限の許可）

1. **`~/Applications/StealthSleep.app`** を開きます（メニューバーに 🌙 アイコンが表示されます）。
2. **🌙 → 「アクセシビリティ設定を開く...」** をクリックします。
3. **システム設定 → プライバシーとセキュリティ → アクセシビリティ** で **`StealthSleep`** を **ON** にします（一覧になければ `＋` ボタンまたは Finder から `StealthSleep.app` をドラッグ＆ドロップで追加）。
4. 必要であれば一度 `StealthSleep` を終了して Finder から起動し直し、メニューバーに **`アクセシビリティ権限: 許可済み ✓`** と表示されれば準備完了です（`stealth-sleep doctor` でも確認できます）。

> **安全設計**：アクセシビリティ権限が許可され、入力イベントタップが正常に有効化できたことを確認するまで、**絶対に画面を暗くしません**。

---

## 使い方

### メニューバーアプリ
* **偽装スリープ開始**：**🌙 → 「偽装スリープ開始」**、またはグローバルショートカット（初期値：**`⌃⌥L`**）。
* **ショートカットの自由変更**：**🌙 → 「ショートカット設定...」** から好きなキー組み合わせを押すだけで変更・無効化できます。
* **ログイン時に自動起動**：**🌙 → 「ログイン時に自動起動」** を ON にすると Mac 起動時に自動常駐します。

### 解除方法
* 画面が真っ暗なまま、**Mac のログインパスワードを入力して `Enter`** を押すだけ。
  * `Esc`：入力途中の文字をリセット
  * `Delete`：1文字削除
  * 日本語入力モード（あ）のままでも英数字として読み取ります。

### CLI コマンド

```bash
stealth-sleep lock                  # パスワード保護つきの偽装スリープを開始
stealth-sleep lock --timeout 30     # 30秒後に自動復帰するタイマー付きで開始
stealth-sleep dark                  # アクセシビリティ不要のライト暗転（解除: ⌃⌥U または unlock）
stealth-sleep unlock                # 即座に解除＆輝度復元（SSH・別端末からの緊急解除対応）
stealth-sleep status                # 状態・モード・輝度・権限を JSON で出力
stealth-sleep doctor                # 輝度API・権限・環境を一発診断
stealth-sleep start                 # メニューバーアプリを起動
stealth-sleep quit                  # 安全に解除してアプリを終了
```

---

## 安全装置（フェイルセーフ）

* **起動前ガード**：入力ガードの有効化に失敗した場合、画面は一切暗くしません。
* **終了時の完全復元**：解除・終了・`SIGINT` / `SIGTERM` 受信時に、画面輝度・自動輝度調整・キーボードバックライト・スリープ設定をすべて元の状態へ戻します。
* **緊急解除コマンド**：万が一のときも、SSH や別ターミナルから `stealth-sleep unlock` を実行すれば即解除できます（IPC 用 Unix ソケット `/tmp/stealth-sleep-<uid>.sock` は本人専用 `0600` 保護）。
* **非永続設計**：輝度 `0.0` は一時的な状態だけなので、最悪電源ボタン長押しで再起動すれば 100% 通常の Mac に戻ります。

---

## セキュリティモデルと注意点

* **想定用途**：自宅やオフィスで AI エージェントを稼働させている間の**のぞき見防止・画面の眩しさ防止・誤操作防止**向けです。
* **OS 標準ロック／FileVault の完全な代替ではありません**：GUI 操作を許可するため OS セッション自体はログイン状態のままです。悪意ある物理攻撃者がいる公共の場などでの厳格なセキュリティ用途には macOS 標準ロックや VM 隔離をご使用ください。
* **Secure Event Input 時の制約**：AI が macOS のパスワード欄などにフォーカスを当てたまま停止した場合、OS 仕様により一時的にイベントタップへキーが届かなくなります。その場合は SSH から `stealth-sleep unlock` を叩くか再起動で復帰できます。
* **再ビルド時の注意**：`./build.sh` はアドホック署名を使用しているため、ソースを変更して再ビルドした場合はバイナリハッシュが変わります。「アクセシビリティ」の `StealthSleep` スイッチを一度 OFF → ON（または削除して再追加）してください。

---

## アンインストール

```bash
./uninstall.sh
```

## ライセンス

[MIT License](LICENSE)
