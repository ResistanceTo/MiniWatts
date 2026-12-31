import Foundation

/// The text Raw data copies, made to be pasted into a public issue: in English apart from
/// the pairing status, with a decimal point in every region, and with everything that
/// identifies a device hidden. See `RawDataPrivacy`.
///
/// A function of what it is given and nothing else, so that a test can hold it to its
/// wording: every dump in the issues is read against this layout.
nonisolated struct RawDataReport {
    let version: String
    let date: Date
    let snapshot: PowerSnapshot
    let devices: [ExternalBatteryDevice]
    /// One line per probe: `PowerMonitor.diagnostics`.
    let diagnostics: [String]
    let pairing: RemoteBattery.State
    let levelRateCheck: LevelRateCheck?
    /// Empty when nobody asked for it.
    let inventory: [HIDSensors.ServiceInfo]
    /// Nil when the probe was not run.
    let accessory: AccessoryProbe.Report?

    var text: String {
        var lines = ["MiniWatts \(version) raw dump — \(Formatting.timestamp(date))"]
        lines += diagnostics
        lines.append("Battery pairing (\(pairing.pairingKind?.rawValue ?? "none")): \(pairingStatus)")
        lines.append("\n# Sensors")
        lines += sensorLines
        lines += section("Derived temperature filters", snapshot.temperatures.exclusions)
        lines += section("Derived power checks", powerCheckLines)
        lines += section("HID inventory", inventory.map { "\($0.name)  \($0.usageText)" })
        lines += accessoryLines
        lines += section("IOPMPowerSource", Self.lines(snapshot.registry))
        lines += section("powerd power source", Self.lines(snapshot.powerSource))
        lines += section("Adapter details", Self.lines(snapshot.adapterDetails))
        lines += section("Charge status", Self.lines(snapshot.chargeStatus))
        for (index, device) in devices.enumerated() {
            // Numbered, not named: people name their AirPods after themselves.
            lines.append("\n# BatteryCenter: device \(index + 1)")
            lines += Self.lines(device.raw).map { "\($0.key) = \($0.value)" }
        }
        return lines.joined(separator: "\n")
    }

    /// Nothing at all when there are no lines under it.
    private func section(_ title: String, _ lines: [String]) -> [String] {
        lines.isEmpty ? [] : ["\n# \(title)"] + lines
    }

    /// The status, without the host someone typed in. It is in the failure text more than
    /// once: the app puts the endpoint in front of what the library says, and the library
    /// lists the hosts it tried, an IPv6 one with its brackets and without.
    private var pairingStatus: String {
        guard let host = pairing.customEndpoint?.host else { return pairing.status.text }
        return ["[\(host)]", host].reduce(pairing.status.text) { text, form in
            text.replacingOccurrences(of: form, with: "<custom endpoint>", options: .caseInsensitive)
        }
    }

    private var sensorLines: [String] {
        var lines = snapshot.sensors.sortedByName.map { "\($0.label) = \($0.formatted)" }
        if snapshot.mergedCopyCount > 0 {
            lines.append("(\(snapshot.mergedCopyCount) services are second copies of a key and are averaged with the first in derived values)")
        }
        return lines
    }

    private var powerCheckLines: [String] {
        let adapter = snapshot.adapter
        var lines: [String] = []
        if let contract = adapter.contract {
            lines.append("contract = \(contract.label(Formatting.posix)), active UsbHvcMenu index = \(adapter.activeProfileIndex.map(String.init) ?? "none")"
                + (adapter.activeProfile.map { " (\($0.label(Formatting.posix)), taken for \($0.kind))" } ?? ""))
        }
        if let partial = snapshot.partialInputWatts, let cell = snapshot.batteryWatts {
            lines.append(String(format: "input sensors = %.2f W, into cell = %.2f W — input excluded from derived values: less than the cell receives",
                                partial, cell))
        }
        if snapshot.mayReadHalfInput {
            lines.append("iPhone19,x on a wired profile above 30 W — readings may be about half; cable figures withheld")
        }
        if adapter.isOnUnreportedProfile {
            lines.append("active UsbHvcMenu index \(adapter.activeProfileIndex ?? -1) is a 65535 × 65535 entry (taken for PPS/AVS) — cable figures withheld")
        }
        if let check = levelRateCheck {
            lines.append(String(format: "level check: +%d%% in %.0f s = %.2f W at %.2f Wh, cell sensors %.2f W, ratio %.2f — ",
                                check.percentRise, check.span, check.levelWatts, check.packWattHours,
                                check.cellWatts, check.ratio) + "\(check.verdict)")
        }
        return lines
    }

    private var accessoryLines: [String] {
        guard let accessory else {
            // A silently absent section reads like a probe that found nothing, which
            // is the opposite of what it means. Say so instead: the scan is behind a
            // button and a dump taken before it was pressed carries no accessory data.
            return ["\n# Accessory manager — not run (press Probe the accessory registry, then copy again)"]
        }
        // Deliberately exhaustive, unlike the panel: a key that returned nothing
        // is the result being reported, so the dump has to carry the misses too
        // or it cannot be read as evidence later.
        var lines = ["\n# Accessory manager — \(accessory.headline)", accessory.library]
        lines += accessory.symbols.sorted { $0.key < $1.key }.map { "dlsym \($0.key) = \($0.value ? "present" : "missing")" }
        for reading in accessory.classes {
            let status = reading.matchError ?? (reading.services.isEmpty ? "no service" : "\(reading.services.count) services")
            lines.append("\n## \(reading.className) — \(status)")
            for service in reading.services {
                lines.append("### [\(service.index)] \(service.className) · \(service.name)")
                if let bulkError = service.bulkError { lines.append("bulk fetch = \(bulkError)") }
                lines += Self.lines(service.bulk).map { "bulk \($0.key) = \($0.value)" }
                lines += service.keys.map { "key \($0.key) = \($0.value?.shareable ?? "—")" }
            }
        }
        return lines
    }

    private static func lines(_ values: [String: ProbedValue]) -> [(key: String, value: String)] {
        values.sorted { $0.key < $1.key }.map { ($0.key, $0.value.shareable) }
    }

    private static func lines(_ properties: RawProperties?) -> [String] {
        guard let properties else { return [] }
        var lines: [String] = []
        // A loop, not a `map` that looks each key up. `Any` is not Sendable, and Xcode
        // 26.6's compiler rejected capturing the dictionary in that closure ("sending
        // 'dictionary' risks causing data races") where Xcode 27's accepted it.
        for key in properties.sortedKeys {
            guard let value = properties[key] else { continue }
            lines.append("\(key) = \(RawDataPrivacy.text(value, for: key))")
        }
        return lines
    }
}

// MARK: - Wording the page and the copied text share

nonisolated extension SensorReading {
    /// "[12] Charger VQ0u (VQ0u)": the place in the service list, the name, and the SMC key
    /// where the service has one.
    var label: String { key.isEmpty ? "[\(index)] \(name)" : "[\(index)] \(name) (\(key))" }
}

nonisolated extension [SensorReading] {
    /// By name, and by place in the service list between those that share one.
    var sortedByName: [SensorReading] { sorted { ($0.name, $0.index) < ($1.name, $1.index) } }
}

nonisolated extension HIDSensors.ServiceInfo {
    /// "0xff08 / 2": usage page and usage.
    var usageText: String { String(format: "0x%04x / %d", usagePage, usage) }
}
