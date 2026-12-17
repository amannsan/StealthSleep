# StealthSleep

**Fake Sleep for macOS — pitch-black screen & password-gated unlock, while AI Computer Use agents keep seeing the screen, clicking, typing, and never going to sleep.**

[![macOS](https://img.shields.io/badge/macOS-14%2B%20(Apple%20Silicon%20%26%20Intel)-black?logo=apple)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-Native%20Zero--Dep-F05138?logo=swift&logoColor=white)](https://swift.org/)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

English | **[日本語 (README.ja.md)](README.ja.md)**

---

## Why StealthSleep?

When running autonomous **AI Computer Use agents** (Claude Computer Use, CUA, OpenClaw, GUI automation, etc.) on a Mac, macOS puts you in a bind:

| Approach | Screen Looks Off | AI Screenshots Work | AI Mouse / Keyboard Works | Blocks Casual Touch / Peek | Never Sleeps |
| :--- | :---: | :---: | :---: | :---: | :---: |
| macOS Lock Screen (`⌃⌘Q`) | ✅ | ❌ (black / lock screen) | ❌ (blocked by OS) | ✅ | ❌ (unless caffeinated) |
| Display Sleep (`pmset displaysleepnow`) | ✅ | ❌ (frozen / wakes on input) | ⚠️ (wakes screen on move) | ❌ | ⚠️ |
| Brightness 0 only | ✅ | ✅ | ✅ | ❌ (brightness key reveals screen) | ❌ |
| **StealthSleep** | **✅ Pitch Black** | **✅ 100% Crisp & Full-Res** | **✅ 100% Unblocked** | **✅ Physical HID Blocked + macOS Password** | **✅ IOKit Assertions** |

### How It Works

Instead of putting the display to sleep or locking the WindowServer session, **StealthSleep keeps macOS fully awake** while turning off the **hardware backlight LED** (`brightness = 0.0`), disabling ambient auto-brightness, turning off the keyboard backlight, and filtering input at the HID event tap level:

```mermaid
flowchart LR
    subgraph Hardware["Physical Hardware"]
        D["Built-in Display Backlight = 0.0\nAuto-Brightness Paused\nKeyboard Backlight = 0.0"]
        P["Physical Keyboard / Trackpad\nBrightness & Media Keys\n(sourcePID == 0)"]
    end

    subgraph AI["AI Computer Use Agents"]
        S["Screen Capture\n(ScreenCaptureKit / screencapture)"]
        I["Synthetic Mouse & Key Events\n(sourcePID > 0)"]
    end

    subgraph Core["StealthSleep"]
        T["CGEventTap\n(.cghidEventTap / head)"]
        K["ASCII KeyTranslator\n(IME-Independent)"]
        OD["OpenDirectory\nmacOS Login Password Verify"]
        PM["IOKit IOPMAssertion\nPrevent Display & System Sleep"]
    end

    P --> T
    T -- "Drop all physical events\n(feed keyDown only)" --> K
    K -- "Return pressed" --> OD
    OD -- "Match!" --> U["Restore Brightness, Auto-Brightness,\nKeyboard Light & Assertions"]

    I --> T
    T -- "Pass through untouched" --> OS["macOS GUI / Apps"]
    OS -- "Full-res framebuffer\n(independent of backlight)" --> S
    PM -. "Keep awake" .-> OS
```

### Key Features

* **100% Intact Screenshots & GUI Rendering**: Because the GPU framebuffer stays fully active and only the physical backlight is set to `0.0`, screenshots (`screencapture`, `ScreenCaptureKit`, etc.) capture bright, full-resolution imagery without ever waking the panel.
* **AI Input Passthrough / Physical Input Blocked**: Uses `CGEventTap` to separate physical hardware events (`eventSourceUnixProcessID == 0`) from programmatic events (`PID > 0`). Human mouse/trackpad/keyboard/brightness/gesture input is completely dropped while AI synthetic actions pass straight through.
* **Blind macOS Login Password Unlock (IME-Independent)**: Type your regular macOS login password and press `Return` in total darkness—verified directly via Apple's `OpenDirectory` framework with **zero stored secrets**. Translates physical keycodes against your ASCII-capable keyboard layout so it works even if Japanese or another IME was left active.
* **Zero Sleep & Zero Auto-Lock**: Holds `IOPMAssertion` locks for both display and system idle sleep (`PreventUserIdleDisplaySleep` + `PreventUserIdleSystemSleep`), even on battery.
* **Customizable Global Shortcut**: Defaults to `Control + Option + L` (`⌃⌥L`), and can be recorded to any key combination (or disabled) right from the menu bar.
* **Zero Dependencies**: Pure native Swift + macOS system frameworks. Bilingual menu bar UI (automatically English / Japanese).

---

## Supported Macs

* **Fully Supported (Pitch-black hardware blackout)**:
  * **MacBook Air & MacBook Pro** (Apple Silicon via `DisplayServices`, Intel via `IOKit` fallback)
  * **iMac** (built-in display)
  * **Apple Studio Display / Pro Display XDR**
* **Third-Party External Monitors**:
  * Most non-Apple HDMI / DisplayPort / USB-C monitors do not expose full backlight cutoff via macOS brightness APIs. StealthSleep focuses on built-in & Apple displays for reliable hardware blackout.
* **Keep the Lid Open**:
  * On MacBooks, keep the lid open during StealthSleep (closing the lid triggers hardware clamshell sleep unless configured otherwise). Both screen and keyboard backlights are completely off, so it looks indistinguishable from powered off.

---

## Installation

Requires macOS 14+ and Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/amannsan/StealthSleep.git
cd StealthSleep
./build.sh
```

This builds, ad-hoc signs, and installs:
* App bundle: `~/Applications/StealthSleep.app` (override with `INSTALL_DIR=/Applications ./build.sh`)
* CLI symlink: `~/.local/bin/stealth-sleep` (and automatically linked into `/opt/homebrew/bin` or `/usr/local/bin` if writable)

### First-Time Setup (Accessibility Permission)

1. Open **`~/Applications/StealthSleep.app`** (a 🌙 icon appears in your menu bar).
2. Click **🌙 → Open Accessibility Settings...**
3. Enable **`StealthSleep`** in **System Settings → Privacy & Security → Accessibility** (if not listed, click `+` or drag `StealthSleep.app` into the list).
4. Quit and relaunch `StealthSleep.app` once if needed, then verify **Accessibility: Granted ✓** in the menu bar menu (or run `stealth-sleep doctor`).

> **Safety Guarantee**: StealthSleep will **never** turn off your display unless `AXIsProcessTrusted()` is true **and** the `CGEventTap` has been created and enabled successfully.

---

## Usage

### Menu Bar App
* **Start StealthSleep**: Click **🌙 → Start StealthSleep**, or press your global shortcut (default: **`⌃⌥L`**).
* **Customize Shortcut**: Click **🌙 → Set Shortcut...** and press any key combination (or disable it).
* **Launch at Login**: Toggle **🌙 → Launch at Login** (uses `SMAppService`).

### Unlocking
* While the screen is pitch black, simply type your **macOS login password** and press **`Return`**.
  * `Esc` clears the current input buffer.
  * `Delete` removes the last character.
  * Works regardless of active IME (Japanese, Chinese, etc.) and supports JIS & US keyboard layouts.

### CLI Commands

```bash
stealth-sleep lock                  # Start full password-protected fake sleep
stealth-sleep lock --timeout 30     # Auto-restore after 30 seconds (great for first try)
stealth-sleep dark                  # Accessibility-free blackout + keep-awake (unlock: ⌃⌥U or `unlock`)
stealth-sleep unlock                # Immediately unlock & restore brightness (works over SSH too)
stealth-sleep status                # Print live state, mode, brightness & permissions as JSON
stealth-sleep doctor                # Diagnose display API, permissions & system configuration
stealth-sleep start                 # Launch the menu bar app
stealth-sleep quit                  # Safely unlock and quit the menu bar app
```

---

## Safety & Failsafes

* **Pre-flight Guard**: Display blackout only triggers after the input event tap is confirmed active.
* **Clean Restoration**: Brightness, ambient auto-brightness, keyboard backlight, and sleep assertions are automatically restored on unlock, quit, `SIGINT`, or `SIGTERM`.
* **Emergency Remote Unlock**: Run `stealth-sleep unlock` via SSH or another terminal to immediately unlock and restore brightness (the IPC Unix socket at `/tmp/stealth-sleep-<uid>.sock` is restricted to `0600` for your user only).
* **Non-Persistent Hardware State**: Display brightness `0.0` is never written as a permanent boot setting—holding the power button to restart always returns your Mac to normal.

---

## Security Model & Known Limitations

Please understand what StealthSleep is and is **not** designed for:

* **Designed for**: Preventing shoulder-surfing, screen glare, and accidental touches while your AI Computer Use agents work unattended on your desk or at home/office.
* **Not a replacement for FileVault / OS Lock Screen**: Because macOS remains unlocked underneath so AI agents can interact with GUI apps, a determined physical attacker could force-reboot the Mac or leverage physical access vectors. Do not rely on StealthSleep in untrusted public environments.
* **Secure Event Input**: If an AI agent leaves keyboard focus inside a macOS password field where `Secure Event Input` is active, macOS temporarily suspends `CGEventTap` key delivery until focus leaves the field. In that rare situation, you can still unlock via `stealth-sleep unlock` over SSH or force-restart.
* **Virtual HID Drivers**: Standard macOS Computer Use tools (`CGEvent`, `cliclick`, `PyAutoGUI`, Claude Computer Use, AppleScript, etc.) emit `PID > 0` events and pass right through. Tools that inject kernel/DriverKit virtual HID hardware events (`PID == 0`) would be treated as physical input.
* **Rebuilding**: Because `./build.sh` uses ad-hoc code signing (`codesign --sign -`), rebuilding changes the binary hash—toggle StealthSleep OFF and back ON in Accessibility settings after rebuilding.

---

## Uninstall

```bash
./uninstall.sh
```

## License

[MIT License](LICENSE)
