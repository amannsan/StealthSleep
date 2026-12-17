import AppKit
import Foundation
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var menu: NSMenu!

    private var statusTitleItem: NSMenuItem!
    private var permissionItem: NSMenuItem!
    private var lockItem: NSMenuItem!
    private var darkItem: NSMenuItem!
    private var muteSpeakersItem: NSMenuItem!
    private var clamshellItem: NSMenuItem!
    private var shortcutItem: NSMenuItem!
    private var launchAtLoginItem: NSMenuItem!

    private var recorderController: ShortcutRecorderController?
    private let socketBridge = SocketBridge()
    private var sigIntSource: DispatchSourceSignal?
    private var sigTermSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if SocketBridge.isAnotherInstanceRunning() {
            NSApp.terminate(nil)
            return
        }

        signal(SIGPIPE, SIG_IGN)
        setupSignalHandlers()
        setupMenuBar()

        StealthController.shared.onStateChanged = { [weak self] _ in
            self?.updateMenuUI()
        }

        HotKeyManager.shared.registerHotKeys(
            onLock: { [weak self] in
                self?.triggerLock(timeoutSeconds: nil, fromUI: true)
            },
            onUnlockDark: {
                // Only unlocks accessibility-free dark_only mode; full_lock always requires password
                if StealthController.shared.mode == .darkOnly {
                    StealthController.shared.unlock(reason: "hotkey_dark_unlock")
                }
            }
        )

        _ = socketBridge.startServer { [weak self] command in
            guard let self else { return "error:app_deallocated" }
            return self.handleIPCCommand(command)
        }

        updateMenuUI()
    }

    func applicationWillTerminate(_ notification: Notification) {
        StealthController.shared.unlock(reason: "terminate")
        HotKeyManager.shared.unregister()
        socketBridge.stopServer()
    }

    // MARK: - Signal Handlers (Always Restore Brightness)

    private func setupSignalHandlers() {
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)

        let intSrc = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        intSrc.setEventHandler {
            StealthController.shared.unlock(reason: "SIGINT")
            NSApp.terminate(nil)
        }
        intSrc.resume()
        sigIntSource = intSrc

        let termSrc = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termSrc.setEventHandler {
            StealthController.shared.unlock(reason: "SIGTERM")
            NSApp.terminate(nil)
        }
        termSrc.resume()
        sigTermSource = termSrc
    }

    // MARK: - Menu Bar UI

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "moon.zzz.fill", accessibilityDescription: "StealthSleep")
        }

        menu = NSMenu()
        menu.delegate = self

        statusTitleItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        statusTitleItem.isEnabled = false
        menu.addItem(statusTitleItem)

        permissionItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        permissionItem.isEnabled = false
        menu.addItem(permissionItem)

        menu.addItem(NSMenuItem.separator())

        lockItem = NSMenuItem(title: "", action: #selector(menuLockClicked), keyEquivalent: "")
        lockItem.target = self
        menu.addItem(lockItem)

        darkItem = NSMenuItem(
            title: L10n.text(en: "Dark Mode Only (⌃⌥U to Unlock)", ja: "ライト暗転のみ（⌃⌥U で解除）"),
            action: #selector(menuDarkClicked),
            keyEquivalent: ""
        )
        darkItem.target = self
        menu.addItem(darkItem)

        menu.addItem(NSMenuItem.separator())

        muteSpeakersItem = NSMenuItem(
            title: L10n.text(en: "Mute All Speakers While Locked", ja: "偽装スリープ中は全スピーカーをミュート"),
            action: #selector(toggleMuteSpeakers),
            keyEquivalent: ""
        )
        muteSpeakersItem.target = self
        menu.addItem(muteSpeakersItem)

        clamshellItem = NSMenuItem(
            title: L10n.text(
                en: "⚠️ Allow Lid-Closed Mode (AC Only · Heat Warning)",
                ja: "⚠️ 蓋閉じ稼働を許可（AC電源時限定・放熱注意）"
            ),
            action: #selector(toggleClamshell),
            keyEquivalent: ""
        )
        clamshellItem.target = self
        menu.addItem(clamshellItem)

        shortcutItem = NSMenuItem(title: "", action: #selector(openShortcutRecorder), keyEquivalent: "")
        shortcutItem.target = self
        menu.addItem(shortcutItem)

        launchAtLoginItem = NSMenuItem(
            title: L10n.text(en: "Launch at Login", ja: "ログイン時に自動起動"),
            action: #selector(toggleLaunchAtLogin),
            keyEquivalent: ""
        )
        launchAtLoginItem.target = self
        menu.addItem(launchAtLoginItem)

        let accessSettingsItem = NSMenuItem(
            title: L10n.text(en: "Open Accessibility Settings...", ja: "アクセシビリティ設定を開く..."),
            action: #selector(openAccessibilitySettings),
            keyEquivalent: ""
        )
        accessSettingsItem.target = self
        menu.addItem(accessSettingsItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(
            title: L10n.text(en: "Quit StealthSleep", ja: "StealthSleep を終了"),
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        updateMenuUI()
    }

    private func updateMenuUI() {
        let locked = StealthController.shared.isLocked
        let trusted = StealthController.shared.isAccessibilityTrusted
        let shortcut = HotKeyManager.shared.lockShortcut
        let shortcutHint = shortcut.enabled ? " (\(shortcut.displayString))" : ""

        if let button = statusItem.button {
            let symbol = locked ? "lock.fill" : "moon.zzz.fill"
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "StealthSleep")
            button.toolTip = L10n.text(
                en: "StealthSleep\(shortcutHint)",
                ja: "StealthSleep - 偽装スリープ\(shortcutHint)"
            )
        }

        switch StealthController.shared.mode {
        case .fullLock:
            statusTitleItem.title = L10n.text(
                en: "Status: Locked (Password Protected)",
                ja: "状態: 偽装スリープ中（パスワード保護）"
            )
        case .darkOnly:
            statusTitleItem.title = L10n.text(
                en: "Status: Dark Only (⌃⌥U to Unlock)",
                ja: "状態: ライト暗転中（⌃⌥U で解除）"
            )
        case .none:
            statusTitleItem.title = L10n.text(
                en: "Status: Idle",
                ja: "状態: 待機中（通常）"
            )
        }

        permissionItem.title = trusted
            ? L10n.text(en: "Accessibility: Granted ✓", ja: "アクセシビリティ権限: 許可済み ✓")
            : L10n.text(en: "Accessibility: Not Granted ⚠︎", ja: "アクセシビリティ権限: 未許可 ⚠︎")

        lockItem.title = L10n.text(
            en: "Start StealthSleep\(shortcutHint)",
            ja: "偽装スリープ開始\(shortcutHint)"
        )

        shortcutItem.title = L10n.text(
            en: "Set Shortcut... [\(shortcut.displayString)]",
            ja: "ショートカット設定... [\(shortcut.displayString)]"
        )

        muteSpeakersItem.state = StealthController.shared.muteSpeakersPreference ? .on : .off
        clamshellItem.state = StealthController.shared.clamshellPreference ? .on : .off
        launchAtLoginItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
    }

    // MARK: - Actions

    @objc private func menuLockClicked() {
        triggerLock(timeoutSeconds: nil, fromUI: true)
    }

    @objc private func menuDarkClicked() {
        let res = StealthController.shared.engageDarkOnly(timeoutSeconds: nil)
        if case .failedBrightnessAPI = res {
            showErrorAlert(
                title: L10n.text(en: "Display Brightness API Unavailable", ja: "画面輝度APIを利用できませんでした"),
                message: L10n.text(
                    en: "Could not control built-in display brightness on this Mac. StealthSleep targets built-in MacBook / iMac displays and Apple displays.",
                    ja: "内蔵ディスプレイの輝度制御に失敗したため、暗転を中止しました。"
                )
            )
        }
    }

    @objc private func toggleMuteSpeakers() {
        StealthController.shared.muteSpeakersPreference.toggle()
        updateMenuUI()
    }

    @objc private func toggleClamshell() {
        if StealthController.shared.clamshellPreference {
            StealthController.shared.clamshellPreference = false
            updateMenuUI()
            return
        }

        // Always show an explicit thermal & safety warning before enabling lid-closed operation
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.text(
            en: "⚠️ Thermal Warning — Lid-Closed Mode (Advanced)",
            ja: "⚠️ 放熱に関する注意（蓋閉じ稼働・上級オプション）"
        )

        let setupReady = ClamshellController.shared.isSudoersConfigured
        if !setupReady {
            alert.informativeText = L10n.text(
                en: """
                MacBooks (especially fanless MacBook Air) dissipate heat through the keyboard surface. Running heavy workloads with the lid closed can cause higher temperatures and thermal throttling.

                To enable lid-closed operation (AC power only, auto-reverts if unplugged), first run this one-time setup command in Terminal:

                  stealth-sleep clamshell-setup

                Use at your own discretion.
                """,
                ja: """
                MacBook（特にファンレスの MacBook Air）はキーボード面からも放熱しています。蓋を閉じたまま高負荷処理を続けると本体が高温になり、性能低下やバッテリー劣化の原因になる場合があります。

                有効化するには、まずターミナルで以下の初回セットアップ（pmset disablesleep 専用の最小権限設定）を 1 回実行してください：

                  stealth-sleep clamshell-setup

                ※AC 電源接続時のみ有効になり、ケーブルを抜くと自動で通常スリープへ復帰します。放熱リスクをご理解の上、自己責任でご利用ください。
                """
            )
            alert.addButton(withTitle: "OK")
            _ = alert.runModal()
            updateMenuUI()
            return
        }

        alert.informativeText = L10n.text(
            en: """
            MacBooks (especially fanless MacBook Air) dissipate heat through the keyboard surface. Running sustained heavy workloads with the lid closed may increase heat and cause thermal throttling.

            Safety protections built in:
            • Active ONLY while connected to AC power (battery mode falls back safely to lid-open mode)
            • Power Protect: unplugging AC immediately restores normal sleep (`disablesleep 0`)
            • Spawns a virtual display (`CGVirtualDisplay`) so AI screenshots & Computer Use keep working seamlessly

            Enable lid-closed mode at your own risk?
            """,
            ja: """
            MacBook（特にファンレスの MacBook Air）はキーボード面からも放熱しています。蓋を閉じたまま高負荷処理を続けると、発熱増加やサーマルスロットリングが起きる可能性があります。

            組み込みの安全装置：
            ・AC 電源接続時のみ有効（バッテリー駆動時は安全のため通常の蓋オープン動作になります）
            ・Power Protect：電源ケーブルを抜いた瞬間に自動で通常スリープ許可へ戻します
            ・裏に仮想ディスプレイ（CGVirtualDisplay）を生成し、蓋を閉じても AI のスクショ＆操作を維持します

            放熱リスクを理解した上で、自己責任で蓋閉じ稼働を有効にしますか？
            """
        )
        alert.addButton(withTitle: L10n.text(en: "I Understand, Enable", ja: "理解して有効にする"))
        alert.addButton(withTitle: L10n.text(en: "Cancel", ja: "キャンセル"))

        if alert.runModal() == .alertFirstButtonReturn {
            StealthController.shared.clamshellPreference = true
        }
        updateMenuUI()
    }

    @objc private func openShortcutRecorder() {
        let current = HotKeyManager.shared.lockShortcut
        let controller = ShortcutRecorderController(current: current) { [weak self] newConfig in
            HotKeyManager.shared.applyLockShortcut(newConfig, save: true)
            self?.recorderController = nil
            self?.updateMenuUI()
        }
        self.recorderController = controller
        controller.present()
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            showErrorAlert(
                title: L10n.text(en: "Could Not Update Login Item", ja: "ログイン項目を更新できませんでした"),
                message: L10n.text(
                    en: "Error: \(error.localizedDescription)\nYou can also add StealthSleep manually in System Settings → General → Login Items.",
                    ja: "エラー: \(error.localizedDescription)\n「システム設定 → 一般 → ログイン項目」から手動で追加することもできます。"
                )
            )
        }
        updateMenuUI()
    }

    @objc private func openAccessibilitySettings() {
        StealthController.shared.requestAccessibilityPrompt()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func quitApp() {
        StealthController.shared.unlock(reason: "quit")
        NSApp.terminate(nil)
    }

    @discardableResult
    private func triggerLock(timeoutSeconds: Int?, muteOverride: Bool? = nil, clamshellOverride: Bool? = nil, fromUI: Bool) -> LockResult {
        let result = StealthController.shared.lock(
            timeoutSeconds: timeoutSeconds,
            muteOverride: muteOverride,
            clamshellOverride: clamshellOverride
        )
        if fromUI {
            switch result {
            case .failedAccessibility:
                showAccessibilityAlert()
            case .failedEventTap:
                showErrorAlert(
                    title: L10n.text(en: "Failed to Start Input Guard", ja: "入力ガードを開始できませんでした"),
                    message: L10n.text(
                        en: "Your display was NOT dimmed for safety. Toggle StealthSleep OFF and back ON in System Settings → Privacy & Security → Accessibility, then try again.",
                        ja: "安全のため画面は暗くしていません。システム設定 → プライバシーとセキュリティ → アクセシビリティ で StealthSleep を一度OFF→ONにして再度お試しください。"
                    )
                )
            case .failedBrightnessAPI:
                showErrorAlert(
                    title: L10n.text(en: "Display Brightness API Unavailable", ja: "画面輝度APIを利用できませんでした"),
                    message: L10n.text(
                        en: "Could not control built-in display brightness on this Mac. Aborted safely.",
                        ja: "内蔵ディスプレイの輝度制御に失敗したため、偽装スリープを中止しました。"
                    )
                )
            case .failedClamshell(let reason):
                showErrorAlert(
                    title: L10n.text(en: "Could Not Enable Lid-Closed Mode", ja: "蓋閉じモードを開始できませんでした"),
                    message: reason
                )
            case .locked, .alreadyLocked:
                break
            }
        }
        return result
    }

    private func showAccessibilityAlert() {
        StealthController.shared.requestAccessibilityPrompt()
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.text(
            en: "Accessibility Permission Required",
            ja: "アクセシビリティ権限が必要です"
        )
        alert.informativeText = L10n.text(
            en: "To block physical input and listen for your unlock password, enable StealthSleep in System Settings → Privacy & Security → Accessibility.\n\nFor your safety, the screen will stay lit until permission is granted.",
            ja: "パスワード入力を受け付けて解除するため、「システム設定 → プライバシーとセキュリティ → アクセシビリティ」で StealthSleep を許可してください。\n\n安全のため、権限が許可されるまで画面は暗くしません。"
        )
        alert.addButton(withTitle: L10n.text(en: "Open System Settings", ja: "システム設定を開く"))
        alert.addButton(withTitle: L10n.text(en: "Cancel", ja: "キャンセル"))
        if alert.runModal() == .alertFirstButtonReturn {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    private func showErrorAlert(title: String, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        _ = alert.runModal()
    }

    // MARK: - IPC Command Handler

    private func parseOptions(_ args: [String]) -> (timeout: Int?, muteOverride: Bool?, clamshellOverride: Bool?) {
        var timeout: Int? = nil
        var muteOverride: Bool? = nil
        var clamshellOverride: Bool? = nil
        for arg in args {
            if arg == "mute=true" {
                muteOverride = true
            } else if arg == "mute=false" {
                muteOverride = false
            } else if arg == "clamshell=true" {
                clamshellOverride = true
            } else if arg == "clamshell=false" {
                clamshellOverride = false
            } else if arg.hasPrefix("timeout="), let sec = Int(arg.dropFirst("timeout=".count)) {
                timeout = sec
            } else if let sec = Int(arg) {
                timeout = sec
            }
        }
        return (timeout, muteOverride, clamshellOverride)
    }

    private func handleIPCCommand(_ raw: String) -> String {
        let parts = raw.split(separator: " ").map(String.init)
        guard let cmd = parts.first else { return "error:empty_command" }
        let optionArgs = Array(parts.dropFirst())

        switch cmd {
        case "lock":
            let opts = parseOptions(optionArgs)
            let res = triggerLock(
                timeoutSeconds: opts.timeout,
                muteOverride: opts.muteOverride,
                clamshellOverride: opts.clamshellOverride,
                fromUI: false
            )
            switch res {
            case .locked(let sec, let clamshellActive):
                var suffix = clamshellActive ? ":clamshell" : ""
                if let sec { suffix += ":timeout=\(sec)" }
                return "ok:locked\(suffix)"
            case .alreadyLocked:
                return "ok:already_locked"
            case .failedAccessibility:
                StealthController.shared.requestAccessibilityPrompt()
                return "error:accessibility_required"
            case .failedEventTap:
                return "error:event_tap_failed"
            case .failedBrightnessAPI:
                return "error:brightness_api_failed"
            case .failedClamshell(let reason):
                return "error:clamshell:\(reason)"
            }

        case "dark":
            let opts = parseOptions(optionArgs)
            let res = StealthController.shared.engageDarkOnly(
                timeoutSeconds: opts.timeout,
                muteOverride: opts.muteOverride,
                clamshellOverride: opts.clamshellOverride
            )
            switch res {
            case .locked(let sec, let clamshellActive):
                var suffix = clamshellActive ? ":clamshell" : ""
                if let sec { suffix += ":timeout=\(sec)" }
                return "ok:dark_only\(suffix)"
            case .alreadyLocked:
                return "ok:already_locked"
            case .failedClamshell(let reason):
                return "error:clamshell:\(reason)"
            default:
                return "error:brightness_api_failed"
            }

        case "unlock":
            StealthController.shared.unlock(reason: "cli")
            return "ok:unlocked"

        case "status":
            return StealthController.shared.statusJSON()

        case "quit":
            StealthController.shared.unlock(reason: "cli_quit")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                NSApp.terminate(nil)
            }
            return "ok:quitting"

        default:
            return "error:unknown_command:\(cmd)"
        }
    }
}
