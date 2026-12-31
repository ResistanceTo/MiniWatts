import SwiftUI

/// The raw voltage and current sensors, grouped by which side of the charge IC they sit on.
/// This is the ground truth behind every derived number above it.
struct RailsPanel: View {
    let rails: PowerRails

    var body: some View {
        Panel("Live rails", systemImage: "bolt.horizontal") {
            VStack(spacing: 10) {
                RailRow(name: "USB-C input", rail: rails.usb, tint: .mwAccent)
                RailRow(name: "Wireless input", rail: rails.coil, tint: .mwWireless)
                RailRow(name: "Battery rail", rail: rails.cell, tint: .mwBattery)
            }
        }
    }
}

private struct RailRow: View {
    let name: LocalizedStringResource
    let rail: PowerRail
    let tint: Color

    var body: some View {
        HStack {
            Text(name)
                .font(.system(size: 13, weight: .medium))
            Spacer()
            Text(Formatting.quantity(rail.volts, decimals: 2, "V"))
                .mwMono(size: 12)
                .foregroundStyle(rail.volts == nil ? Color.mwMuted : .primary)
            Text(verbatim: "×").font(.caption2).foregroundStyle(Color.mwMuted)
            Text(Formatting.quantity(rail.amps, decimals: 2, "A"))
                .mwMono(size: 12)
                .foregroundStyle(rail.amps == nil ? Color.mwMuted : .primary)
            Text(Formatting.quantity(rail.watts, decimals: 1, "W"))
                .mwMono(size: 12, weight: .semibold)
                .foregroundStyle(rail.watts == nil ? .mwMuted : tint)
                .frame(width: 54, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}
