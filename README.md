<p align="center">
  <img src="Resources/icon.png" width="128" height="128" alt="StealthSleep icon" />
</p>

<h1 align="center">StealthSleep</h1>

<p align="center">
  <strong>Zero-interference Fake Sleep for macOS AI Computer Use</strong> — let your AI agents take crisp full-resolution screenshots, move the mouse, click, and type uninterrupted, while your Mac looks pitch-black, stays silent (optional), never sleeps, and unlocks only with your macOS login password.
</p>

<p align="center">
  <a href="https://www.apple.com/macos/"><img src="https://img.shields.io/badge/macOS-14%2B%20(Apple%20Silicon%20%26%20Intel)-black?logo=apple" alt="macOS 14+" /></a>
  <a href="https://swift.org/"><img src="https://img.shields.io/badge/Swift-Native%20Zero--Dep-F05138?logo=swift&logoColor=white" alt="Swift Native" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="MIT License" /></a>
</p>

<p align="center">
  English | <a href="README.ja.md"><strong>日本語 (README.ja.md)</strong></a>
</p>

---

## Built Specifically Not to Interfere with AI Agents

Running autonomous **AI Computer Use** agents (Claude Computer Use, OpenClaw, CUA, Antigravity, PyAutoGUI, cliclick, AppleScript, browser/GUI automation) on a Mac normally forces an ugly trade-off: lock the screen and **break your AI**, or leave your screen glowing wide open.

**StealthSleep eliminates that trade-off completely:**

* **Zero Screenshot Interference** — Cuts only the physical hardware backlight LED (`brightness = 0.0`). The GPU framebuffer stays 100% live, so `ScreenCaptureKit` / `screencapture` / vision models always see bright, crisp, full-resolution screens with **no black overlays**.
* **Zero Mouse & Keyboard Interference** — Filters input by source PID inside `CGEventTap`: programmatic events from AI agents (`sourcePID > 0`) pass straight through untouched, while stray human hardware input (`sourcePID == 0`, trackpad, keyboard, gestures, brightness keys) is completely dropped.
* **Never Enters Real Sleep or OS Lock Screen** — Three-layer power-management protection (`PreventUserIdleDisplaySleep` + `PreventUserIdleSystemSleep` + periodic `IOPMAssertionDeclareUserActivity` kernel idle-timer heartbeats) combined with physical `⌃⌘Q` & hot-corner interception guarantees your Mac will never fall into real sleep, start a screen saver, or trigger macOS Lock Screen—even on battery during overnight runs.
* **Optional Full Audio Mute (incl. System Alert Chimes)** — Mute **all** macOS audio output devices (both default output and `DefaultSystemOutputDevice` for alert/notification chimes) while StealthSleep is active via menu bar toggle or `--mute`, so AI-triggered videos, browser audio, or notification sounds never break stealth—and restore every device's prior mute state automatically on unlock.
* **Zero-Wake Blind Password Unlock** — Type your regular macOS login password + `Return` in total darkness to unlock (verified natively via Apple `OpenDirectory`, zero stored passwords, immune to Japanese/CJK IME state).

### Comparison

| Approach | AI Screenshots Work | AI Mouse & Keyboard Work | Screen Looks Off | Optional Speaker Mute | Blocks Casual Touch / Peek | Never Sleeps |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| macOS Lock Screen (`⌃⌘Q`) | ❌ (black / lock screen) | ❌ (blocked by OS) | ✅ | ❌ | ✅ | ❌ |
| Display Sleep (`pmset displaysleepnow`) | ❌ (stops / wakes on move) | ⚠️ (wakes panel on move) | ✅ | ❌ | ❌ | ⚠️ |
| Black Overlay Window | ⚠️ (can appear in captures) | ⚠️ (can intercept clicks) | ✅ | ❌ | ⚠️ | ❌ |
| Brightness 0 only | ✅ | ✅ | ✅ | ❌ | ❌ (brightness key reveals) | ❌ |
| **StealthSleep** | **✅ 100% Crisp Full-Res** | **✅ 100% Unblocked** | **✅ Pitch Black** | **✅ CoreAudio Auto-Restore** | **✅ Physical HID Blocked + macOS Password** | **✅ IOKit Assertions** |

### Works Out of the Box With

Any macOS automation or Computer Use agent that captures the screen and emits standard programmatic events (`PID > 0`):
* **AI Computer Use Agents**: Claude Computer Use, OpenClaw, Antigravity, CUA, custom Vision + MCP desktop agents
* **GUI Automation Tools**: `CGEvent`, `PyAutoGUI`, `cliclick`, AppleScript / JXA, Hammerspoon, Playwright / Chrome DevTools driven visually on desktop

---

## How It Works

```mermaid
flowchart LR
    subgraph AI["AI Computer Use Agents (Zero Interference)"]
        S["Screen Capture / Vision\n(ScreenCaptureKit / screencapture)"]
        I["Synthetic Mouse & Keyboard\n(sourcePID > 0)"]
    end

    subgraph Hardware["Physical Mac Hardware"]
        D["Display Backlight = 0.0\nAuto-Brightness Paused\nKeyboard Light = 0.0\nOptional Speaker Mute"]
        P["Physical Keyboard / Trackpad\nBrightness & Media Keys\n(sourcePID == 0)"]
    end

    subgraph Core["StealthSleep"]
        T["CGEventTap\n(.cghidEventTap / head)"]
        K["ASCII KeyTranslator\n(IME-Independent)"]
        OD["OpenDirectory\nmacOS Login Password Verify"]
        PM["3-Layer Anti-Sleep & Anti-Lock\nPreventUserIdleDisplaySleep\nPreventUserIdleSystemSleep\n30s DeclareUserActivity Heartbeat"]
    end

    I --> T
    T -- "Pass through untouched\n(zero latency / zero wake)" --> OS["macOS GUI & Apps"]
    OS -- "Full-res framebuffer\n(unaffected by backlight 0)" --> S
    PM -. "Never sleeps or auto-locks" .-> OS

    P --> T
    T -- "Drop all physical events\n(capture keyDown only)" --> K
    K -- "Return pressed" --> OD
    OD -- "Match!" --> U["Restore Brightness, Auto-Brightness,\nKeyboard Light, Audio Mute & Sleep"]
```

---

## Supported Macs

* **Fully Supported (Pitch-black hardware blackout)**:
  * **MacBook Air & MacBook Pro** (Apple Silicon via `DisplayServices`, Intel via `IOKit` fallback)
  * **iMac** (built-in display)
  * **Apple Studio Display / Pro Display XDR**
* **Third-Party External Monitors**:
  * Most non-Apple HDMI / DisplayPort / USB-C monitors do not expose full backlight cutoff via macOS brightness APIs. StealthSleep targets built-in & Apple displays for 100% screenshot-safe hardware blackout.
* **Lid-Open Default (Recommended for Thermals)**:
  * By default, keep the lid open on MacBooks (both screen and keyboard backlights are completely off, indistinguishable from powered off, while preserving optimal keyboard-surface heat dissipation).
  * Need **lid-closed operation** while plugged into AC power? See the optional [⚠️ Lid-Closed Clamshell Mode](#-optional-lid-closed-clamshell-mode-ac-power-only--heat-warning) below.

---

## Installation

Requires macOS 14+ and Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/amannsan/StealthSleep.git
cd StealthSleep
./build.sh
```

This compiles (zero third-party dependencies), ad-hoc signs, and installs:
* App bundle: `~/Applications/StealthSleep.app` (override with `INSTALL_DIR=/Applications ./build.sh`)
* CLI symlink: `~/.local/bin/stealth-sleep` (plus `/opt/homebrew/bin` or `/usr/local/bin` automatically if writable)

### First-Time Setup (Accessibility Permission)

1. Launch **`~/Applications/StealthSleep.app`** (a 🌙 icon appears in your menu bar).
2. Click **🌙 → Open Accessibility Settings...**
3. Enable **`StealthSleep`** in **System Settings → Privacy & Security → Accessibility** (if not listed, click `+` or drag `StealthSleep.app` into the list).
4. Quit and relaunch `StealthSleep.app` once if needed, then verify **Accessibility: Granted ✓** in the menu bar menu (or run `stealth-sleep doctor`).

> **Safety Guarantee**: StealthSleep will **never** turn off your display unless `AXIsProcessTrusted()` is true **and** the `CGEventTap` has been created and enabled successfully.

---

## Usage

### Menu Bar App
* **Start StealthSleep**: Click **🌙 → Start StealthSleep**, or press your customizable global shortcut (default: **`⌃⌥L`**).
* **Mute All Speakers While Locked** *(optional)*: Toggle **🌙 → Mute All Speakers While Locked** to silence all audio outputs (including system alert chimes) and restore each device's previous mute state on unlock.
* **⚠️ Allow Lid-Closed Mode (AC Only · Heat Warning)** *(optional, advanced)*: Opt-in lid-closed operation while connected to AC power (see warning & setup below).
* **Customize Shortcut**: Click **🌙 → Set Shortcut...** and press any key combination you like (or disable the shortcut completely).
* **Launch at Login**: Toggle **🌙 → Launch at Login** (`SMAppService`).

### Unlocking
* While the screen is pitch black, simply type your **macOS login password** and press **`Return`**.
  * `Esc` clears the current input buffer; `Delete` removes 1 character.
  * Works even if Japanese or another IME was active, supporting both JIS and US keyboard layouts.

### CLI Commands

```bash
stealth-sleep lock                        # Start full password-protected fake sleep
stealth-sleep lock --mute                 # Engage fake sleep + mute all speakers/alerts
stealth-sleep lock --no-mute              # Engage fake sleep without muting speakers
stealth-sleep lock --clamshell            # ⚠️ Engage lid-closed mode (AC power only; requires setup)
stealth-sleep lock --timeout 30           # Auto-restore after 30 seconds
stealth-sleep dark [--mute] [--clamshell] # Accessibility-free blackout + keep-awake (unlock: ⌃⌥U)
stealth-sleep unlock                      # Immediately unlock & restore brightness/audio/sleep (SSH safe)
stealth-sleep status                      # Print live state, mode, brightness, mute & clamshell as JSON
stealth-sleep doctor                      # Diagnose display API, CoreAudio mute, virtual display & permissions
stealth-sleep clamshell-setup             # ⚠️ One-time least-privilege setup for lid-closed mode
stealth-sleep clamshell-remove            # Remove lid-closed sudoers rule & ensure disablesleep 0
stealth-sleep start                       # Launch the menu bar app
stealth-sleep quit                        # Safely unlock and quit the menu bar app
```

---

## ⚠️ Optional: Lid-Closed Clamshell Mode (AC Power Only · Heat Warning)

> **⚠️ Thermal Warning (Use at Your Own Discretion):**
> MacBooks — especially **fanless MacBook Air** models — dissipate a significant portion of heat through the **keyboard surface**. Running sustained heavy AI or GPU workloads with the lid closed can trap heat, increase temperatures, and trigger thermal throttling or accelerate battery wear. For prolonged heavy jobs, leaving the lid open (default mode) is always safer and cooler.

If you explicitly want **lid-closed operation while plugged into AC power** so your AI Computer Use agents keep taking screenshots and controlling the GUI even with the laptop closed:

### How It Solves Both Lid-Closed Obstacles
1. **Virtual Display Continuity (`CGVirtualDisplay`)**: Normally, closing a MacBook lid disconnects the built-in panel so macOS has 0 active screens (breaking screenshots and GUI coordinates). Clamshell mode spawns a native `CGVirtualDisplay` mirrored to your built-in display before blackout—so closing the lid seamlessly keeps a live screen for AI vision and input without scattering windows. Reopening the lid immediately re-blacks-out the built-in panel via `CGDisplayRegisterReconfigurationCallback` until you type your password.
2. **Built-In Safety Protections**:
   * **AC Power Only**: Refuses to engage on battery (if enabled as a menu bar preference, battery mode falls back safely to normal lid-open behavior).
   * **Power Protect**: Real-time `IOKit` power-source monitoring immediately reverts `pmset -a disablesleep 0` and destroys the virtual display the instant AC power is unplugged (preventing overheating inside a backpack).
   * **Crash Guard**: Even if the app is forcefully terminated (`kill -9`), a tiny companion watchdog reverts `disablesleep 0` within ~2 seconds.
   * **Least-Privilege `sudoers`**: `clamshell-setup` installs a strictly scoped rule at `/etc/sudoers.d/stealth-sleep` (verified via `visudo`) allowing **only** `/usr/bin/pmset -a disablesleep 1` and `/usr/bin/pmset -a disablesleep 0`.

### Setup & Removal
```bash
# One-time setup (displays thermal warning and asks for confirmation)
stealth-sleep clamshell-setup

# Remove anytime and guarantee disablesleep 0
stealth-sleep clamshell-remove
```

---

## Safety & Failsafes

* **Pre-flight Guard**: Display blackout only triggers after the input event tap is verified active.
* **Automatic State Restoration**: Brightness, ambient auto-brightness, keyboard backlight, speaker mute state, and sleep assertions are cleanly restored on unlock, quit, `SIGINT`, or `SIGTERM`.
* **Emergency Remote Unlock**: Run `stealth-sleep unlock` over SSH or another terminal to immediately restore your Mac (the local IPC Unix socket `/tmp/stealth-sleep-<uid>.sock` is `0600` user-only).
* **Non-Persistent State**: Brightness `0.0` is never persisted across reboots—holding the power button to restart always returns your Mac to normal.

---

## Security Model & Known Limitations

* **Designed for**: Protecting privacy, eliminating screen glare/noise, and blocking accidental physical input while your AI Computer Use agents run unattended at home or in the office.
* **Not a replacement for FileVault / OS Lock Screen**: Because macOS stays unlocked underneath so AI agents can drive GUI apps seamlessly, StealthSleep does not defend against a determined physical attacker with direct hardware access.
* **Secure Event Input**: If an AI agent leaves focus inside a macOS password field where `Secure Event Input` is enabled, macOS temporarily pauses `CGEventTap` key delivery until focus leaves that field. You can still unlock anytime via `stealth-sleep unlock` over SSH or restart.
* **Virtual HID Drivers**: Standard Computer Use tools emit `PID > 0` events and pass right through. Kernel/DriverKit virtual HID drivers emitting `PID == 0` events would be treated as physical hardware input.
* **After Rebuilding**: `./build.sh` uses ad-hoc signing (`codesign --sign -`), so rebuilding updates the binary hash—toggle StealthSleep OFF and ON in Accessibility settings after rebuilding.

---

## Uninstall

```bash
./uninstall.sh
```

## License

[MIT License](LICENSE)
