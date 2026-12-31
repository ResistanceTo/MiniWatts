# MiniWatts

**English** · [简体中文](README.zh-Hans.md)

[![Build](https://github.com/ResistanceTo/MiniWatts/actions/workflows/build.yml/badge.svg)](https://github.com/ResistanceTo/MiniWatts/actions/workflows/build.yml)

An iPhone and iPad battery and charging monitor built on Apple's private APIs. It reads the
device's own power-management sensors — the ones iOS uses to run the charge — and shows
what the charger is delivering, how much of it reaches the cell, how much goes to the
device's own load and to conversion loss, and what every temperature sensor in it is doing
while it happens.

| Power | Thermal | Adapter | History |
|:-:|:-:|:-:|:-:|
| <img src="docs/screenshots/power.jpg" width="200" alt="Power"> | <img src="docs/screenshots/thermal.jpg" width="200" alt="Thermal"> | <img src="docs/screenshots/adapter.jpg" width="200" alt="Adapter"> | <img src="docs/screenshots/history.jpg" width="200" alt="History"> |

> **Sideload only.** Private APIs mean this can never be on the App Store — you sign
> and install it yourself. It works offline. The optional precise battery readings feature
> is off by default. It uses the network to reach this device's diagnostics service.
> MiniWatts never uploads readings to a server.

## Install

Download the latest `MiniWatts-unsigned.ipa` from
[Releases](https://github.com/ResistanceTo/MiniWatts/releases) and sign it with your own
Apple ID — [Sideloadly](https://sideloadly.io), [AltStore](https://altstore.io),
[SideStore](https://sidestore.io) and Xcode all do this. A free Apple ID works; the app
then expires after seven days and you re-sign it.

Requires iPhone or iPad, iOS 17 or later.

Or add the source to SideStore or AltStore — including the SideStore bundled with
LiveContainer — and install from there, so new versions show up as updates:

```
https://github.com/ResistanceTo/MiniWatts/releases/latest/download/apps.json
```

LiveContainer cannot run app extensions, so installed inside it MiniWatts has no widget
and no Live Activity.

MiniWatts includes a Home Screen and Lock Screen widget, and a Live Activity while
charging. The widget extension is one more App ID when you sign — a free Apple ID gets
ten a week — and if your signing tool offers to remove extensions, doing so removes the
widget.

## Precise battery readings (optional)

In **Settings → Precise battery readings**, import this device’s file from
[idevice_pair](https://github.com/jkcoxson/idevice_pair) and enable **Read the battery using a pairing file**.
MiniWatts recognises the format, keeps one record and never initiates a new pairing.
Keep your pairing file private.

- **Lockdown** connects directly over this device’s own Wi-Fi address, with no VPN. Keep
  wireless debugging on and stay on a Wi-Fi network with IPv4; it does not work on cellular
  alone. Checked on an iPhone Air with iOS 27.3.1 — other versions may refuse the connection.
- **Remote Pairing** requires a loopback VPN or local gateway that returns the connection
  to this device. MiniWatts discovers the port. Use **Replace pairing file** to switch modes.

After a successful read, Settings shows the time and key count. The battery panel shows
available figures such as remaining mAh, health and cycles. Standard readings remain
available if the connection fails.

## Battery archive

The files come from iOS, and it usually writes them only while **Share iPhone Analytics** is on (Settings → Privacy & Security → Analytics & Improvements; the name varies by device, such as Share iPhone & Watch Analytics). Turning it on also sends diagnostic and usage data to Apple. Allow at least a day for the first file. Some devices may still produce none, or one without battery readings.

Then open **Analytics Data** on the same page (**View Analytics Logs** on newer iOS), search for `Analytics-` and choose an `Analytics-…` report from this device. Crash and resource reports with other names, such as `ExcUserFault_…` or `….cpu_resource-…`, hold no battery readings. Open the report with MiniWatts through the share sheet if offered, or save it to Files and use **Import logs** in **History → Battery archive** to select one or more reports. The **Import Battery Logs** Shortcuts action accepts files and returns an import summary.

Reports are merged by the day they cover, usually the day before the one in the filename. Select a date for the reported capacity, cycle count, cell resistance, daily level range and any saved charges started on that date. Explore trends, share a CSV, remove a day or clear the archive separately from charge history. Only dates, times and selected battery readings are stored locally. MiniWatts does not scan the system log directory or keep the source files. Import only this device's reports. Model information can be absent and two devices of the same model cannot be distinguished.

Use uncompressed, newline-delimited JSON logs up to 128 MiB each. Files without a report date or battery readings are skipped. Fields and scales vary. Cell resistance is separate from charging path resistance, and diagnostic flags cannot verify battery authenticity. On iPhone, Settings → Battery energy offers an optional estimate from the latest full charge capacity at 3.87 V. Importing a report never changes the setting.

## What it can't do

Sensor names, scales and even which sensors exist differ by device model, and none of
it is documented. This build was written and verified on an iPhone Air; on another
model a reading can be missing or mean something other than its name suggests.
Impossible values — a charge IC at −9199 °C, which someone really did see — stay in Raw
data for diagnosis but are left out of derived temperatures; a wrong value that looks
plausible cannot be caught that way.
Please report anything surprising with your model identifier.

Without pairing, MiniWatts can only show what iOS gives a sandboxed app. Battery health and cycle count are
filtered out of the registry; accessory batteries (Watch, AirPods) come back empty;
wireless charging exposes no input current, so on MagSafe you only see what reaches the
cell; discharge power has no sensor and is estimated from the percentage. Charging holds
can only be inferred, and the app labels them `inferred` when that is what happened.

For wired charging, the live input number is measured at the phone's USB-C rail
(`VQ0u × IQ0u`). The adapter's advertised watts are a negotiated ceiling, while a wall
meter includes the adapter and cable losses, so those figures describe different points
in the power path and should not be expected to match.

Widgets refresh when iOS decides to, usually every 15 to 60 minutes, and each one shows
when its numbers were taken. The Live Activity only updates while MiniWatts is open;
in the background iOS may stop it, and it then shows the reading as paused. Neither can be
made to update once a second — that budget is the system's to spend, not the app's.

For a reading that does move once a second while you are in another app, open the
floating meter from Settings: a small Picture in Picture window that keeps MiniWatts
running, so it also records the charge with the screen locked. It costs battery, and
you close it yourself. It plays no sound. The app declares audio playback for two
reasons: Picture in Picture is a video feature, and *Keep running in the background while
charging*, off by default in Settings, plays silence to stay awake.

## Build

Xcode 26 or later, iOS 17 deployment target. The paired battery reader is a Rust static
library, so a device build also needs [rustup](https://rustup.rs) and the iOS target; the
simulator build does not.

```bash
rustup target add aarch64-apple-ios
./RemoteBattery/build-ios.sh                       # before Xcode, and after Rust changes
```

`build-ipa.sh` builds the library itself:

```bash
./scripts/build-ipa.sh                             # unsigned, what Releases ships
TEAM_ID=ABCDE12345 ./scripts/build-ipa.sh signed   # signed, for your own device
```

The tests need no device. They run on the Mac, and in CI before anything is built:

```bash
./scripts/test.sh
```

[`CLAUDE.md`](CLAUDE.md) is the engineering notebook: which APIs the sandbox blocks and
how that was established, what each sensor turned out to be, and the Swift 6 isolation
traps this project has already fallen into.

## Licence

Apache 2.0 — see [LICENSE](LICENSE). The method for reading the PMU is derived from
[ios-charging-monitor](https://github.com/gregsramblings/ios-charging-monitor) (MIT);
`BatteryCenterBridge` owes two details to [Batsie](https://github.com/leptos-null/Batsie).
Both are credited in [NOTICE](NOTICE), which carries the upstream MIT notice.

Private APIs can change or disappear in any iOS update.
