# MiniWatts

Sideload-only iPhone battery instrument. Private APIs; never App Store safe.

The method for reading the PMU — dlsym'd IOKit, `IOHIDEventSystemClient` on usage
pages `0xff08` and `0xff00` — and the first version of the *Verified blocked* list
below are taken from
[ios-charging-monitor](https://github.com/gregsramblings/ios-charging-monitor)
(ChargeSpeed, MIT). What is built on that is this project's own: the five screens,
the thermal zone mapping, the USB-PD inspector, the energy integration and session
history, and everything under *Sensor notes*, which the blocked list has since grown
by several entries.

## Build and run

- Plain Xcode project, no XcodeGen, no packages. Every folder below is a
  `PBXFileSystemSynchronizedRootGroup`: new files join its targets automatically, do not
  edit the pbxproj.
- iOS 17 deployment target, **Swift 6** language mode, Xcode 26+ required
  (`nonisolated` on type and extension declarations is Swift 6.2).
- `./scripts/test.sh` — every test that needs no device, and exactly what CI runs: the
  `MiniWattsTests` target (`Core/` and `Shared/` on macOS, Swift Testing, no host app), the
  Rust tests, and the Swift-to-Rust import test. See *Tests*.
- `./scripts/build-ipa.sh` — unsigned ipa, the distributable one; runs
  `verify-clean.sh` on itself and fails if the artifact carries identifying data.
- `TEAM_ID=… ./scripts/build-ipa.sh signed` — for your own device. No default team
  lives in this repo; `DEVELOPMENT_TEAM` is empty in the pbxproj and Xcode will
  write yours back into it if you pick one in the UI. Do not commit that.
- `./scripts/check-strings.py`, after `build-ipa.sh` — compares both string catalogs with
  what the compiler extracted. See *Localization*.
- `.github/workflows/build.yml` tests, builds, verifies and (on a `v*` tag) releases. Only
  the release job may write to the repository; the ones that build run every dependency's
  build script. CI pins an older Xcode than a development Mac usually runs, and the two
  compilers disagree: v1.3.0's first tag failed on a Swift 6 sending error that Xcode 27
  accepted and CI's Xcode 26.6 did not. A clean local build is not enough — run the workflow by
  hand (`gh workflow run build.yml --ref master`) and tag only once it is green.
- The simulator reads the **Mac's** battery through IOKit and has no HID sensors:
  fine for layout and for the adapter/PD panels, useless for anything sensor-driven.
- Run the simulator slimmed when memory is short:
  [simslim](https://github.com/mobai-app/simslim) stops the system services an app does not
  need. `simslim auto <UDID>` starts one in place of `simctl boot`; add `--no-reboot` for one
  already running, never in the middle of a test. An iPhone Air simulator went from 2.27 GB
  to 1.04 GB, its apps and their data untouched. MiniWatts runs on it as before, and the two
  services it needs, `liveactivitiesd` and `chronod`, start when it asks for them. They stop
  again 30 s after they were last used, so for work on the widget, the live activity or the
  Shortcuts action use `--except widgets`: that category also holds `linkd`, which indexes
  App Intents. `simslim off <UDID>` restores it, with a reboot. `./scripts/test.sh` needs no
  simulator at all.

## Layout

Four source folders, by who compiles them:

| Folder | Compiled into | Holds |
| --- | --- | --- |
| `Shared/` | app, widget, tests | reading the sensors, `PowerSnapshot`, what a glance shows |
| `Core/` | app, tests | everything worked out from snapshots, history, pairing, probes |
| `MiniWatts/` | app | SwiftUI, and whatever needs UIKit, AVKit or ActivityKit |
| `Widget/` | widget | the extension's views |

So a decision goes in `Core/`, where a test can reach it, and a view only words and
colours it. Keep `Shared/` free of copy the widget does not show: its strings are extracted
into the widget's catalog as well.

- `Shared/Sensors/` — the readers. `DynamicLibrary` (dlopen/dlsym), `IORegistry`,
  `IOKitBattery` (registry entry + powerd), `HIDSensors` (`IOHIDEventSystemClient`, one
  client per process), and `SnapshotReader`, which owns both and is the one way a process
  reads anything. `SensorCatalog` sorts a name into a zone by whole-word keyword, never
  exactly. `PairedReading` is a registry entry from the pairing file and how it is merged.
- `Shared/Snapshot/` — `PowerSnapshot` merges all sources. Everything derived is resolved
  **once, in `init`, and stored** — it used to be computed per access, which meant a body
  asking for the battery temperature four times did four linear scans, and the USB-PD menu
  was decoded and sorted again by every property that looked at it. Its parts are types of
  their own: `PowerRails`, `TemperatureSummary`, `BatteryGauge` (the registry entry),
  `PowerAdapter` with `PDProfile`; `PowerSnapshot+InputPath` has the single-sample cable
  figures. `RawProperties` wraps every raw dictionary and is the only `@unchecked Sendable`
  claim made about them.
- `Shared/Reading/` — `ChargeReading` and its wording, the live activity's and the widget
  file's payloads.
- `Core/Monitor/` — `PowerMonitor` (`@Observable`, 1 s tick) feeds each snapshot through
  the types below in order and publishes what comes out; it holds no rules of its own
  beyond that order. `SensorProbe` is the actor that owns the process's `SnapshotReader`
  and does every read off the main actor: the tick, the Shortcuts action and Raw data's
  inventory all queue on it, so the one HID client is never used twice at once.
  `AppSettings` has every preference and its storage key.
- `Core/Estimates/` — what several snapshots say together: `LevelRateEstimator` and
  `GaugeRateEstimator` (one `ChargeRate` each; the gauge's wins), `ChargeForecast`,
  `LevelRateCheck`, `ChargeHoldFilter`, `PathResistanceMeter`, `TrapezoidIntegral`; and what
  one snapshot means: `ChargePathDiagnosis`, `InputShortfall`, `DashboardFigures`,
  `PackEnergy`.
- `Core/History/` — `SessionRecorder` turns ticks into a `ChargeSession`, `ChargeHistory`
  (`@Observable`) keeps the finished ones, `SessionStore` puts both on disk. `ChartSeries`
  and `Sparkline` are what the charts draw.
- `Core/Archive/`, `Core/Pairing/`, `Core/Probes/` (BatteryCenter and the accessory
  registry), `Core/Glances/` (when the live activity, the widget file and the keep-alive
  act, and `ReadingMetric`, the readings a glance or a shortcut can ask for),
  `Core/Support/` (`JSONFile`, `RawDataReport`, the parsers of what is typed).
- `MiniWatts/App/` — the entry point and the tabs. `Design/` — palette, components, page
  layout, charts. `Features/` — one folder per tab, plus Settings, Raw data and `Common/`.
  `Glances/` — the floating meter, the live activity, the widget publisher and the
  keep-alive, all driven by `GlanceCoordinator`. `Shortcuts/`.
- `RemoteBattery/` — the Rust library behind the pairing file.

`PowerMonitor` owns the one `RemoteBattery` and the one `SensorProbe`; nothing is a
singleton. `headline` lives on the monitor rather than on the snapshot: it is
`ChargeReading`'s answer plus one fallback, the rate estimate, which is derived across
several snapshots and so is not a snapshot's to give.

Raw data is reached from the bottom of Settings, not the main toolbar. It ships in release
builds: its probes answer questions only hardware this project does not have can answer,
and those answers arrive as dumps from people running the release. Nothing it reads may be
gated on `#if DEBUG` — `PowerMonitor.powerSources` was, and its panel reported no power
sources in every release build.

## Tests

`Tests/` is compiled together with `Core/` and `Shared/` into one macOS bundle, so there is
no module to import and nothing to list. It must stay free of hardware: no test creates an
`IOKitBattery`, `HIDSensors`, `RemoteBattery` or `PowerMonitor`. `PAIRED_BATTERY` is set for
the iphoneos SDK alone, so everything about the Rust library compiles away there, as it does
in the simulator; `RemoteBattery/swift-tests/` is the one program that links it.

A rule measured on a device belongs in a test with the figures it was measured with.

## Swift 6 isolation

The project sets `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, so everything is
main-actor isolated unless it says otherwise. Consequences that have already bitten:

- **`Theme.swift` must stay `nonisolated`.** `Color.mw` builds a `UIColor` with a
  trait-resolution closure, and UIKit calls that from whatever thread is resolving a
  dynamic colour while rendering. Under Swift 6 the compiler inserts an executor
  check there, and the app **traps on the first frame that paints a gradient**. It
  compiles fine either way — this is a runtime crash, not a build error.
- `Core/` and `Shared/` are `nonisolated`: there is no UI in them, and nonisolated
  protocol requirements (`Shape`, `Layout`, `Identifiable`, `Codable`) cannot be
  witnessed by main-actor-isolated members. The `@Observable` classes stay on the main
  actor — `PowerMonitor`, `ThermalMonitor`, `ChargeHistory`, `AppSettings`,
  `BatteryArchive`. In `Shared/` write `nonisolated` out: the widget target has no default
  isolation, so leaving it off compiles there and means something else in the app.
- `deinit` is nonisolated in Swift 6 and cannot touch isolated stored properties.
  `ThermalMonitor` therefore has no notification observers to tear down; it is
  polled from the one-second tick instead, which costs nothing and covers the same
  ground (nothing observes a change made while the app is suspended anyway).

## Sessions and the app lifecycle

A charge session ends when the **charger is unplugged**, not when the app leaves the
foreground. What makes that work is easy to undo by accident:

- The app's phase is the whole app's, not a window's: `GlanceCoordinator` listens for
  UIKit's *did become active* and *did enter background*. `scenePhase` in a view is that
  window's phase, and on an iPad with two windows open, closing one paused the monitor
  under the other. *Inactive* is ignored: it fires for a pulled-down Control Center, the app
  switcher, an incoming call and the screen locking, and when it ended the session an
  overnight charge was recorded as a scatter of two-minute fragments.
- `SessionRecorder` dates the end from the last tick that actually saw a charger, not from
  now. Unplug while the app is suspended and the first tick after it wakes is the first
  that knows; `.now` there would stretch the session across however long the app was away.
- After a hole of more than ten seconds the recorder looks at what is plugged in. A charger
  that names itself differently, or a level more than five points lower, is another charge:
  the session is closed where it was last seen and a new one begins.
- The level, the adapter's name and the wireless flag are all filled in when they first
  appear. On the tick that sees a charger its sensors are not listed yet.
- Settings has *keep the screen on while charging*, default on, applied by
  `GlanceCoordinator` (`isIdleTimerDisabled`) while the app is in front and a charger is
  connected. Sensors can only be read while the app runs, so without it the screen locks
  and a full charge can never be recorded. The other ways to keep the tick alive are the
  floating meter and the background keep-alive, which run through a locked screen.

**The history is two files**, `charge-sessions.json` for the finished sessions and
`charge-session-open.json` for the one in progress. A charge is saved every thirty seconds
and only the open session has changed; in one file, sixty sessions × 1,500 samples —
15 MB, a third of a second to encode on an M-series Mac — were written out each time. The
order matters when a session ends: into the history first, out of the open file second, and
a copy found in both is dropped on load. An open session inside the old single file is
still closed and kept. `SessionStore` works on its own serial queue, coalescing bursts.

`ChargeHistory` writes nothing until `isLoaded`. A file that cannot be *decoded* is moved
aside (`JSONFile`, which the battery archive uses too). One that cannot be *read* leaves
`isLoaded` false: the history stays as it is on disk, Raw data says why, and the next
`start()` tries again. Reading that as "no file yet" would have replaced the history with
an empty one.

## Localization

UI copy is in a String Catalog. Slots are typed by what they actually carry:

| Kind | Type | Examples |
| --- | --- | --- |
| Always copy | `LocalizedStringResource` | `Panel.title`, `Metric.caption`, `EmptyNote.text`, `DetailRow.label` |
| Always a measurement | `String` | `Metric.value`/`unit`, `BarRow.detail` |
| Either, decided per call | `Text` | `Panel.trailing`, `Pill.text`, `BarRow.title`/`subtitle`, `Metric.footnote` |

**`Text(someString)` is the non-localising overload.** Passing a `String` variable
where copy was meant does not just skip translation at runtime — the extractor has
nothing to extract either, so the string never reaches the catalog and nothing ever
flags it. That is how 49 user-visible strings were silently English-only after the
project had supposedly been localised: every `DetailRow` label, the five sentences of
`AdapterView.headroomReason`, the live-rail names, the session fallback titles, and
the Left/Right/Case/Internal/Wired/Wireless strings that `BatteryCenterBridge` used to
build in English inside the model. If a slot carries copy, type it
`LocalizedStringResource` or `Text` — never `String`. `DetailRow` has two initialisers
for exactly this: `label:` for copy, `rawLabel:` for an IOKit key.

`Text("…")` is extracted, `Text(verbatim:)` is not. The mixed slots exist because a
panel header reads `12 sensors` on one screen and `iPhone17,2` on the next, and a
hardware name must never reach the catalog as a lookup key. `SensorCatalog.label(for:)`
returns `LocalizedStringResource?` — nil means "show the raw sensor name".

Numbers become text in `Formatting` and `TemperatureDisplayUnit` and nowhere else. Both
follow the region's decimal separator, and both write a nil as the dash. The raw dump, a
sensor's `formatted` value and the exclusion reasons keep a point everywhere, so that dumps
from different regions can be compared. `Formatting.duration` still hardcodes h/m/s.

**A literal `%` in a string with an interpolation is keyed as `%%`.** `"…past 80%, …
\(x)"` is extracted and looked up as `…past 80%%, …`; a key that stores it with one `%`
never matches and the string shows in English. Adapter's one-sample resistance note was
like that for several releases. A string with no interpolation keeps its single `%` (`To 80%`).
`xcodebuild` does not sync the catalog, Xcode's IDE build does, so a missing key passes
every build: all of Raw data was English on a Chinese phone for several releases that way.
`scripts/check-strings.py` reads the `.stringsdata` files of the last `build-ipa.sh` and
fails on a key that is missing, untranslated or unused. CI runs it. It wants the device
build, because the simulator leaves out the pairing code.

## Verified blocked (don't retry)

**Sandbox, iOS 26/27.** `IOPMPowerSource` registry keys beyond `BatteryInstalled`/
`ExternalConnected`; `IOReport`; `IOPMCopyBatteryInfo`; `IOPSCopyChargeStatus`,
`IOPSCopyBatteryLevelLimits`, `IOPSCopyPowerSourcesInfoPrecise` (all
`kIOReturnNotPrivileged`); PowerUI XPC (Optimized Charging, charge limit); powerd
`Time to Empty` (always 0); powerd `Time to Full Charge` (−1 while charging in both
iOS 27 dumps taken on a charger, #14 and #16 — hence `ChargeForecast`).

**Nothing about the charger's identity, and nothing about the cable.** Raw data has
a probe button for this (`AccessoryProbe`); re-run it on a new iOS rather than
deriving any of it again. On iOS 27 / iPhone18,4:

- **The registry nodes are all there.** `IOServiceMatching("IOAccessoryManager")`
  matches `IOAccessoryDock0PinBuiltin · Port-MagSafe` and
  `AppleHPMInterfaceType15 · Port-USB-C`; `IOAccessoryPort` matches
  `IOAccessoryPortUSB`; `IOPortTransportStateCC · CC` and
  `IOPortTransportComponentCCUSBPDSOP · SOP` both exist. This is the same driver
  family WhatCable reads on macOS, under slightly different type numbers.
- **Every property is filtered away.** `IORegistryEntryCreateCFProperties`
  *succeeds* — no `kIOReturn` at all — and returns `IOClass` alone on the three
  `IOAccessory*` nodes and an empty dictionary on the two transport nodes. All 39
  targeted per-key reads on all five services returned nothing: the whole
  `IOAccessoryUSB*` family (connect type, charging voltage, current limit),
  `IOAccessoryAccessoryManufacturer`/`Name`/`ModelNumber`/`SerialNumber`, the power
  modes, `IOAccessoryDigitalID`, and `Metadata` / `Vendor ID (SOP1)` /
  `Product ID (SOP1)` on the transport nodes.
- **`libIOAccessoryManager.dylib` loads and still exports all sixteen getters**, and
  they are useless anyway. Disassembling it shows they are built on exactly the two
  calls above: `IOAccessoryManagerGetUSBChargingVoltage` is one
  `IORegistryEntryCreateCFProperty("IOAccessoryUSBChargingVoltage")` plus
  `CFNumberGetValue`, and `IOAccessoryManagerGetUSBConnectType` is one
  `IORegistryEntryCreateCFProperties` plus two dictionary lookups. They can only
  return the same nothing, so do not go guessing their signatures.
- `IOPortFeaturePowerSource`, where macOS keeps the PDO list, does not exist on iOS.
  The profile menu arrives through `IOPSCopyExternalPowerAdapterDetails` instead.

**The cable's e-marker is not hidden — it is never read.**
`IOPortTransportComponentCCUSBPDSOPp` matches **no service**, while `…SOP` matches
one. SOP is the port partner, which is the charger; SOP′ is the cable. Only the port
that sources VCONN can talk to a cable plug, and while charging the phone is the
sink — the charger is the one that reads the cable, and it trims the `UsbHvcMenu` it
advertises to what the cable supports. macOS creates the SOP′ node only when it
needs the cable's rating (above 3 A, or Thunderbolt), so on a Mac charging over a
plain USB-C cable that node is absent too. Nothing about cable identity is reachable
on a phone at any privilege level, because the conversation does not happen there.
What is left is the cable's *effect*: the advertised menu against the charger's
rating, and the port voltage against the current through it — see `PathResistanceMeter`.

**Accessory battery levels are gone.** `BatteryCenter.framework` still loads from a
normal sandbox and `BCBatteryDeviceController` still exists, but:

- `+sharedInstance` **no longer exists** on iOS 26+ — the selector is not even in the
  framework binary. The controller is allocated with `+new` now, and
  `-addBatteryDeviceObserver:queue:` (protocol `BCBatteryDeviceObserving`, callback
  `connectedDevicesDidChange:`) is what starts collection.
- Even then `connectedDevices` returns an empty array, while the system Batteries
  widget shows the same devices. The console says it plainly:
  `(<_BCPowerSourceController: …>) Failed to obtain power sources info`. The
  controller's XPC to powerd is denied; it fails quietly and returns nothing.
- There is no public API either. Apple Watch is reachable only by shipping a
  watchOS companion app and sending `WKInterfaceDevice.batteryLevel` over
  `WatchConnectivity`. AirPods have no route at all — CoreBluetooth's standard
  Battery Service is not exposed by them, and ExternalAccessory is MFi-only.

The Devices tab therefore shows this iPhone and a placeholder. The card-rendering
code is still there and lights up if BatteryCenter ever answers again.

**No wireless input current.** Enumerating all 75 HID services on an iPhone 17 finds
eleven sensors on usage page `0xff08` and no `IQ1u` — the charge IC exposes the coil
voltage (`Charger VQ1u`) and nothing to multiply it by. Wireless input power cannot
be measured. The dial falls back to the battery-side figure and says "into battery".

**The adapter's voltage and current are a ceiling, not a reading.** Two MagSafe
samples minutes apart both reported `AdapterVoltage 6800` × `Current 661` while the
current into the cell fell from 0.76 A to 0.51 A; over USB-C the same pair equals the
`UsbHvcMenu` profile's `MaxVoltage` × `MaxCurrent` exactly (5 V × 3 A) while the phone
drew 3.9 W. Use it for the rating, never for live draw.

**An AVS profile is listed like a fixed one, by its top voltage.** An iPhone 18 Pro on an
SPR AVS charger (PR #38) listed 5, 9, 12, 15 and 20 V and then a second `20000 × 3000`,
with `UsbHvcHvcIndex` on that last one, `AdapterVoltage` 18000, `Current` 3000 and 17.52 V
at the port. Nothing in the entry marks it, so `PDProfile.parse` goes by the order USB PD
prescribes — fixed first, rising, one per voltage — and the page marks the result inferred.
Checked by users on an 18 Pro and an iPhone Duo; a 17 Pro, which has no AVS, stays on a
fixed profile. Three things follow:

- `AdapterVoltage` tracks an AVS supply, so `PowerAdapter.contract` takes the adapter's own
  fields before the menu. The two agree on every fixed PD profile in the dumps. The cable
  figures work on AVS: the drop is taken from the voltage in force, and each step starts a
  new fit. `isInputSagging` stays false there, and `mayReadHalfInput` goes by the top of
  the range so the caution does not come and go as the voltage moves.
- The voltage of the moment is not used to *recognise* AVS: an index that changes a tick
  before the voltage would turn a fixed profile into an adjustable one.
- Above 20 V the order starts over, so a 28 V entry after an adjustable one is still
  fixed. That part is the standard's word alone; no iOS menu above 20 V has been seen.

`Tests/Snapshot/PDProfileTests.swift` holds the menus from the issues.

**A `UsbHvcMenu` entry of 65535 mV × 65535 mA is not a fixed profile — most likely an
adjustable one, and most likely PPS, inferred.** An iPhone 18 Pro Max on a 45 W charger
listed five fixed profiles and then two of these (#16). The menu has only `MaxVoltage` and
`MaxCurrent`, which cannot describe a range, and USB PD always puts adjustable supplies
after the fixed ones. `PowerAdapter.profiles` keeps them out;
`unreportedProfileIndices` lists them, and the Adapter page shows them as
"Adjustable · range not reported", marked inferred. When `UsbHvcHvcIndex` points at one
(`isOnUnreportedProfile`), the cable figures refuse — neither the single-sample drop nor
the fit holds on a supply whose voltage the phone moves unseen — and Raw data says so. No
dump has been taken in that state, so what `AdapterVoltage` reads then, and whether the
phone ever selects one, is not known.

**No discharge-current sensor exists.** Discharge power comes from the %-rate estimate
against a pack energy the user sets in Settings. Until they do, `PackEnergy.modelRating`
supplies it for the few models a rating was found for (18 Pro Max 21.75 Wh, 17 Pro Max
19.7 Wh), and 15 Wh otherwise. Keep that table to checked figures: a wrong default is
shown to the user as a number. powerd's `Current Capacity` came in multiples of 5 in all
four iOS 27 dumps in the issues, iPhone 11 included.

## Sensor notes (iPhone 17 / iPhone18,4)

- `PMU tcal` reads exactly 51.8 °C in every sample while its neighbours move several
  degrees. It is a calibration constant. Excluded from anything that ranks sensors by
  heat, still listed in its zone — and that exclusion has to happen at the **grouping**,
  not only at ``hottest`. The zones used to sort their readings by
  value and hand out `.first`, which made `tcal` the SoC zone's representative: the heat
  map showed a permanently red 52° SoC pin while the "Hottest" readout an inch below it,
  which did exclude `tcal`, said 44°. `ZoneTemperatures.representative` is live-only;
  `readings` keeps everything, with constants sorted last.
- **Sensors are identified by SMC key, not name.** Each service's `LocationID` is the
  four-letter SMC key in ASCII (`0x49513075` = `IQ0u`); `SensorReading.key` carries
  it, and Raw data prints it beside the name. Names repeat across keys (`PMU tdie1` is
  both TP1b and TP1l), and **iOS 27 publishes every key through two services** — every
  sensor appears twice in an iPhone 18 Pro Max dump. `SensorReading.mergingCopies`
  averages the copies of a key into one reading, never sums them: ChargeSpeed found one
  service read twice 2 ms apart varies as much as the copies differ, and meters matched
  a single copy at 14–30 W. Everything derived reads the merged list;
  `PowerSnapshot.sensors` stays unedited for Raw data. A service with no key falls back to its name.
- Four separate sensors are all named `gas gauge battery` (ChargeSpeed: TG0B, TG0C, TG0H,
  TG0V; TG0B is the one that runs hot). `SensorReading.id`
  therefore includes the service index — name alone gave `ForEach` duplicate ids.
  `TemperatureSummary.battery` is the median of the live battery-zone
  readings, so one duplicate service reporting a high value cannot become the phone's
  representative battery temperature; the Thermal page names the aggregation and keeps
  every indexed source visible below it. The battery zone's `representative` — the heat
  map's pin and the zone header — is that same median, for the reason `tcal` is excluded
  at the grouping: one screen must not show two battery temperatures. "Hottest" still
  ranks every live sensor, so the high gas-gauge service can lead it, under its own name.
- `Charger QQ0u` (usage 2) and `Charger WQ0u` (usage 3) look like **accumulators**,
  not readings, and stay out of every derived value until that is settled. They sit
  on the USB-C port, so they cannot be the wireless input; and `WQ0u` is not
  instantaneous power (it read 0.726 while `VQ0u × IQ0u` was 3.91 W). Two samples ten
  minutes apart on one connection had both rising monotonically — `QQ0u` 0.817 →
  1.495, `WQ0u` 3.629 → 6.530 — with ΔW/ΔQ = 4.28 against a `VQ0u` of 4.23–4.27 V.
  That ratio is dimensionally volts and lands on the measured rail, which reads as
  Q for charge and W for energy, the physics symbols; it would also explain why `ALS`
  carries the same pair, the convention being general rather than charger-specific.
  Not settled: the units are unknown, the two samples may straddle a replug, and the
  first guess — that Q and W were `I` and `V` scaled by one common factor — was
  falsified by the second sample, the ratios having matched to four digits once and
  then differed by 2.4%. To pin it: sample repeatedly *without* unplugging, check
  ΔQ/Δt against `IQ0u`, and check whether both reset on unplug.
- **Zones match words, and run-together names are split into words.** An iPhone 11 has
  `FrontCameraDie`, `CGRearCam`, `BCMLBSkin`; as one word `frontcameradie` matched
  "front" and was filed as chassis. `SensorCatalog.words(in:)` splits at each change of
  case (front · camera · die) and keeps the whole word too, so nothing that matched before
  stops matching. A capital before a digit does not split: `TQ0d` stays one word. The CPU
  clusters (`pACC …`, `eACC …`), the image processor (`ISP MTR …`), `PMGR` and `AMC ODTS`
  count as SoC: on an iPad Pro and an iPhone 11 they sat under "Other sensors", and a
  53 °C `pACC Temp Sensor0` was missing from the SoC zone.
- Enumerating **all** HID services needs `IOHIDEventSystemClientSetMatching(client, NULL)`.
  An empty matching dictionary matches nothing, which made the debug button look dead.
- `PMU tdie14`–`tdie17` appear in the service list but return NaN; they are skipped.
- **NaN is not the only "nothing here".** Users on other models reported a charge IC at
  −9199.4 °C, and the app drew it on the heat map as a temperature.
  `SensorReading.plausibleCelsius` (−40…150) is applied where `TemperatureSummary` decides
  what counts as a temperature, not in `read()` — the reading stays in `sensors`, which Raw
  data shows unedited, and never reaches a zone, the heat map or a widget.
  The registry's `Temperature` goes through the same check, since its ÷100 scaling is only
  known to hold on the models checked here.
  Only temperature is filtered. Volts and amps do have sentinels — iOS 27 PMU rails
  (`ildo*`, `vbuck*`, `vldo*`) read 14,800–16,450 or below −17,000, an iPad's `vldo*`
  4294.96 — but no derived value reads those rails, and a range tight enough to catch
  them would risk hiding a real rail on an unseen model.
  This catches impossible values, not merely wrong ones: Settings → About and the
  Thermal page both say which model the build was verified on, because a mis-scaled
  reading that still looks plausible cannot be caught in code.
  Two additional model-specific sentinels are guarded at the same boundary: a `tdev`
  value below −10 °C, and a charge-IC die `TQ<n>d` above 85 °C without a matching warm
  `TQ<n>j` junction on the same rail — any rail, since an iPad Pro M1 does on `TQ2d`
  what an iPhone 11 does on `TQ0d`. A third: a temperature of exactly 0.0 °C, which an
  iPhone 11 reports for nine switched-off sensors (camera dies, `AMC ODTS`, `TV1s`–`TV5s`). Both remain in Raw data with an exclusion reason, but do not feed the heat
  map, hottest reading or session history.

- **`VQ0u × IQ0u` is not the whole input on every model.** An iPad Pro M1 (iPad13,4)
  showed 6.41 W from the charger beside 16.6 W into the cell; an iPhone 18 Pro Max read
  21.8 W while an inline meter on the same cable read 14.55 V × 2.99 A = 43.5 W — the
  voltage right, the current half, and only in the high-power mode (at 26 W and 14 W the
  two agreed). `IQ0u` evidently sees one of several input paths there; which sensor
  carries the rest is not known, and needs a raw dump taken at full power on that model.
  Until then the snapshot checks the physics: when the cell is receiving more than the
  input sensors account for (over 1.2× and by more than 1.5 W), `inputWatts` is nil and
  the product is kept in `partialInputWatts`. Being nil, it is a missing reading
  everywhere — the dial drops to "into battery", nothing is integrated, no efficiency or
  utilisation is worked out, and the path-resistance figures refuse — and the Power and
  Adapter pages say why. The check cannot catch a short reading on a model whose
  cell-side sensor is also short, or absent.

  **The iPhone 18 Pro is exactly that model.** ChargeSpeed's author measured the onset
  on their own 18 Pro Max: input ramped to ~23 W, sat at `IQ0u` ≈ 1.5 A for ~7 s, read
  30 W for 2 s, then half — and `IQ0B` halved at the same tick. Issue #16's dump after
  v1.5.1 agrees: 21.6 W in, 19.3 W into the cell, so the check above never fires. One
  user reports readings agree again above about 70 %. Two things answer it, neither of
  which changes a number:
  - `PowerSnapshot.mayReadHalfInput` (iPhone19,x, wired, negotiated profile > 30 W) is a
    caution, not a detection: no sensor tells the modes apart, and ChargeSpeed removed a
    "current pinned at half the contract" detector after it nearly fired on an ordinary
    pause. While it holds, the cable figures (`inputPathMilliohms`,
    `inputCurrentUtilisation`, the resistance fit) refuse, since a halved current would
    be blamed on the cable, and the Adapter page shows the caution instead of its
    headroom reason.
  - `LevelRateCheck`, fed by `LevelRateEstimator`, sets the battery level's rise (as watts, against
    the pack energy) beside the integral of the cell sensors' watts over the same
    stretch — the one comparison that does not lean on the sensors being checked. It
    needs a 3 % rise over 90 s, 90 % of it watched; a ratio ≥ 1.6 says the sensors are
    short, 0.7–1.3 agrees, and an agreeing check hides the caution. It is coarse — the
    level is costed at 3.87 V while the sensors use the real ~4.2 V, and a worn pack
    holds less than its rating — so the bands are wide.
  Not verified on an 18 Pro: either the check's ratio there, or that powerd's level
  rises at the rate of the whole charge.

## Widgets and Live Activity

The `WidgetExtension` target lives in `Widget/`: one Home Screen and Lock Screen widget
(`BatteryWidget`) and the charging live activity (`ChargeLiveActivity`). Swift 6 like the
app, but **without** `SWIFT_DEFAULT_ACTOR_ISOLATION`: WidgetKit's providers are
nonisolated, and the extension has no main-actor state to protect.

**Shared code is the `Shared/` folder.** It is a synchronised root group of the app, the
extension and the tests alike, so a file dropped in there is compiled into all three and a
file anywhere else into none of the extension. It used to be a list of ten files in a
`PBXFileSystemSynchronizedBuildFileExceptionSet`, and a new one that was not added there
built in the app and failed in the widget. Keep it free of UI, and of copy the widget does
not show. What an ordinary `ChargeSession` looks like to the widget is worked out on the
app's side, in `Core/Glances/`.

**The extension reads the sensors itself.** `ReadingProbe` runs the app's IOKit and HID code
at every timeline refresh. It keeps a single `SnapshotReader` for the life of the process: a
second HID client in one process reads NaN, and the extension's process can outlive a refresh.
The App Group file the app writes (`WidgetSnapshot`, `group.org.zhaohe.MiniWatts`) is a
fallback plus the last finished charge, and may not exist at all — re-signing tools differ
on whether they carry an App Group entitlement over, and AltStore only grants custom
entitlements to a handful of apps. Everything that reads it treats `nil` as normal.

Not verified on a device when this was written: that `IOHIDEventSystemClient` answers inside
the widget extension's sandbox, and whether the App Group survives Sideloadly, AltStore and
SideStore. A widget that shows the level but never watts means the first did not.

**Refresh is iOS's call.** A timeline asks to be refreshed after 5 minutes when plugged in
and 30 on battery; iOS fits that to a budget of roughly one refresh every 15–60 minutes. The
app calls `WidgetCenter.reloadAllTimelines()` on plugging in, unplugging, a finished
session and a changed temperature unit — requests made by the foreground app do not count against the budget. Every widget
says when its numbers were taken, and whether the extension read them or the app did.

**The live activity is driven by the app alone.** No push updates: those need an APNs server
and a certificate tied to a developer team, and a re-signed copy could never receive them.
So `ChargeActivityController` starts an activity only while the app is in front; sends an
update at most every 5 s and at least every 20 s (`ActivityUpdatePolicy`); gives each update a
stale date 45 s out, so
a suspended app's last reading is shown as paused rather than as current; ends the activity
two minutes after unplugging, or at once if the setting is turned off; and adopts an activity
left over from a killed run instead of starting a second one. All of that needs the app to be
running: unplug while it is suspended, or kill it, and the activity stays up — paused — until
the app runs again. The End button on the activity is the way out: `EndChargeActivityIntent`
is a `LiveActivityIntent`, which iOS performs in the app's process, waking it if needed. It
lives in `ChargeActivityAttributes.swift` because the extension needs the type to draw the
button and that file is already compiled into both targets. Checked on a device: ended with
End while still charging, the activity does not come back when the app is next opened, and
that is accepted as it is. Unplug while the app is suspended and the island greys out and the
Lock Screen says paused, for as long as the app stays suspended; the next time it runs, the
island clears at once and the Lock Screen keeps the final state for two more minutes — the
rule for an ended activity with an `.after` dismissal. `Activity` is not `Sendable`, so
tasks are handed the activity's id and look it up — holding the instance across a `Task` does
not compile under Swift 6. `NSSupportsLiveActivities` is set through `INFOPLIST_KEY_*` on the
app target, like every other Info.plist key.

Its compact presentation can show charging power, SoC temperature, battery temperature or
the hottest sensor, selected in Settings. The expanded and Lock Screen presentations show
that reading large with a caption, the other three on one line beneath it, the charge level
bar and the status / "Since …" footnote. **Height is the constraint:** the Lock Screen gives
an activity about 160 pt, and a first version that stacked each reading as icon, label and
value three lines high came to about 195 pt — the system clipped its top and bottom, ate the
padding, and shrank each cell's text by a different factor.

**The widget has its own colours and its own string catalog.** It does not compile
`Theme.swift`: `Color.mw` wraps a trait-resolution closure, and a widget is archived and drawn
by the system, so `WidgetPalette` resolves against `colorScheme` itself. The hex values and the
temperature steps are data both sides read, `Shared/Support/PaletteValues.swift`.
`Widget/Localizable.xcstrings` holds the widget's copy plus the strings of `Shared/`.

**Packaging.** An extension is a bundle of its own inside `PlugIns/`, with its own executable,
signature directory and debug map. `build-ipa.sh` strips and de-signs every `.appex` as well
as the app, and `verify-clean.sh` looks for signatures and profiles at any depth. The
extension is also one more App ID for whoever installs it: a free Apple ID gets ten a week,
and AltStore offers to drop extensions to stay under that, which drops the widget with them.

## The floating meter

The floating meter puts the live reading in a Picture in Picture window, started by hand from
Settings. It exists because neither glance can show a number that moves while the app
is away: a widget shows what it read at its last timeline reload and iOS grants
roughly one reload every 15 to 60 minutes, and a live activity can only be updated by
a running app — push updates need APNs and a team certificate, which a re-signed build
can never have. Every reload WidgetKit does not charge to the budget comes down to the
same thing (app in the foreground, an active audio or navigation session, a tap on the
widget, WidgetKit developer mode in Settings → Developer). PiP is the one surface the
system keeps alive by itself: it wants frames, so the process runs, and the one-second
tick keeps reading sensors.

- **`UIBackgroundModes = audio` is the price** — see *Performance*. Nothing is ever
  played: the session (`PlaybackSession`, which the background keep-alive holds as well, so
  that neither ends it under the other) is `.playback` with `.mixWithOthers` and carries no audio, and
  `shouldProhibitBackgroundAudioPlayback` returns false, so whatever the phone was
  playing keeps playing.
- **The layer has to be on screen.** `RootView` keeps `FloatingMeterStage` — the host
  for the `AVSampleBufferDisplayLayer` that PiP draws from — 16 × 9 pt at 2 % opacity
  behind the tab bar for the life of the app. The system opens no window for a layer
  that is not in the hierarchy and closes the window when the source goes away, which
  rules out hosting it in the Settings sheet, the obvious place for a preview. Settings
  shows a plain SwiftUI copy of the frame instead.
- **Frames are rendered, not captured.** `ImageRenderer` draws `FloatingMeterFrame`
  at 640 × 360 @1× into a pooled BGRA `CVPixelBuffer`, then a `CMSampleBuffer` tagged
  `DisplayImmediately` — there is no timebase on the layer, each frame is shown when it
  arrives. A failed renderer stays failed until it is flushed and silently swallows
  every frame after, which looks exactly like a frozen reading, so the status is
  checked on the way in. The frame carries a running clock: if the seconds stop, the
  reading behind them stopped too.
- **Frames are painted only while the window is up**, plus one frame at launch to build
  the controller. `ImageRenderer` runs on the main thread — 15–20 ms a frame on an iPhone
  Air — and v1.3.0–v1.4.0 painted every tick for the life of the app, window or not. The
  first fix stopped painting once `isPictureInPicturePossible` came true, and on a device
  it never does while the window is closed, so nothing changed; the gate is "painted
  once" now. `start()` paints a current frame before asking, because an idle layer holds
  whatever it last showed.
- **`controlsStyle = 1`** is undocumented, guarded by a `responds(to:)` check, and the
  reason the window reads as an instrument rather than a paused video: it drops the
  play/pause and skip buttons AVKit otherwise draws over the frame.
- **The controller is built on the first frame, not on the first tap.**
  `isPictureInPicturePossible` is the controller's own answer, so building it inside
  `start()` — which is what the button waits on — is a deadlock: no controller, so the
  window is never reported as available, so the button stays disabled and nothing ever
  builds the controller. The button is now only disabled while a start is in flight,
  a start the system silently ignores (it answers neither the window nor the delegate)
  is reported as `.notReady`, and a `.starting` that is never confirmed times out after
  six seconds.
- **The tick feeds every glance.** `PowerMonitor.onTick` replaced an
  `onChange(of: monitor.snapshot.date)`: SwiftUI stops updating views once the app is
  off screen, which is exactly when the window is the only thing still showing a
  number. `GlanceCoordinator` installs it, and ends every tick on one rule: in the
  background with neither the window nor the keep-alive running, nothing keeps the process
  up, so the monitor is paused and the widget file flushed before iOS suspends it.

Unverified on a device when this was written: that PiP starts from a host that small,
that `IOHIDEventSystemClient` still answers once the app is in the background, and how
often iOS actually asks for a frame.

## Shortcuts

`Shortcuts/GetReadingIntent.swift` is one action, *Get Reading*, asked for in issue #9
for a charging automation: switch a smart plug off when the battery gets hot. Its
parameter is the four readings the live activity offers — same names, same snapshot
fields, so a shortcut and the Dynamic Island agree — plus the charge level, and a
Celsius/Fahrenheit unit that the parameter summary only shows for the temperatures. It
returns `Double?`.

- **No reading is no value — never 0, never the last one.** The automation is a cutoff,
  and a cutoff that is handed 0 when the sensor is silent compares false forever and
  leaves the charger on: it fails open, silently. As no value, Shortcuts' *does not have
  any value* can catch it and cut the power anyway. The exception is charging power
  while unplugged, which is a known 0, not a missing reading.
- **It runs in the app's process, often with no scene.** When MiniWatts is not running,
  iOS launches it in the background to perform the action: no `RootView`, and no tick,
  since the tick only runs in the foreground. So `PowerMonitor.snapshot` is unusable —
  it is as old as the last tick — and the action reads through `readNow()`, which
  re-enumerates the HID services (a charger plugged in while the app was suspended is
  not in the old list) and takes one probe with none of the tick's side effects. Reusing
  `refresh()` would open a one-sample charge session every time an automation ran.
- **It must go through `PowerMonitor` rather than build its own sensors**, because a
  process gets one working HID client and a second reads NaN. `MiniWattsApp.init`
  registers the monitor with `AppDependencyManager`, and the intent takes it through
  `@Dependency`. `init` is the place because it is the one thing that runs on every
  launch, background or not.
- **Isolation.** Marking the struct `nonisolated`, as `EndChargeActivityIntent` is,
  does not compile here: Swift 6.2 rejects `nonisolated` on the `@Parameter` and
  `@Dependency` stored properties ("cannot be applied to mutable stored properties").
  So the struct keeps the default isolation and every protocol requirement is marked
  `nonisolated` instead. The conformance could not be main-actor isolated anyway:
  `AppIntent` refines `Sendable`. The snapshot is built on `SensorProbe` and awaited
  through `monitor.readNow()`; `PowerSnapshot` is `@unchecked Sendable` for that hop
  (its IOKit dictionaries are never mutated after construction).
- The metadata was checked in the built bundle (`Metadata.appintents/extract.actionsdata`):
  discoverable, `openAppWhenRun` false, and the `When` clause over the three
  temperatures. Parameter summaries are localised under `${metric}`-style keys, which
  the Swift string extractor does not emit — those entries were added to the catalog by
  hand.

Checked on a device (iPhone18,4, iOS 27): with MiniWatts swiped away in the app
switcher, running the action from the Shortcuts app returned all five readings. So a
cold background launch — a process that never had a scene — does run
`MiniWattsApp.init`, `@Dependency` resolves, and `IOHIDEventSystemClient` answers. That
is evidence for the floating meter's open question too, not proof of it: there the app
is suspended and kept alive, here it is launched fresh. The case issue #9 is for
passed too: a personal automation on *When power is connected*, with MiniWatts swiped
away and the phone locked, showed the battery temperature in its notification — the
sensors answer while the device is locked.

## Distribution

Releases ship an **unsigned** ipa. A signed one carries a provisioning profile, and
that profile contains the team ID, every developer certificate and **the UDID of
every registered device** — five of them, in the build checked. Never publish one.

**The app source** (SideStore, AltStore, LiveContainer's bundled SideStore) is
`apps.json`, written by `scripts/make-source.py` from the release's ipa and attached to
the release by CI. Users add
`https://github.com/ResistanceTo/MiniWatts/releases/latest/download/apps.json`, which
GitHub redirects to the newest non-prerelease's copy — so the address never changes, beta
tags never reach it, and no bot commits back to master. Version, build, size and privacy
keys are read from the ipa, never typed: AltStore compares them with what it downloads and
refuses to install on any difference. Entitlements are declared empty because the ipa is
unsigned, and the script refuses a signed ipa rather than describe it wrongly. Never add
`marketplaceID`: SideStore takes it for a notarized AltStore PAL source and rejects the
whole source. Icon and screenshots are served from master (`docs/icon.png`, exported
from `MiniWatts/AppIcon.icon` with Icon Composer's `ictool`).

Two things leak build paths into the binary and need two different fixes:

1. Swift writes absolute source paths through debug info and `#file` metadata →
   `-file-prefix-map $PWD=/MiniWatts` (and `-ffile-prefix-map` for C).
2. The linker records every object file's absolute path in the symbol table as
   `N_OSO` debug-map entries, in `__LINKEDIT` → `xcrun strip -S -x`.

`scripts/verify-clean.sh` checks all of it. Verify with a raw byte scan
(`grep -a "/Users/"`, or `nm -pa … | grep " OSO "`), **not** with `strings` and **not**
with Hopper: the paths live in `__LINKEDIT`, which Hopper's Strings view does not show,
so it reports clean while they are still there.

Also note that Xcode 26+ Debug builds put the app's code in `MiniWatts.debug.dylib`
and leave a Previews launcher stub as the main executable — inspecting the wrong file
makes every symbol look absent.

## Performance

An Instruments trace (Core Animation + Time Profiler, Release, device) says the
probes are not the cost:

- IOKit — 45 HID sensors plus the registry, every second — is **0.6 % of CPU**.
- SwiftUI/UIKit/QuartzCore rendering is ~31 %.
- Core Animation commits run at **66/s** for data that changes once a second, and
  take 7.9 % of wall time. Something is always animating.

`Color.mw` builds a **new** `UIColor` with a trait-resolution closure on every call,
and a dynamic `UIColor` compares by identity, so a `Color` produced by calling it in a
view body was a different value every evaluation. `Color.mwTemperature` did exactly
that, which is why `Backdrop`'s `.animation(_:value: glow)` restarted an 0.8 s
full-screen `plusLighter` animation every second on the Thermal tab for a temperature
that had not moved. Every palette entry is now a `static let`; keep it that way.

`MiniWatts/Info.plist` holds the keys that have no build setting: `UIBackgroundModes`,
without which Picture in Picture will not start, and `CFBundleDocumentTypes` with
`UTImportedTypeDeclarations`, which are what offer MiniWatts for an analytics log. The one
exception is the Local Network sentence, which a build setting would repeat for each
configuration.
Everything else in the bundle comes from `GENERATE_INFOPLIST_FILE` plus the
`INFOPLIST_KEY_*` settings, which are merged with the file. Put new keys in
`INFOPLIST_KEY_*`.
The file had been deleted once before, when its only key was
`CADisableMinimumFrameDurationOnPhone` (120 Hz for data that changes once a second),
and Xcode dropped the `INFOPLIST_FILE` setting along with it. Note that the app
folder is synchronised into the target, so the file also needs a membership exception
or it is copied into the bundle as a resource as well — the same exception Xcode
writes for the widget's own `Info.plist`.

`PanelScroll` uses a `LazyVStack` on one column. History puts up to sixty session panels
through it. On two columns a page's panels go through `PanelColumns`, a `Layout`, which is
not lazy: it measures every panel to balance the columns. That is fine for a page of a
dozen panels, all on screen at that width anyway, and is why History asks for `.list`
instead, a two-column `LazyVGrid`.

**A tick must re-run panels, not pages.** An iPhone 15 Pro user reported a hitch once
a second in any scroll, on every tab, charging or not. Average CPU never shows that;
what does is how long the main thread is busy right after each tick. Measured in the
simulator (Debug) with a run-loop observer and Time Profiler, each tick re-ran
`RootView` (it read the snapshot for the idle timer), the page, `PageScaffold` — the
navigation stack, title, toolbar and scroll view — and every panel. It did that on
**every tab that had been visited**, because a `TabView` keeps visited tabs alive and
their observation keeps firing while they are hidden. The sensor read itself was
1–3 ms of the burst. Four tabs visited came to 24 ms of main thread a tick without
scrolling; Power alone, scrolling, 13–18 ms, about half of it inside Swift Charts. At
120 Hz a frame is 8.3 ms. Now only `PageContent`, its panels and `PageBackdrop` re-run,
and only on the tab in front: 7–9 ms in the same run. The rules that keep it there:

- A page reads the monitor only inside the closures it hands `PageScaffold`, never in
  its own body. `glow` is an autoclosure for exactly this.
- `RootView` reads nothing that changes every tick. The idle timer is
  `GlanceCoordinator`'s, from the tick.
- The history is `ChargeHistory`'s, not the monitor's, so that a list of sixty sessions
  depends on the sessions. The panel for the charge in progress reads the monitor by itself.
- `TabPage` decides whether a tab is built from the tab's own appear and disappear.
  Deciding it in `RootView` from the selection had no effect: a hidden tab never gets
  its parent's update, so it kept its page and went on updating it.

**The biggest cost only shows on a device.** On an iPhone Air (iOS 27, Release, Time
Profiler) the main thread was busy about 400 ms of every second while the Power page
scrolled. Most of it was Core Animation commits drawing one SwiftUI layer on the CPU —
`CGDrawingLayer` → `RBInterpolatedDisplayListContents` → `RBMovedDisplayListContents`,
with a gaussian blur, gradients and glyphs inside — redrawn on every scroll frame. The
simulator renders the same content on the GPU and showed none of it. The layer was the
dial's number: its `.numericText()` digit roll, run inside the dial's `.animation` every
second. Found by bisecting a test build that scrolls itself, with switches read from
the launch environment (`xctrace record --env … --launch -- <bundle id>`): with the page
content replaced by plain rows the CPU drawing went to 1 ms/s. Switching off the backdrop,
the dial's shadow, its tick `Canvas` and the live chart, singly or all together, changed
nothing. Switching off the digit roll alone took it from 116–180 ms/s to 11. Readouts
snap now, the dial's included. Two more per-tick costs were measured there: the floating
meter's frame (above) at 15–20 ms, and the sensor read and the rest of `refresh()` at
about 5 ms.

Already removed: `contentTransition(.numericText())` on every readout, the dial's last
(see above), and the heat map's 0.6 s animation, which was retriggered every second on a
`blur` + `plusLighter` layer. The grid `Canvas` is `.drawingGroup()`-rasterised.

Deliberately kept despite the cost, as design decisions: the `Backdrop`'s full-screen
`plusLighter` glow, and `PowerRing`'s `.shadow` on a stroked arc. Both were switched off
in the bisection above and neither moved the main-thread numbers.

**Follow-up: the once-per-second hitch remained in the installed 1.4.0 build.** A
16-second iPhone Air Time Profiler recording of that exact binary, symbolicated
with its matching dSYM, found 15 `PowerMonitor.refresh()` bursts about 1.05–1.13 s
apart. The main thread had roughly 5–6 ms of sampled work per tick inside
`refresh()`, including the synchronous IOKit/HID calls. It then had roughly
40–50 ms of sampled work in the next 150 ms, and kept rendering until about
550 ms after the tick before going nearly idle. The strongest leaf-sample groups
were CoreGraphics, SwiftUICore and AttributeGraph. This recording was on Power;
it does not by itself identify the cost of every other tab. The dial still had
two 0.45 s arc animations on values that change every tick, matching the long
rendering tail. Those animations have now been removed. The shared probe and
snapshot assembly have moved to `SensorProbe`, an actor outside the main actor;
`PowerMonitor` publishes the result on the main actor. Scrolled by hand on a device
after these changes, shipped in v1.4.1: no hitch. Not yet re-recorded with Time
Profiler.

**Off the main thread, a snapshot is still work done once a second for as long as the app
runs**, a night's background charge included. Building one from ninety sensors took about
540 µs, nearly all of it lowercasing and splitting the same ninety names again; with the
names' traits kept (`SensorCatalog.traits`) and the USB-PD menu decoded once it takes
about 60 (release build, M-series Mac, invented readings; not measured on a phone).

## iPad

The target has included the iPad family since v1.5.1 (#13), and lays out as an iPad app
rather than a phone app on a bigger screen (#22).

- **Two columns from 960 pt wide** (`DeviceForm.twoColumnMinimumWidth`; 600 pt on an iPhone Duo, for its inner screen): every iPad in landscape
  and the 13-inch in portrait. Narrower — an 11-inch in portrait, Split View, Slide Over
  — stays one column capped at 760 pt. `PanelColumns` fills in reading order, first
  panels down the left, and splits where the columns come out closest in height. It is
  deliberately not a masonry layout: panel heights change every tick, and "next panel
  into the shorter column" made panels hop columns while the page was being read. The
  split is kept in the layout's cache (`updateCache` is a no-op on purpose — the default
  rebuilds the cache whenever a subview changes, which is every tick) and only moves when
  that gains more than 80 pt. A page with one panel uses the full width.
- **The width comes from a `GeometryReader` around the scroll view, never from the scroll
  view.** The column was pinned with `containerRelativeFrame`, whose container is the scroll
  view, and a scroll view takes its cross-axis width from its content. Under a fixed 760 pt
  cap that loop never showed; with a two-column cap it locked — turned to portrait, the
  page stayed 1,210 pt wide on an 834 pt screen and overflowed both edges, while
  `RootView` had already measured 834. Landscape to portrait and back is the test. The
  reader also has the width on the first layout pass, so a page `TabPage` has just
  rebuilt starts in the right number of columns rather than jumping on every tab switch.
- **`DeviceForm.current`** comes from the model identifier (`iPad…` is `.tablet`), so the
  simulator draws the device it simulates. It picks the heat map's outline and the zone
  positions (`ThermalZone.position(on:)`), and the iPad glyphs on Thermal, Devices and
  Settings. The iPad positions follow the iPad Pro 11-inch, the one iPad a dump came from:
  iFixit's teardown finds its logic board between the two battery cells, so the battery
  glows on both sides (`glowPositions(on:)`) with the SoC and storage down the middle and
  the charge IC by the USB-C port. Other iPads are built differently and the caption says so.
- **The map stays upright** in landscape. It is a legend; turning it would only move the
  pins away from the list they key.
- `SessionDetailView` used to have no width cap at all and ran edge to edge on an iPad; it
  goes through `PanelScroll` now too. Settings is a form sheet on an iPad and keeps its
  single 760 pt column.

Checked in the simulator only (iPad Pro 11-inch M5, iOS 27), with the #13 dump's
temperatures fed in through a temporary hook: the two-column Power and Thermal pages, the
iPad outline, °F throughout. Not on an iPad.

**What the iPad dump (#13, iPad13,4, unplugged) adds and does not.** 151 HID services: a
second PMU (`PMU2 …`, filed as SoC like the first), the Smart Connector's `Orion acc_pwr` /
`ext_vbus`, CPU-cluster and ISP sensors (now SoC, see *Sensor notes*), and `Charger IQ1u`
and `IQ1B` with no `VQ1u`. The input-shortfall case in the same issue — 6.41 W at the port
against 16.6 W into the cell — would fit `IQ1u` carrying the rest of the input, but the
dump was taken on battery, every one of those read 0, and nothing derived reads them. It
needs a dump taken while charging.

## Temperature unit

Settings → Units: Automatic, °C or °F (#25). Every temperature is still measured, stored,
coloured and compared in Celsius — the sentinels, `Color.mwTemperature`, the session file,
the live activity's payload — and converted only where a number is written
(`TemperatureDisplayUnit.number`/`reading`/`value(fromCelsius:)`). Charts plot converted
values so their axes read in the chosen unit. Raw data and the exclusion list stay in °C:
they show what the sensors returned.

- **Automatic** is `TemperatureDisplayUnit.regional`. No API names the unit:
  `Locale.measurementSystem` says `.us` for a US region set to Celsius, and
  `MeasurementFormatter` never converts temperatures at all. A measurement format style with
  `usage: .weather` does follow both the region and the Temperature override (the locale's
  `mu` keyword) — 100 °C formats as 212 in `en_US` and in `zh_CN@mu=fahrenhe`, and as 100 in
  `en_US@mu=celsius`, checked on macOS. Worked out once per launch.
- The app keeps the setting in the standard defaults and mirrors it into the App Group's
  suite; the widget reads the suite and, without an App Group, finds nothing and follows
  the system. The live activity gets the unit in its content state (optional, so an older
  build's state still decodes) and keeps a bare `°` after the number, for width. The
  floating meter gets it in `FloatingMeterData`. Shortcuts' Get Reading has its own unit
  parameter and is not affected.

## Paired battery readings (Lockdown and Remote Pairing)

Optional, off by default. The sandbox's two `IOPMPowerSource` keys are
not the end of it: lockdown's `diagnostics_relay` returns the whole entry (48 keys on
iPhone18,1 / iOS 27.3: `BatteryData.AppleRawCurrentCapacity` in mAh, `Voltage`,
`InstantAmperage`, `CycleCount`, `ChargerData`, `PowerTelemetryData`…), and an app can
reach it on its own phone through a loopback. The observations above are from the
Remote Pairing transport. Direct Lockdown needs no VPN: a plain connect to the phone's own
lockdownd port is refused by the sandbox (`EPERM`), so `LoopbackTcpProvider` reaches it over
`lo0` instead (see below). Verified on hardware (iPhone18,4, iOS 27.3.1): the full
diagnostics_relay session — StartSession, StartService, the service-port TLS, the reads —
runs over that path and returns all 48 keys.

- **Import and selection.** `BatteryPairingFile` reads at most 256 KiB plus one byte
  and uses `mwrp_pairing_kind` to identify an existing idevice_pair record offline.
  Validate before replacing the single record. The stored format selects the transport.
  A successful import says nothing about service availability. Connected requires an
  `IOPMPowerSource` read with fields beyond the local pair. No pairing prompts.
- **Lockdown.** `LocalWiFiAddress` selects a native IPv4 address of this device on a current
  Wi-Fi interface. Rust connects through `LoopbackTcpProvider` (in `loopback.rs`), not idevice's
  `TcpProvider`: the sandbox denies a direct connect to the phone's own lockdownd on 62078,
  so the provider opens an `AF_INET6` dual-stack socket bound to `lo0` (`IPV6_BOUND_IF`) and
  connects to the device's own address as an IPv4-mapped IPv6 destination (`::ffff:a.b.c.d`),
  never `127.0.0.1` — lockdownd on iOS 26.4+ rejects a loopback-sourced peer. The same
  provider serves every port lockdown hands out, so StartService and the diagnostics_relay
  TLS socket ride the same lo0 path. A socket option that cannot be set is an error of its
  own (`setup_error`), never kind `PermissionDenied`: that kind means iOS refused the
  connection, and it pauses automatic retries. The technique is reimplemented from the public
  ldprobe / SideKite description (AGPL; no ldprobe code is used; see `NOTICE`). The RP endpoint, gateway discovery and
  RSD tunnel are never used for this record. If iOS refuses the connection, leave the error
  visible and continue standard sampling. Test with Wi-Fi on and no VPN; a loopback VPN is not
  needed. A network change closes the session only when this device's own address changed:
  the route is lo0, and closing it closes the heartbeat with it. Needs an IPv4 Wi-Fi (or Personal Hotspot `bridge100`, untested) interface — pure
  cellular without a hotspot has no locally deliverable IPv4 and cannot reach lockdownd.
- **Heartbeat.** iOS keeps the services of a network host only while the host holds a
  `com.apple.mobile.heartbeat` connection and answers it. Without one the service connects,
  finishes TLS and is closed before the first reply: "peer closed connection without sending
  TLS close_notify", seen on iPhone18,4 / iOS 27.3.1. `Lockdown::connect` starts the heartbeat
  before `diagnostics_relay`. The rules are pymobiledevice3's, measured on iOS 27.2 (*The
  heartbeat* in its `misc/understanding_idevice_protocol_layers.md`):
  - They go by pairing record, not by connection. Another program answering a heartbeat with
    the same record makes reads work without one here, so **a passing test proves nothing
    unless nothing else uses that record**. That is the likely reason the first version,
    which had no heartbeat, read all 48 keys.
  - When any heartbeat of the record closes, iOS drops every service of the record about ten
    seconds later. So `Lockdown` keeps its heartbeat across reconnects; reopening it with each
    would drop the new connection in turn. `Lockdown::read` reconnects within the call and
    reports only a failure with both the service and the heartbeat new. Each of its attempts
    has its own time: under one deadline for all of them, a read interrupted by a suspension
    came back too late to reconnect.
  - Remote Pairing's tunnel needs none.
- idevice prints every socket error as "device socket io failed". Run each step through
  `Steps::run` (`error.rs`): it names the step, takes the cause from the error's source, and
  adds the advice about loopbacks only where a loopback can be to blame. Never format an
  `IdeviceError` directly.
- Names are looked up on a plain thread (`resolve` in `remote.rs`), not by tokio, whose
  runtime waits for a lookup when it is dropped: a DNS server that did not answer held the
  reader thread long past every timeout here.
- **Remote Pairing.** The gateway and port discovery notes below apply only to RP files.

- **The loopback.** Remote Pairing refuses a connection from the device itself, so the
  connection has to come back to the phone from another address. Surge's old
  `[IP Rewrite] reflect` did that and has been removed from Surge; what replaces it is
  Surge loopback modules. Two hosts, tried in turn (`RemoteBattery.autoHosts`):
  - `10.7.0.1` — Surge iOS running, with a WireGuard loopback module: a second,
    self-connected WireGuard peer hands the connection to the system
    (`peer-passthrough-ports`). With Surge iOS paused behind a Surge Mac gateway, the
    gateway's relay answers for the same address.
  - `rp.loop` — the gateway resolving the name to a fake IP and forwarding DIRECT to the
    phone's LAN address, same port.
  Every one of them passes the whole 49152–65535 range through unchanged.
- **The port is the system's, not ours.** Remote Pairing listened on 49152 for a long
  time and moved to 56687 with iOS 27.3 (24C69); an update or a restart can move it
  again. So it is discovered (`discovery.rs`, called by `RemoteBattery.findEndpoint`):
  1. the remembered port (`remotePairingLastAutoEndpoint`, stored as host:port as soon
     as a port answers the hello), through each host — milliseconds;
  2. only if that does not answer: every port from 49152 up that accepts a connect on
     **127.0.0.1** (48 at a time, 300 ms each, about half a second to two seconds), all
     then checked through the hosts at once, an earlier host and port winning over a later
     one that answers sooner.
  Ports are listed on 127.0.0.1 because a proxy's TUN accepts every TCP connect to
  `10.7.0.1`, so probing there shows every port open. A candidate counts only when an
  RPPairing hello (`"RPPairing"` + u16 BE length + the handshake JSON) sent through the
  loopback is answered with the `RPPairing` magic; the hello is the unauthenticated first
  step of pair-verify and changes nothing. After that the session's own pair-verify is
  the real test.
  - When the scan runs: only when the remembered port does not answer the hello (or none
    is remembered yet). 49152 is not tried on its own; it is found by the scan like any
    other port.
    remotepairingdeviced keeps its port until it restarts — in practice, until the phone
    does — so a network change does not scan (it only reconnects, through whichever host
    answers), and an open that fails after the hello keeps the port remembered. The port
    is remembered as soon as it answers, before the open. A scan that finds nothing backs
    off 1 → 2 → … → 15 min (`PortScanPolicy`); a launch, a settings change or a success
    resets that, and the remembered port is still tried on every ten-second retry in
    between.
  - A custom endpoint with a port is used exactly as typed and never replaced; a host
    without a port gets the port discovered, the remembered one first: the port belongs to
    the phone, not to the route. `RemoteEndpoint` parses what is typed, and the field says
    so when it is not an endpoint.
  - The status row and Raw data show the host:port in use; *Finding the Remote Pairing
    port…* while discovering.
  - The dynamic tunnel port is dialled on the **same peer address** as the first
    connection (`peer_addr()` + `set_port`). Through the gateway that address is the
    fake 198.18.x.x one, so the tunnel goes through the gateway as well. Do not resolve
    the name again or connect to anything else.
  - Testing from a Mac: never listen on 49152–65535 there. It is macOS's ephemeral port
    range, and holding it takes the Mac's networking down.

- `RemoteBattery/` — Rust static library (idevice pinned to d32c818). Blocking C API,
  private tokio runtime per session. The RP path runs pair-verify → `create_tcp_listener` → TLS-PSK
  tunnel → software TCP → RSD → `diagnostics_relay` → `IORegistry(EntryClass:
  IOPMPowerSource)`, returned as an XML plist. The session keeps the tunnel between reads
  and drops it on the first error; the next read reconnects. **Only pair-verify**, never
  pair-setup. `build-ios.sh` builds `lib/ios/libminiwatts_rp.a` (ignored by git;
  `build-ipa.sh` runs it first); `src/bin/mwrp-test.rs` drives the same API on Linux.
  The library is linked, its module found and `PAIRED_BATTERY` set for the iphoneos SDK
  alone. `PairedBatterySession.swift` is the only file that knows the C interface, and has
  the refusals every other build gets instead.
- `Core/Pairing/RemoteBattery.swift` — its own thread, a read every 10 s, status enum,
  pairing file in Application Support with `completeUntilFirstUserAuthentication`, so a
  tunnel that drops while locked can be rebuilt. `SnapshotReader` merges the latest reading
  if it is ≤ 60 s old; the sandbox's own keys win. The reading's momentary keys are dropped
  when the two disagree about `ExternalConnected`, and when the gauge last updated before
  the charger last came or went (`PlugWatch`): swap one charger for another between two reads
  and both sides say "connected", with the first one's name and voltage in the reading. That
  can take half a minute after plugging in, during which the HID rails answer anyway. The
  adapter's description comes from powerd first, for the same reason.
- The remote `Voltage`/`InstantAmperage` trail the HID rails by 15–20 s
  (`UpdateTime`). `PowerSnapshot` therefore takes the rail first and the registry only
  where the rail is missing or reads exactly 0 A on battery — which turns discharge power
  from the %-rate estimate into a measurement. The battery temperature follows the same
  rule: with the registry's first, the Battery readout and the heat map's battery pin were
  two different temperatures on one screen.
- With mAh available, `GaugeRateEstimator` replaces the %-rate and the
  forecast with ΔmAh/Δt × mean voltage over the last five minutes, timed by `UpdateTime`.
- **mAh over full mAh is not the level.** iOS shows `CurrentCapacity`, on a scale of its
  own: a Mac read 3929 of 5022 mAh, 78.2 %, at a level of 80 %. So the page shows the level
  and prints the mAh beside it, and the forecast takes only its rate from the mAh
  (`BatteryGauge.chargePercent`) and counts from the level. The gap has not been measured on an iPhone.
- **Raw data's copy hides serial numbers** (`RawDataPrivacy`), because dumps are pasted into
  public issues. The full entry has the battery's `Serial` and the charger's `SerialString`,
  the latter nested in `AdapterDetails` and `AppleRawAdapterDetails`; `ManufacturerData` goes
  with them. The charger's was in dumps before Remote Pairing too, wherever powerd gives one.
  Accessory identifiers and names go too, and a custom endpoint's host, which failure
  messages repeat. A probe that turns what it reads into text makes a `ProbedValue`, because
  once a value is a string nothing can look inside it. The page itself still shows
  everything.

- Wireless input comes from `PowerTelemetryData.SystemPowerIn` (`PowerSnapshot.inputTelemetry`):
  used only on a wireless charger with no coil current sensor, and only while `UpdateTime` is
  under 60 s old. It trails the cell rail by 15–20 s, so efficiency and load + loss compare it
  with the telemetry's own `BatteryPower`. Without Remote Pairing wireless input stays nil.
- The Battery panel's "full in" uses `ChargeForecast` alone while charging over Remote
  Pairing. The gauge's `TimeRemaining` read 46 min at both 15 % and 27 %.

## Background keep-alive while charging

`BackgroundKeepAlive` in `Glances/`, by the rules of `KeepAlivePolicy` in `Core/Glances/`.
Without it the app is suspended seconds after it leaves the screen, and the tick, the HID
reads, the paired battery reads and the session all stop with it, and an unplug is only
noticed on the next launch. It does not help the Live Activity (below). It loops one second
of generated 8 kHz silence through an `AVAudioPlayer` on a `.playback` + `.mixWithOthers`
session at volume 0 (the `audio` background mode was already declared for the floating
meter).

- **Starts** only from a tick with a charger connected and the app in front (or the
  floating meter up): iOS refuses to begin playback from a suspended app, so a charger
  connected while suspended is picked up on the next launch. Retried every 10 s if refused.
- **Stops** 5 s after `externalConnected` goes false (foreground or not); in the
  background, after 3 min plugged in but not taking charge (full, held, refused); or when
  switched off. Once stopped for that it stays stopped until the battery charges again: with
  the floating meter up it may start from the background, and a phone held at 80 % went round
  every three minutes. On a background stop `GlanceCoordinator` pauses the monitor and flushes the
  widget at the end of the same tick, and `stop()` takes an 8 s background task so the Live
  Activity's end and the session save finish before suspension. It runs after the live
  activity on the tick for the same reason.
- Entering the background does not pause the monitor while it runs. The floating meter and
  the keep-alive share the audio session through `PlaybackSession`, which ends it when the
  last of them lets go.
- Interruptions (a call, a non-mixable app) set `.interrupted`; playback is resumed on
  `.ended` or on a later tick. A media-services reset rebuilds the player.
- The whole-entry registry read logs a kernel sandbox denial per filtered key, ~20 lines a
  second, which ran all day once the keep-alive kept the tick going. So `SnapshotReader`
  reads the entry whole after launch, after a plug event and every fifteen ticks, and in
  between asks by name for the keys that answered. `IOPSCopyChargeStatus` is not asked again
  once it has refused.
- Setting: Settings › Recording › "Keep running in the background while charging",
  default off, key `keepRunningInBackgroundWhileCharging`.
- On iOS 27.3 silence alone is not enough for the Live Activity: `liveactivitiesd` logs
  "Process is only playing background media so is forbidden to update activity" /
  "Client is not permitted to update activity", and the Lock Screen shows it paused once
  the stale date passes. A `beginBackgroundTask` around the update does not help
  (runningboardd marks it inactive: "start-time-defining assertions exist").
  **So a Live Activity does not move in the background, and that is accepted.** Coarse
  background location was tried as a second reason to run, and removed: it was reported to
  work on an iPhone18,1 but did not on an iPhone18,4, and a battery app has no business
  asking where the phone is. Do not bring it back. The floating meter is the glance that
  moves.

## Charge forecast

Time to 80 % and to 100 % on the Power page while charging (#27), from `ChargeForecast`.
powerd's `Time to Full Charge` is −1 while charging on iOS 27, so it is worked out from the
same log of level changes as the %-rate estimate — which needs neither the pack energy (a
guess on most models) nor the cell sensors (half on an 18 Pro at high power).

- Each percent has a relative cost on a typical curve (`ChargeForecast.weight`): 1 below
  80 %, then 2, 3 and 4.5 for 80–90, 90–95 and 95–100. The measured stretch is divided by
  its own weight, so a rate measured above 80 % is not mistaken for the full rate. 80→100
  comes to 2.9× the same twenty points below 80. A generic curve, not this battery's: a
  slow charger reaches the taper later and is overestimated past 80 %. The page says the
  time past 80 % is approximate.
- Time already spent at the current level comes off, never more than that step should take,
  so a level that is late to move holds the forecast rather than running it to zero. The
  step is the smallest rise in the log — 1, or 5 if powerd really does move in fives.
- Hidden on hold, full, or not charging. A charge limit stops the battery before 100 % and
  cannot be read (`IOPSCopyBatteryLevelLimits` is blocked), so the note says so.

The math is checked against hand-worked cases; the panel was seen in the simulator with a
faked level rising 1 % per 15 s. Not on a device.

## Battery archive

`Core/Archive/` reads the analytics logs iOS writes (`Analytics-….ips.ca.synced`), one
`BatteryDay` per day. Checked against six days of real logs from an iPhone Air on iOS 27.0.1:

- **The battery fields are in `BatteryConfigValueHistogramFinal_V2`**, all prefixed
  `last_value_`. The event appears twice in a file and the two can differ by a few mΩ in
  `WeightedRa`; the later line wins. No model identifier was present, so `otherModel` has
  nothing to go on there. A second, much smaller file on some days is the weekly report
  and holds no battery fields; it is skipped as `noBattery`.
- **A daily report is dated the day after its readings.** iOS closes it at midnight UTC
  and names the file by local time, which east of Greenwich is already the next day. The
  gauge's own `UpdateTime` was on the previous day in every file. The metadata line's
  `startTimestamp` is the day covered, so a start one day back from the header is the
  day's key; before that, each day's levels sat beside the next day's charges. A start
  further back is a report over several days and keeps the header's date.
- **`CycleCountLastQmax` appears to be one byte.** It fell from below 256 to a small number
  in the very report where Qmax changed, and that number was the cycle count less 256.
  `BatteryDay.lastQmaxCycle` returns it only while it can mean a single cycle; the raw
  value stays under *Reported fields*.
- `RaTable_15` is about 14 times the next highest entry, so it is written out under the
  resistance chart rather than drawn in it.
- Temperature extremes are tenths of a degree, `AverageTemperature` whole degrees.
- **Opening from the share sheet** needs no extension: the document types in `Info.plist`
  put MiniWatts in it. It is offered for a selection of several files too, but opens only
  one of them: with seven shared, `sharingd` logged a single open and one file arrived. The
  rest never reach the app, by `onOpenURL` or a scene delegate, so the page says so
  (`lastImportWasShared`) and points to Import logs, which takes any number. Only a share
  extension could receive them all, at the price of another App ID. Checked in the
  simulator from Files; not from Settings → Analytics Logs, which is empty there.

## Missing readings, energy totals and hold state

- **A missing reading is `nil` all the way down**, not 0: `LiveSample` and `ChargeSample`
  carry optional watts, the charts break their lines at a hole (`ChartSeries`; a reading
  alone between two holes is a dot), and `TrapezoidIntegral` integrates a rail only over
  intervals where both ends were read. A stretch the app did not watch is a hole as well,
  though no sample says so: it is told by the step between two samples, which in a session
  has to be judged against its neighbours, since thinning spreads them out. Files written before
  v1.5.0 stored a missing input as 0, so "was the adapter side measured" is asked of the
  totals (`measuredInputWattHours`), never of the samples.
- **`EnergyTotals` keeps a paired total.** Efficiency ("Cell share") and the remainder
  ("Load + loss") come from `pairedInputWattHours` / `pairedBatteryWattHours`, the energy
  over intervals where *both* rails answered. Dividing the two full totals compares
  stretches of different length whenever one rail drops out. `integratedSeconds` is every
  watched interval, whichever rails answered — History sets it against the session's
  length — and the per-rail coverage is in the `…MeasuredSeconds` fields.
- **The remainder is not heat.** Input minus what reaches the cell is the phone's own load
  plus conversion loss, so it is labelled "Load + loss", never "lost as heat".
- **Hold state has three values.** `.unknown` means no battery-current reading at all, not
  "not sure yet". The evidence is the merged `batteryAmps` (HID rail, or the
  registry where that answers instead — the simulator). `ChargeHoldFilter` debounces
  *changes* for 30 s; the first reading of a run is taken as it stands, or every cold launch during
  a real hold — most launches, with an 80 % limit — showed "unknown" for half a minute.
- **The rate estimate survives a short background.** `pause()` leaves the log of level
  changes alone; a hole over 120 s clears it, a shorter one restarts it only if the level
  moved inside the hole. Charging, idle on a charger and running on battery are three
  states, and each starts a new log: told apart by `isCharging` alone, a level that dipped
  once during a three-hour hold made the first figure after unplugging a few hundredths of
  a watt.
- **A file that cannot be decoded is moved aside** (`JSONFile`), to
  `charge-sessions.corrupt-<time>.json`, and Raw data says so. Moved, not copied, or every
  launch sets aside another one. The battery archive does the same
  (`battery-archive.corrupt-<time>.json`, said on its page).
- **A session is kept for what reached the cell, too.** A wireless charge has no input
  figure, and with a level that moves in fives a five-minute top-up left no other trace: it
  was dropped as a cable reseat.
- A build older than v1.5.0 cannot read a v1.5.0 history file (optional samples), and
  would overwrite it. Nothing to do about that from here; it only bites on a downgrade.

Checked in the simulator only, where the Mac's battery stands in: the wired input side —
"Load + loss", "Cell share", the input line on the charts — has not been seen on a device
since these changes.

## Conventions

- English source copy. Sensor names stay raw (`Charger VQ0u`), with a human label
  above them when `SensorCatalog` recognises one.
- Follow the system appearance — every colour is defined for both schemes in
  `Theme.swift`. No `colorScheme` checks in view bodies.
- A missing reading renders as a muted dash or the words "no reading", never as 0.
- Nothing is claimed that the sandbox did not actually return. Panels say where their
  numbers come from and mark inferred values as inferred — charging holds are inferred
  from behaviour, and labelled that way.
- User-facing copy stays in the app's voice; selector-level detail belongs in Raw data.
