import SwiftUI

/// The pack energy, typed. It used to be a stepper alone at 0.1 Wh a tap, and an
/// iPad Air 13-inch, rated 36.59 Wh, was 216 taps from the 15 Wh default (#34). Two
/// decimals because that is how Apple's tech specs state the rating. The stepper
/// stays beside the field, for nudging.
///
/// The text is committed when the field loses focus — the Done button above the
/// keyboard, or anything else that takes focus away — never per keystroke: a half
/// typed "3" on the way to "36.59" would otherwise be stored, and would re-run every
/// estimate that reads the pack energy for as long as it stood.
struct BatteryEnergyField: View {
    @Binding var wattHours: Double
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                field
                Text(verbatim: "Wh")
                    .font(.system(size: 16, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.mwMuted)
            }
            Spacer()
            Stepper("Battery energy", value: $wattHours, in: PackEnergy.plausibleWattHours, step: 0.1)
                .labelsHidden()
                .accessibilityValue(Text(verbatim: "\(WattHourInput.text(wattHours)) Wh"))
        }
        .onAppear { text = WattHourInput.text(wattHours) }
        // The stepper and the "Use" buttons change the value from outside, and whatever was
        // half typed gives way to them.
        .onChange(of: wattHours) { _, value in text = WattHourInput.text(value) }
        .onChange(of: isFocused) { _, focused in
            if !focused { commit() }
        }
        // Closed with the keyboard still up.
        .onDisappear(perform: commit)
    }

    private var field: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
        return TextField(text: $text, prompt: Text(verbatim: WattHourInput.text(wattHours))) { Text("Battery energy") }
            .keyboardType(.decimalPad)
            .focused($isFocused)
            .mwReadout(size: 26)
            .foregroundStyle(Color.mwAccent)
            .fixedSize()
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(shape.fill(Color.mwAccent.opacity(isFocused ? 0.14 : 0.07)))
            .overlay(shape.strokeBorder(Color.mwAccent.opacity(isFocused ? 0.6 : 0.2), lineWidth: 1))
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { isFocused = false }
                        .tint(.mwAccent)
                }
            }
    }

    /// Text that is not a pack energy changes nothing, and either way the field ends up
    /// showing what is stored. Nor does text that was not edited: storing the model's
    /// default as though it had been entered would keep a better one from ever applying.
    private func commit() {
        if let value = WattHourInput.parse(text), abs(value - wattHours) > 0.005 { wattHours = value }
        text = WattHourInput.text(wattHours)
    }
}
