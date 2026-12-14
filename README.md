# 🔦 Monitor Control Sync

<p align="center">
  <img src="docs/images/app_icon.png" width="108" height="108" alt="Monitor Control Sync App Icon" />
</p>

<h3 align="center">Lightweight macOS menu bar companion app to MonitorControl that automatically syncs MacBook and external monitor brightness to the last brightness set across both devices.</h3>

<p align="center">
  <a href="https://apple.com/macos"><img src="https://img.shields.io/badge/macOS-14.0%2B-blue?logo=apple&logoColor=white" alt="macOS 14.0+" /></a>
  <a href="https://swift.org"><img src="https://img.shields.io/badge/Swift-6.0-orange?logo=swift&logoColor=white" alt="Swift 6.0" /></a>
  <a href="https://developer.apple.com"><img src="https://img.shields.io/badge/Architecture-Apple%20Silicon%20(arm64)-purple" alt="Apple Silicon" /></a>
  <a href="#-privacy--security"><img src="https://img.shields.io/badge/Privacy-100%25%20Local%20%C2%B7%20Zero%20Network-success" alt="100% Local" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-lightgrey" alt="MIT License" /></a>
</p>

<p align="center">
  <strong>Monitor Control Sync</strong> is an unofficial companion app to <a href="https://github.com/MonitorControl/MonitorControl"><strong>MonitorControl</strong></a> (not affiliated with the MonitorControl project). It was previously called Brightness Sync.<br />
  Plug in your external display (Apple Studio Display, Pro Display XDR, or DDC/CI monitor), and Monitor Control Sync immediately matches the macOS UI brightness slider indentation across both your laptop screen and external display—always using whichever brightness was set last, and preventing your MacBook from dimming when unplugged.
</p>

---

## 📑 Table of Contents

- [✨ Why Monitor Control Sync?](#-why-monitor-control-sync)
- [🤝 Companion to MonitorControl](#-companion-to-monitorcontrol)
  - [⚙️ Turn Off MonitorControl's Sync Brightness Option](#️-turn-off-monitorcontrols-sync-brightness-option)
- [🚀 Quick Start: Build & Install](#-quick-start-build--install)
- [🧭 How Syncing Works](#-how-syncing-works)
- [🖥️ Menu Bar Controls](#️-menu-bar-controls)
- [🏗️ Architecture & Key Symbols](#️-architecture--key-symbols)
- [🔒 Privacy & Security](#-privacy--security)
- [❓ Frequently Asked Questions (FAQ)](#-frequently-asked-questions-faq)
- [🤖 AI Agent & Developer Guide](#-ai-agent--developer-guide)
- [📄 License](#-license)

---

## ✨ Why Monitor Control Sync?

- 🔄 **Last-Set-Wins Bidirectional Sync**: Adjust brightness on your MacBook built-in display or your external monitor—either via keyboard brightness keys, macOS Control Center, System Settings, or the Monitor Control Sync menu bar slider—and the other display mirrors the exact same macOS UI slider position (`0.0–1.0`).
- ⚡️ **Instant Sync on Connect & Wake**: As soon as you plug in an external display, open your MacBook lid from clamshell mode, or wake from sleep, Monitor Control Sync applies the last brightness set across devices rather than letting macOS revert to a stale per-display value.
- 🔋 **No Dimming on Unplug**: Unplugging a Thunderbolt display (such as an Apple Studio Display providing USB-C power) can cause macOS to shift or dim your MacBook's brightness. Monitor Control Sync detects display-disconnect and `IOKit.ps` power-source transitions and holds your laptop at its exact pre-unplug brightness.
- 🎯 **Drift & Slow-Wake Resilience**: Re-verifies newly connected Thunderbolt displays over a `4.5s` settle window and reconciles subtle Auto-Brightness slider drift so both displays stay visually aligned in Control Center and System Settings.
- 🔦 **Native Menu Bar App**: Runs silently as a background accessory (`LSUIElement = true`, no Dock icon) with a monochrome template flashlight + sync menu bar icon that adapts automatically to light and dark menu bars.
- 🪟 **Fill Laptop Windows on Connect**: When you plug in a monitor, macOS moves the Dock to it but leaves your laptop windows at their Dock-squeezed size, showing an empty strip at the bottom. Monitor Control Sync re-fills Brave and the window you're using on the laptop screen (plus any window that was already full-width) to the whole usable area. Optional (you're asked during setup); needs Accessibility access.
- 🎨 **One-Way True Tone on Connect**: Apple displays like the Studio Display connect in two stages, and macOS rebuilds the monitor's color setup when its USB side (and light sensor) comes online, so True Tone goes warm → cool → warm. Monitor Control Sync pauses True Tone on just that monitor until the rebuild, using macOS's per-display preset override (your True Tone setting is never changed), so the color warms up once. The pause is released automatically, with a 10s safety timeout.
- 🚀 **Open at Login**: Automatically registers with macOS Login Items via `SMAppService.mainApp`.

---

## 🤝 Companion to MonitorControl

**[MonitorControl](https://github.com/MonitorControl/MonitorControl)** is the gold standard for controlling external monitor brightness, contrast, and volume on macOS with keyboard keys and native OSDs.

**Monitor Control Sync** complements **MonitorControl** by solving one specific workflow gap:
- **Keep both screens matched to the same macOS UI slider indentation** whenever either screen changes.
- **Remember the last brightness set across devices** (for example, adjusting your MacBook in a bright cafe or dark room while undocked, then plugging into your desk monitor and having both immediately adopt that level).
- **Prevent your MacBook display from dimming when unplugged** from your monitor or charger.

> [!IMPORTANT]
> **Turn off MonitorControl's brightness sync** when using Monitor Control Sync ([how to](#️-turn-off-monitorcontrols-sync-brightness-option)). Only one app should sync your displays.

### ⚙️ Turn Off MonitorControl's Sync Brightness Option

MonitorControl has its own option, **"Sync brightness changes from Built-in and Apple displays"**. It copies brightness *changes* (deltas) from one display to the others instead of matching levels. If it stays on alongside Monitor Control Sync, the two apps react to each other's changes and can push both screens down to black, most visibly a few seconds after waking from sleep or starting up with a monitor attached.

**In MonitorControl's settings:**
1. Click the **MonitorControl** icon in the menu bar.
2. Open **Settings…**.
3. Go to the **General** tab.
4. **Uncheck** **"Sync brightness changes from Built-in and Apple displays"**.

**Or from Terminal:**

```bash
osascript -e 'quit app "MonitorControl"'
defaults write app.monitorcontrol.MonitorControl enableBrightnessSync -bool false
open -a MonitorControl
```

Everything else in MonitorControl (brightness and volume keys, the on-screen display, per-display sliders, contrast) keeps working alongside Monitor Control Sync. If MonitorControl's sync is turned back on, Monitor Control Sync shows an orange warning in its menu bar popover.

---

## 🚀 Quick Start: Build & Install

### Requirements
- **macOS 14.0 (Sonoma)** or later (tested on Apple Silicon)
- **Swift / Xcode Command Line Tools** (`swift`, `codesign`, `iconutil`)

### Build & Install to `/Applications`

```bash
git clone https://github.com/0xCosmosly/brightness-sync.git
cd brightness-sync
chmod +x scripts/build_app.sh
./scripts/build_app.sh
open "/Applications/Monitor Control Sync.app"
```

What `scripts/build_app.sh` does:
1. Compiles the `MonitorControlSync` executable in release mode (`swift build -c release --product MonitorControlSync`).
2. Generates `AppIcon.icns` via `scripts/generate_icon.swift` and `iconutil`.
3. Packages `dist/Monitor Control Sync.app` with `Resources/Info.plist` (`LSUIElement = true`).
4. Ad-hoc signs the bundle (`codesign --force --deep --sign -`) and installs it to `/Applications/Monitor Control Sync.app`.

On first launch from `/Applications`, Monitor Control Sync registers itself in **System Settings → General → Login Items** so it starts automatically on login.

### First-run setup

On first launch, Monitor Control Sync opens a four-step **setup wizard**, styled like Harness Sync's onboarding. It reopens by itself, on the step that needs attention, whenever something it depends on goes missing (for example Accessibility access after an update, or MonitorControl's own sync being turned back on). You can open it any time from **Setup…** in the menu.

<p align="center">
  <img src="docs/images/setup_welcome.png" width="420" alt="Monitor Control Sync setup: welcome step" />
  <img src="docs/images/setup_monitorcontrol.png" width="420" alt="Monitor Control Sync setup: MonitorControl companion settings" />
</p>

1. **Welcome**: what the app does.
2. **Fill laptop windows on connect?** Your choice, off by default. If you turn it on, the step asks for **Accessibility access**, clearing any stale permission entry first.
3. **Works alongside MonitorControl** (if installed): one-click **Turn Off** for its "Sync brightness" (required) and combined dimming (recommended; stops it rewriting the monitor's colors on connect). MonitorControl restarts briefly to apply a change.
4. **You're all set**: Start at Login and Smooth True Tone on Connect.

> [!TIP]
> Using MonitorControl too? [Turn off its brightness sync](#️-turn-off-monitorcontrols-sync-brightness-option) after installing.

---

## 🧭 How Syncing Works

| Scenario | Behavior |
| :--- | :--- |
| **Both displays connected, user adjusts laptop** | Updates `lastBrightness`, syncs external display to the same macOS UI slider value (`0.0–1.0`). |
| **Both displays connected, user adjusts monitor** | Updates `lastBrightness`, syncs MacBook built-in display to match. |
| **Undock → adjust laptop → reconnect monitor** | Retains laptop's latest brightness and applies it to the external display across `[0.35s, 0.9s, 1.8s, 3.0s, 4.5s]` verification checks. |
| **Clamshell mode → adjust monitor → open lid** | Applies the monitor's last-set brightness to the MacBook display as soon as the lid opens. |
| **Unplug monitor / switch to battery** | Restores the brightness from just before the unplug (rolling back any dim recorded in the preceding `2s`) and holds it on the MacBook for `5s`, undoing any dim from macOS or other brightness apps. Raising brightness during the hold is respected. |
| **Wake from sleep / startup with monitor attached** | Applies the last brightness to every display (rolling back any fade recorded in the `2s` before sleep) and holds it for `8s`, undoing any late dim from macOS or other brightness apps. |
| **Display fading to off (reading near `0`)** | Never treated as a brightness change: not saved and not synced to the other display. |
| **You change brightness** (keys, Control Center, MonitorControl) | Detected as a quick jump (`>= 0.025` between polls, plus the tail of the same ramp) and synced to the other display instantly, in either direction. |
| **Auto-brightness on the laptop** | Small, slow steps are collected and the monitor is matched **once** after the laptop settles (`1.5s` still, or at most every `5s` during a long ramp), instead of on every step. The laptop's light sensor leads. |
| **Auto-brightness on the monitor** | Both displays keep auto-brightness on. When the monitor's own sensor nudges it away from the laptop, it is pulled back to the laptop's level after it settles; the laptop is not changed. |

### Display Control Backends
1. **Apple `DisplayServices` (`DisplayServices.framework`)**: Used for the MacBook built-in display, Apple Studio Display, Pro Display XDR, and Apple-supported external displays (`DisplayServicesGetBrightness` / `DisplayServicesSetBrightness`).
2. **Apple Silicon DDC/CI Fallback (`IOAVService`)**: Automatically activates for non-Apple external monitors where `DisplayServicesCanChangeBrightness` is `false`, reading and writing VCP `0x10` (Luminance) via `DCPAVServiceProxy` I2C.

---

## 🖥️ Menu Bar Controls

Click the **flashlight + sync** icon in the menu bar to open the popover. It uses the same Paper design system as Harness Sync (white cards, blue accent, green status pills); the designs live in the Paper file *Monitor Control Sync Design*.
- **Synced Brightness Slider**: Drag to adjust both displays simultaneously (`0%–100%`) and update `lastBrightness`.
- **Displays List**: Shows each online controllable display and its live brightness percentage.
- **Auto-Sync Brightness**: Pause or resume automatic syncing without quitting the app.
- **Open at Login**: Enable or disable launch at login via `SMAppService.mainApp`.
- **Fill Laptop Windows on Connect**: Off until you turn it on (the setup wizard asks). About `1.5s` after a monitor connects (and again at `3.5s`), resizes laptop-screen windows to the laptop's usable area: every Brave window, the focused window of the frontmost app, and any window already spanning the full width. Minimized, native full-screen, and dialog windows are left alone. Shows an **Allow Accessibility access…** link until permission is granted.
- **Smooth True Tone on Connect**: On by default; see One-Way True Tone above.
- **Setup… / Sync Now / Quit**: Reopen the setup wizard, force an immediate alignment, or exit the app.

---

## 🏗️ Architecture & Key Symbols

```text
Brightness-Sync/
├── Package.swift
├── Resources/
│   └── Info.plist                  # Accessory app config (LSUIElement = true)
├── Sources/
│   ├── MonitorControlSyncCore/
│   │   ├── Models.swift            # DisplayDescriptor, DisplayStatus, UserDefaultsBrightnessStore
│   │   ├── BrightnessBackend.swift # DisplayServicesBridge, DDCController (IOAVService), MacOSBrightnessBackend
│   │   ├── SyncCoordinator.swift   # Core state machine, connect/wake retries, unplug preservation, drift reconciliation
│   │   └── LoginItemManager.swift  # SMAppService.mainApp wrapper
│   └── MonitorControlSyncApp/
│       ├── MonitorControlSyncApp.swift     # NSApplication accessory delegate, status icon, CGDisplay & IOPS observers
│       ├── PopoverView.swift           # SwiftUI menu bar popover
│       ├── SetupWizardView.swift       # SwiftUI first-run setup wizard + window controller
│       ├── AppSettingsModel.swift      # Live switches + Accessibility/MonitorControl/login state
│       ├── DesignSystem.swift          # Paper design system components + brand mark
│       ├── ScreenshotRenderer.swift    # --render-screenshots <dir> for docs images
│       ├── TrueToneSmoother.swift      # One-way True Tone warm-up when a monitor connects
│       ├── MonitorControlSettings.swift # Reads/changes MonitorControl's companion-relevant settings
│       └── WindowFiller.swift          # Re-fills laptop windows after a monitor connects (Accessibility API)
├── Tests/
│   └── MonitorControlSyncCoreTests/
│       └── SyncCoordinatorTests.swift  # 13 deterministic unit tests with MockBrightnessBackend & TestClock
├── docs/
│   └── images/
│       └── app_icon.png
└── scripts/
    ├── build_app.sh                # Release build, icon generation, ad-hoc signing, /Applications install
    └── generate_icon.swift         # Programmatic macOS .iconset generator
```

---

## 🔒 Privacy & Security

- **100% Local Execution**: Makes zero network requests, collects zero telemetry or analytics, and requires no API keys or accounts.
- **Minimal Local Storage**: Stores only `lastBrightness`, `lastSourceName`, `lastUpdatedAt`, `syncEnabled`, the window-fill toggle, and first-run login-item setup state in `UserDefaults`.
- **Brightness needs no special permissions**: Uses `DisplayServices`, `CoreGraphics` display reconfiguration callbacks, and `IOKit` power/AV services directly.
- **Accessibility only for window filling**: The optional *Fill Laptop Windows on Connect* feature uses the Accessibility API solely to read and set window position and size on the laptop screen. Turn the feature off and the permission is never used.

> [!NOTE]
> Builds from source are ad-hoc signed, so macOS treats each rebuild as a new app and drops its Accessibility permission. After rebuilding, re-enable **Monitor Control Sync** in **System Settings → Privacy & Security → Accessibility**.

---

## ❓ Frequently Asked Questions (FAQ)

<details>
<summary><strong>Does Monitor Control Sync match physical nits or the macOS UI slider?</strong></summary>
<p>It matches the <strong>macOS UI slider position</strong> (<code>0.0–1.0</code> via <code>DisplayServicesGetBrightness</code> / <code>DisplayServicesSetBrightness</code>), so both displays stay at the same slider indentation in Control Center and System Settings.</p>
</details>

<details>
<summary><strong>What if I already use MonitorControl?</strong></summary>
<p>Monitor Control Sync is designed as a companion to MonitorControl. Keep Auto-Sync enabled in Monitor Control Sync and turn <strong>off</strong> MonitorControl's own "Sync brightness changes from Built-in and Apple displays" option (<a href="#️-turn-off-monitorcontrols-sync-brightness-option">steps</a>), so only one app syncs the displays. MonitorControl's keyboard, volume, and per-display controls keep working.</p>
</details>

<details>
<summary><strong>Why does my Studio Display take a moment to sync after plugging in?</strong></summary>
<p>Thunderbolt displays initialize over USB/DisplayServices over 1–4 seconds. Monitor Control Sync runs verification checks up to 4.5 seconds after connect/wake to ensure the monitor settles at your last-set brightness instead of reverting to its pre-sleep value.</p>
</details>

---

## 🤖 AI Agent & Developer Guide

Machine-readable facts for coding agents working in this repository:

- **Build system**: Swift Package Manager (`Package.swift`, Swift tools `6.0`, platform `.macOS(.v14)`). Pure AppKit + Foundation + CoreGraphics + IOKit + ServiceManagement (zero external package dependencies, zero SwiftUI/Testing macro dependency in app targets).
- **Run unit tests**:
  ```bash
  swift test
  # On Command Line Tools setups where TestingMacros isn't auto-resolved:
  swift test -Xswiftc -load-plugin-library -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib
  ```
- **Testability seam**: `SyncCoordinator` accepts injected `BrightnessBackend`, `BrightnessStore`, `now: () -> Date`, and `scheduleAfter: (TimeInterval, @escaping () -> Void) -> Void`, enabling deterministic simulation of connect, disconnect, wake, power-source change, and quantization without touching real hardware.
- **Bundle packaging**: `./scripts/build_app.sh` produces `dist/Monitor Control Sync.app` and installs to `/Applications/Monitor Control Sync.app`.

---

## 📄 License

Licensed under the [MIT License](LICENSE).
