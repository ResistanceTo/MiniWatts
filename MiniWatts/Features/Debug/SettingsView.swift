import CoreLocation
import SwiftUI
import WidgetKit

struct SettingsView: View {
    @Environment(PowerMonitor.self) private var monitor
    @Environment(BatteryArchive.self) private var archive
    @Environment(FloatingMeterController.self) private var floatingMeter
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var monitor = monitor
        @Bindable var floatingMeter = floatingMeter
        NavigationStack {
            ZStack {
                Backdrop(glow: .mwAccent, glowIntensity: 0.6)
                ScrollView {
                    VStack(spacing: 14) {
                        recordingPanel(keepAwake: $monitor.keepScreenAwakeWhileCharging)
                        unitsPanel(temperature: $monitor.temperatureUnitSetting)
                        glancesPanel(liveActivity: $monitor.showsLiveActivityWhileCharging,
                                     metric: $monitor.liveActivityMetric)
                        floatingPanel(showPower: $floatingMeter.showPower,
                                      showTemperatures: $floatingMeter.showTemperatures,
                                      layout: $floatingMeter.layout,
                                      temperatureSelection: $floatingMeter.temperatureSelection)
                        capacityPanel(capacity: $monitor.configuredBatteryWattHours)
                        RemotePairingPanel()
                        devicePanel
                        aboutPanel
                        rawDataLink
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                    // Pinned to the container's width so nothing inside can widen the
                    // scroll content. A paragraph inside an HStack reports an enormous
                    // ideal width — the text unwrapped onto one line — and
                    // `.frame(maxWidth: .infinity)` only expands, it does not clamp, so
                    // that width propagates up and the page starts scrolling sideways.
                    // The cap is part of the pin: see `PageScaffold`.
                    .containerRelativeFrame(.horizontal) { width, _ in min(width, 760) }
                    .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            // A widget shows the battery temperature too. Asked from the foreground, the
            // reload does not count against its refresh budget.
            .onChange(of: monitor.temperatureUnitSetting) {
                WidgetCenter.shared.reloadAllTimelines()
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }.tint(.mwAccent)
                }
            }
        }
    }

    @ViewBuilder private var keepAliveStatus: some View {
        let keepAlive = BackgroundKeepAlive.shared
        if keepAlive.isRunning {
            if keepAlive.phase == .interrupted {
                Label("Background: interrupted by another audio session", systemImage: "waveform.slash")
                    .font(.caption)
                    .foregroundStyle(Color.mwMuted)
            } else {
                Label("Background: keeping MiniWatts running", systemImage: "waveform")
                    .font(.caption)
                    .foregroundStyle(Color.mwAccent)
            }
        } else if let error = keepAlive.lastError {
            Label("Background: could not start — \(error)", systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(Color.mwMuted)
        }
    }

    @ViewBuilder private var backgroundLocationStatus: some View {
        let location = BackgroundLocation.shared
        if location.isEnabled {
            if location.authorization == .denied || location.authorization == .restricted {
                Label("Location: permission denied — allow it in the Settings app", systemImage: "location.slash")
                    .font(.caption)
                    .foregroundStyle(Color.mwMuted)
            } else if location.isRunning {
                Label("Location: running with the keep-alive", systemImage: "location")
                    .font(.caption)
                    .foregroundStyle(Color.mwAccent)
            } else if let error = location.lastError {
                Label("Location: \(error)", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(Color.mwMuted)
            }
        }
    }

    private func recordingPanel(keepAwake: Binding<Bool>) -> some View {
        Panel("Recording", systemImage: "record.circle") {
            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: keepAwake) {
                    Text("Keep the screen on while charging")
                        .font(.system(size: 14, weight: .medium))
                }
                .tint(.mwAccent)
                Text("Sensors can only be read while MiniWatts is on screen, so a charge is only recorded for as long as the phone stays awake. With this on, the screen is held on — but only while a charger is connected, never on battery.")
                    .font(.caption)
                    .foregroundStyle(Color.mwMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(isOn: Binding(get: { BackgroundKeepAlive.shared.isEnabled },
                                     set: { BackgroundKeepAlive.shared.isEnabled = $0 })) {
                    Text("Keep running in the background while charging")
                        .font(.system(size: 14, weight: .medium))
                }
                .tint(.mwAccent)
                Text("Plays silence, mixed with whatever else is playing, so the readings, the paired battery gauge, the session and the Live Activity keep updating with the app in the background or the screen locked. It starts when you open MiniWatts with a charger connected, and stops five seconds after you unplug, or after three minutes plugged in without charging — full or held. iOS will not let it start from the background, so plugging in later needs MiniWatts opened once.")
                    .font(.caption)
                    .foregroundStyle(Color.mwMuted)
                    .fixedSize(horizontal: false, vertical: true)
                keepAliveStatus
                Toggle(isOn: Binding(get: { BackgroundLocation.shared.isEnabled },
                                     set: { BackgroundLocation.shared.isEnabled = $0 })) {
                    Text("Also use background location")
                        .font(.system(size: 14, weight: .medium))
                }
                .tint(.mwAccent)
                .disabled(!BackgroundKeepAlive.shared.isEnabled)
                Text("Silence alone keeps MiniWatts running, but iOS will not let an app that is only playing audio update its Live Activity, so the Lock Screen shows it paused. With this on, MiniWatts also receives coarse location updates (about 3 km, no GPS) while the background keep-alive runs, and stops them with it. Asks for location permission; while it runs the location arrow appears in the status bar. The location itself is not used or stored.")
                    .font(.caption)
                    .foregroundStyle(Color.mwMuted)
                    .fixedSize(horizontal: false, vertical: true)
                backgroundLocationStatus
                Text("A charge session survives the app being backgrounded: it ends when you unplug, not when you switch away. Any stretch the app missed is left out of the totals rather than estimated, and the session says how much of itself was actually measured.")
                    .font(.caption)
                    .foregroundStyle(Color.mwMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Temperatures are read, stored and coloured in Celsius; this only changes how
    /// they are written (#25).
    private func unitsPanel(temperature: Binding<TemperatureUnitSetting>) -> some View {
        Panel("Units", systemImage: "thermometer.medium") {
            VStack(alignment: .leading, spacing: 12) {
                Text("Temperature")
                    .font(.system(size: 14, weight: .medium))
                Picker("Temperature", selection: temperature) {
                    Text("Automatic").tag(TemperatureUnitSetting.automatic)
                    Text(verbatim: "°C").tag(TemperatureUnitSetting.celsius)
                    Text(verbatim: "°F").tag(TemperatureUnitSetting.fahrenheit)
                }
                .pickerStyle(.segmented)
                Text("Automatic follows your region and the Temperature setting under General › Language & Region in the Settings app, which is \(TemperatureDisplayUnit.regional.symbol) on this device. Applies to the app, the floating meter, the Live Activity and the widget. Raw data always shows the sensors' own °C.")
                    .font(.caption)
                    .foregroundStyle(Color.mwMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func glancesPanel(liveActivity: Binding<Bool>,
                              metric: Binding<LiveActivityMetric>) -> some View {
        Panel("Lock Screen and widgets", systemImage: "rectangle.on.rectangle") {
            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: liveActivity) {
                    Text("Live Activity while charging")
                        .font(.system(size: 14, weight: .medium))
                }
                .tint(.mwAccent)

                HStack {
                    Text("Primary readout")
                        .font(.subheadline)
                    Spacer()
                    Picker("Primary readout", selection: metric) {
                        Text("Charging power").tag(LiveActivityMetric.chargingPower)
                        Text("SoC temperature").tag(LiveActivityMetric.socTemperature)
                        Text("Battery temperature").tag(LiveActivityMetric.batteryTemperature)
                        Text("Hottest component").tag(LiveActivityMetric.hottestTemperature)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }

                Text("The compact Dynamic Island shows this reading. Press and hold it to see power, SoC, battery and hottest-component temperatures together.")
                    .font(.caption)
                    .foregroundStyle(Color.mwMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Text("The activity starts while a charger is connected and MiniWatts is in front, refreshes while MiniWatts runs, and marks the reading paused once the app is suspended. Unplug with MiniWatts running and it ends two minutes later; unplug while it is suspended and it stays until MiniWatts runs again. Tap End on the activity to close it at any time.")
                    .font(.caption)
                    .foregroundStyle(Color.mwMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Widgets read the sensors themselves whenever iOS refreshes them — usually every 15 to 60 minutes — and straight away when you plug in or unplug with MiniWatts open. Each one says when its numbers were taken.")
                    .font(.caption)
                    .foregroundStyle(Color.mwMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The one surface that can show a number that moves while the app is off
    /// screen. Manual on purpose: it is a window over everything else, it keeps the
    /// app running, and none of that should happen because a charger was plugged in.
    private func floatingPanel(
        showPower: Binding<Bool>,
        showTemperatures: Binding<Bool>,
        layout: Binding<FloatingMeterLayout>,
        temperatureSelection: Binding<FloatingTemperatureSelection>
    ) -> some View {
        Panel("Floating meter", systemImage: "pip") {
            VStack(alignment: .leading, spacing: 12) {
                FloatingMeterPreview(controller: floatingMeter)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.mwCardStroke, lineWidth: 1)
                    }

                Toggle("Charging power", isOn: showPower)
                    .tint(.mwAccent)
                Toggle("Component temperatures", isOn: showTemperatures)
                    .tint(.mwAccent)

                if showTemperatures.wrappedValue {
                    HStack {
                        Text("Temperature display")
                            .font(.subheadline)
                        Spacer()
                        Picker("Temperature display", selection: temperatureSelection) {
                            Text("All components").tag(FloatingTemperatureSelection.all)
                            Text("SoC temperature").tag(FloatingTemperatureSelection.soc)
                            Text("Battery temperature").tag(FloatingTemperatureSelection.battery)
                            Text("Charger temperature").tag(FloatingTemperatureSelection.charger)
                            Text("Hottest component").tag(FloatingTemperatureSelection.hottest)
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                }

                if showPower.wrappedValue && showTemperatures.wrappedValue {
                    Picker("Layout", selection: layout) {
                        Text("Together").tag(FloatingMeterLayout.together)
                        Text("Separate pages").tag(FloatingMeterLayout.separatePages)
                    }
                    .pickerStyle(.segmented)
                }

                if !showPower.wrappedValue && !showTemperatures.wrappedValue {
                    EmptyNote(text: "Select at least one item to display.",
                              systemImage: "exclamationmark.circle")
                }

                switch floatingMeter.status {
                case .unsupported:
                    EmptyNote(text: "This device does not support Picture in Picture.")
                default:
                    if floatingMeter.status == .notReady {
                        EmptyNote(text: "iOS will not open the window yet. Leave MiniWatts on screen for a moment and try again.",
                                  systemImage: "clock")
                    }
                    Button {
                        floatingMeter.isRunning ? floatingMeter.stop() : floatingMeter.start()
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: floatingMeter.isRunning ? "stop.fill" : "pip.enter")
                                .font(.system(size: 13, weight: .semibold))
                            if floatingMeter.isRunning {
                                Text("Close the floating meter")
                                    .font(.system(size: 14, weight: .semibold))
                            } else {
                                Text("Open the floating meter")
                                    .font(.system(size: 14, weight: .semibold))
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.mwAccent.opacity(0.16))
                        )
                    }
                    .tint(.mwAccent)
                    .disabled(floatingMeter.status == .starting
                              || (!floatingMeter.isRunning && !floatingMeter.hasSelectedContent))
                }

                Text("Puts the reading in a floating window that stays on top of other apps and keeps updating once a second. It is the only place iOS lets an app keep a number moving while it is off screen: a widget is refreshed a few times an hour, and the Lock Screen activity only moves while MiniWatts itself is running.")
                    .font(.caption)
                    .foregroundStyle(Color.mwMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Choose all temperatures or one component; the iOS system thermal state is always shown. Together shows power and temperatures at the same time; Separate pages alternates between them every four seconds.")
                    .font(.caption)
                    .foregroundStyle(Color.mwMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Text("While the window is open MiniWatts keeps running, so it also records the charge with the screen locked — and it draws more power than being suspended. Close the window when you are done with it. No sound is ever played; the window uses the same system feature as a video playing in the corner, which is why the app declares audio playback at all.")
                    .font(.caption)
                    .foregroundStyle(Color.mwMuted)
                    .fixedSize(horizontal: false, vertical: true)
                if case .failed(let message) = floatingMeter.status {
                    Text(verbatim: message)
                        .mwMono(size: 11)
                        .foregroundStyle(Color.mwDanger)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// From the newest log that carries a full charge capacity; not every log does.
    private var suggestedEnergy: (day: String, wattHours: Double)? {
        for day in archive.days {
            if let wattHours = PowerMonitor.suggestedEnergy(from: day) { return (day.id, wattHours) }
        }
        return nil
    }

    private func capacityPanel(capacity: Binding<Double>) -> some View {
        Panel("Battery energy", systemImage: "battery.100.bolt") {
            VStack(alignment: .leading, spacing: 12) {
                BatteryEnergyField(wattHours: capacity)
                Text("Used for the %-rate estimate, which is the sole way to see discharge power — no discharge-current sensor is exposed to a sandboxed app — and for checking the charging sensors against how fast the battery level rises. Look up your model's rating and enter it here.")
                    .font(.caption)
                    .foregroundStyle(Color.mwMuted)
                    .fixedSize(horizontal: false, vertical: true)
                if let rating = PowerMonitor.modelRating {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Rated for this model: \(String(format: "%.2f", rating.wattHours)) Wh (\(rating.source))")
                            .font(.caption)
                            .foregroundStyle(Color.mwMuted)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        if abs(capacity.wrappedValue - rating.wattHours) > 0.005 {
                            Button("Use") { capacity.wrappedValue = rating.wattHours }
                                .font(.caption.weight(.semibold))
                                .tint(.mwAccent)
                        }
                    }
                }
                if let designCapacity = monitor.snapshot.designCapacity, designCapacity > 0 {
                    EmptyNote(text: "IOKit reported a design capacity of \(designCapacity) mAh on this system, so that value is being used instead.",
                              systemImage: "checkmark.circle")
                } else if let (day, wh) = suggestedEnergy {
                    HStack {
                        Text("Estimate from \(day) at 3.87 V: \(wh.formatted()) Wh")
                            .font(.caption)
                            .foregroundStyle(Color.mwMuted)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        if abs(capacity.wrappedValue - wh) > 0.005 {
                            Button("Use") { capacity.wrappedValue = wh }
                                .font(.caption.weight(.semibold))
                                .tint(.mwAccent)
                        }
                    }
                }
            }
        }
    }

    private var devicePanel: some View {
        Panel("Device", systemImage: DeviceForm.current == .tablet ? "ipad" : "iphone") {
            VStack(spacing: 0) {
                DetailRow(label: "Model identifier", value: monitor.deviceModelIdentifier)
                DetailRow(label: "System", value: "iOS \(UIDevice.current.systemVersion)")
                DetailRow(label: "HID sensors",
                          value: monitor.sensorsAvailable
                              ? String(localized: "available") : String(localized: "unavailable"))
                DetailRow(label: "Cycle count", value: monitor.snapshot.cycleCount.map(String.init))
                DetailRow(label: "Battery health",
                          value: monitor.snapshot.healthPercent.map { String(format: "%.0f%%", $0) })
                if let day = archive.days.first {
                    DetailRow(label: "Latest battery log", value: day.id)
                    DetailRow(label: "Cycles in log", value: day.cycles?.formatted())
                    DetailRow(label: "Maximum capacity in log", value: day.maximumPercent.map { "\($0.formatted())%" })
                } else {
                    EmptyNote(text: "Import Analytics files under History → Battery archive to see cycle count and capacity when available.")
                }
            }
        }
    }

    /// In the distributed ipa too, not just Debug builds. It used to be `#if DEBUG`
    /// on the grounds that a raw dump is a development tool — but the probes it runs
    /// answer questions that can only be answered on hardware this project does not
    /// have, and every one of those answers has arrived as a dump pasted by someone
    /// running the release build. Kept at the bottom of Settings, behind a link that
    /// says what it is, so nobody meets it by accident.
    private var rawDataLink: some View {
        NavigationLink {
            DebugView()
        } label: {
            Panel {
                HStack(spacing: 10) {
                    Image(systemName: "ladybug")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.mwMuted)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Raw data")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text("Every value the probes returned, unedited.")
                            .font(.caption)
                            .foregroundStyle(Color.mwMuted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.mwMuted)
                }
            }
        }
        .buttonStyle(.plain)
    }

    /// Where the source lives. Kept as a constant rather than built inline: a typo in
    /// a string literal would only show up as a force-unwrap crash on this screen.
    private static let repository = URL(string: "https://github.com/ResistanceTo/MiniWatts")!

    /// "1.6.0 (412)": the release tag and the commit count, which `build-ipa.sh` writes
    /// into the bundle. A build run from Xcode carries the project file's 1.0 (1).
    static var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        guard let build = info?["CFBundleVersion"] as? String else { return version }
        return "\(version) (\(build))"
    }

    private var aboutPanel: some View {
        Panel("About", systemImage: "info.circle") {
            VStack(alignment: .leading, spacing: 10) {
                // Asked for in #27: there was no way to tell from inside the app which
                // release was installed, and so whether a newer one was worth fetching.
                DetailRow(label: "Version", value: Self.versionText)
                HStack(spacing: 10) {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.mwAccent)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Free and open source")
                            .font(.system(size: 14, weight: .semibold))
                        Text("Apache 2.0 licence. The whole app, widget included, is on GitHub.")
                            .font(.caption)
                            .foregroundStyle(Color.mwMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Link(destination: Self.repository) {
                    HStack(spacing: 8) {
                        Text(verbatim: "github.com/ResistanceTo/MiniWatts")
                            .mwMono(size: 12, weight: .medium)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(Color.mwAccent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.mwAccent.opacity(0.1))
                    )
                }
                .padding(.bottom, 4)
                Text("MiniWatts reads the phone's own power management sensors through private frameworks — IOKit, IOHIDEventSystemClient and BatteryCenter. Nothing leaves the device and nothing is written outside the app's own container.")
                    .font(.caption)
                    .foregroundStyle(Color.mwMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Those APIs are private, so this build is for sideloading only: it cannot pass App Store review, and any iOS update may change or remove what it reads.")
                    .font(.caption)
                    .foregroundStyle(Color.mwMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Sensor names, scales and even which sensors exist differ from model to model, and nothing about them is documented. This build was written and checked on an iPhone Air (iPhone18,4). On another model a reading can be missing, or belong to something other than its name suggests. Values that are impossible are hidden rather than shown, but a wrong value that happens to look reasonable cannot be caught that way — so treat anything surprising as suspect, and please report it with your model identifier.")
                    .font(.caption)
                    .foregroundStyle(Color.mwMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The pack energy, typed. It used to be a stepper alone at 0.1 Wh a tap, and an
/// iPad Air 13-inch, rated 36.59 Wh, was 216 taps from the 15 Wh default (#34). Two
/// decimals because that is how Apple's tech specs state the rating. The stepper
/// stays beside the field, for nudging.
///
/// The text is committed when the field loses focus — the Done button above the
/// keyboard, or anything else that takes focus away — never per keystroke: a half
/// typed "3" on the way to "36.59" would otherwise be stored, and would re-run every
/// estimate that reads the pack energy for as long as it stood.
private struct BatteryEnergyField: View {
    @Binding var wattHours: Double
    @State private var text = ""
    @FocusState private var isFocused: Bool

    /// From well under the smallest iPhone pack to past the largest iPad's, 40.88 Wh.
    static let range: ClosedRange<Double> = 1...100

    var body: some View {
        HStack {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                TextField(Self.formatted(wattHours), text: $text)
                    .keyboardType(.decimalPad)
                    .focused($isFocused)
                    .mwReadout(size: 26)
                    .foregroundStyle(Color.mwAccent)
                    .fixedSize()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.mwAccent.opacity(isFocused ? 0.14 : 0.07))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.mwAccent.opacity(isFocused ? 0.6 : 0.2), lineWidth: 1)
                    )
                    .toolbar {
                        ToolbarItemGroup(placement: .keyboard) {
                            Spacer()
                            Button("Done") { isFocused = false }
                                .tint(.mwAccent)
                        }
                    }
                Text(verbatim: "Wh")
                    .font(.system(size: 16, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.mwMuted)
            }
            Spacer()
            Stepper("", value: $wattHours, in: Self.range, step: 0.1)
                .labelsHidden()
        }
        .onAppear { text = Self.formatted(wattHours) }
        // The stepper and the model's "Use" button change the value from outside.
        .onChange(of: wattHours) { _, value in
            if !isFocused { text = Self.formatted(value) }
        }
        .onChange(of: isFocused) { _, focused in
            if !focused { commit() }
        }
    }

    private func commit() {
        if let value = Self.parse(text) {
            wattHours = (min(max(value, Self.range.lowerBound), Self.range.upperBound) * 100).rounded() / 100
        }
        // Whatever was typed, the field ends up showing what is stored.
        text = Self.formatted(wattHours)
    }

    static func formatted(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(2)).grouping(.never))
    }

    /// The decimal pad types the locale's separator, which the format style reads.
    /// A point is accepted as well, for text pasted from a spec page in English.
    static func parse(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if let value = try? Double(trimmed, format: .number), value.isFinite, value > 0 { return value }
        if let value = Double(trimmed), value.isFinite, value > 0 { return value }
        return nil
    }
}
