# 🔦 Monitor Control Sync

macOS menu bar app (formerly Brightness Sync) that syncs your MacBook and external monitor to the last brightness you set, without dimming on unplug.

<img src="docs/images/app_icon.png" alt="Monitor Control Sync app icon" width="128" height="128">

## What it does

- **Last-set-wins sync:** Change brightness on either screen with keys, Control Center, or MonitorControl, and the other screen matches it.
- **Instant sync on connect and wake:** Plug in a monitor, wake from sleep, or open the lid, and both screens jump to your last brightness.
- **No dimming on unplug:** Stops macOS from dimming your MacBook screen when you unplug a Thunderbolt monitor or charger.
- **Works with auto-brightness:** Lets small automatic adjustments settle instead of fighting your laptop's light sensor, and keeps brightness steady when macOS toggles adaptive EDR brightness on PROLED XDR displays.
- **One-way True Tone warm-up:** Prevents Apple Studio Display color flicker when its USB sensor wakes up in stages.
- **Fill laptop windows on connect:** Optionally stretches laptop windows across the empty Dock gap when the Dock moves to your monitor.
- **100% private and local:** Runs silently in your menu bar with zero network requests, accounts, or telemetry.

## Who it's for

MacBook users with an external monitor (Apple Studio Display, Pro Display XDR, or DDC/CI display) who want one shared brightness level and work alongside MonitorControl.

## Install

Build and install from source on your Mac:

```bash
git clone https://github.com/0xCosmosly/brightness-sync.git
```

```bash
cd brightness-sync && chmod +x scripts/build_app.sh && ./scripts/build_app.sh
```

```bash
open "/Applications/Monitor Control Sync.app"
```

## How to use

1. Follow the 4-step setup wizard on first launch.
2. If you use **MonitorControl**, click **Turn Off** on its built-in **Sync brightness** setting so the two apps don't fight.
3. Click the **flashlight + sync** icon in your menu bar anytime to drag the shared slider, pause sync, or run **Sync Now**.

<img src="docs/images/setup_welcome.png" alt="Monitor Control Sync welcome screen showing brightness sync features" width="480">

<img src="docs/images/setup_monitorcontrol.png" alt="Monitor Control Sync setup wizard showing MonitorControl companion settings" width="480">

## Requirements

- **macOS 14.0 (Sonoma)** or newer (tested on Apple Silicon)
- **Xcode Command Line Tools** (`swift`, `codesign`, `iconutil`) to build from source
- **Optional:** [MonitorControl](https://github.com/MonitorControl/MonitorControl) for keyboard keys and volume OSD on third-party displays
- **Optional:** Accessibility permission only if you turn on **Fill Laptop Windows on Connect** (macOS 27.3+ calls this **System & App Protection Override**; choose **Choose Apps** and pick only the apps you want filled, such as Brave Browser)

## FAQ

**Does this match physical nits or the macOS brightness slider?**
It matches the macOS UI slider (`0.0–1.0` via `DisplayServices`), so both screens sit at the same bar level in Control Center.

**Can I keep using MonitorControl?**
Yes. Turn off MonitorControl's **Sync brightness changes** option in its General tab (the setup wizard does this in one click).

**Why does my Studio Display take a couple seconds after plugging in?**
Thunderbolt monitors initialize over USB for 1–4 seconds. The app re-checks up to `4.5s` after connect so your brightness sticks.

**Why does macOS 27.3+ show a scary “System & App Protection Override” warning?**
macOS bundles window control into one broad permission. Do not pick **Override System Protections**: in **System Settings → Privacy & Security → System & App Protection Override**, add Monitor Control Sync, click **Choose Apps**, select **Brave Browser** (and any other apps you want filled), and set it to **At Any Time**. Monitor Control Sync checks each app before resizing it and leaves unchosen apps alone.

**Why did Accessibility permission reset after rebuilding?**
Source builds are ad-hoc signed, so macOS sees each rebuild as a new app. Re-enable it in **System Settings → Privacy & Security → Accessibility** (macOS 27.3+: **System & App Protection Override**, then choose **Choose Apps** and pick only Brave Browser).

## For AI agents

- **What this is:** Native Swift 6 macOS menu bar app (`AppKit` + `SwiftUI`) for bidirectional display brightness syncing and DDC/CI (`IOAVService`) fallback.
- **Build and install:** `./scripts/build_app.sh` (builds release binary, generates `AppIcon.icns`, ad-hoc signs, installs to `/Applications/Monitor Control Sync.app`)
- **Test:** `swift test` (28 deterministic tests using `MockBrightnessBackend` and `TestClock` — touches no real displays)
- **Entry point:** `Sources/MonitorControlSyncApp/MonitorControlSyncApp.swift` (`MonitorControlSyncMain`)
- **Main files:** `Sources/MonitorControlSyncCore/SyncCoordinator.swift` (sync state machine), `Sources/MonitorControlSyncCore/BrightnessBackend.swift` (`DisplayServices` + `IOAVService` DDC/CI), `Sources/MonitorControlSyncApp/PopoverView.swift` & `SetupWizardView.swift` (Paper UI), `Sources/MonitorControlSyncApp/WindowFiller.swift` & `TrueToneSmoother.swift`
- **Don't change:** Bundle ID `io.github.0xcosmosly.MonitorControlSync` in `Resources/Info.plist`, or `LSUIElement = true`.

## License

MIT — see [LICENSE](LICENSE).
