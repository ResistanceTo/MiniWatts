import SwiftUI

/// A switch that heads a panel, or a part of one.
struct SettingToggle: View {
    private let title: LocalizedStringResource
    @Binding private var isOn: Bool

    init(_ title: LocalizedStringResource, isOn: Binding<Bool>) {
        self.title = title
        _isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(title).font(.system(size: 14, weight: .medium))
        }
        .tint(.mwAccent)
    }
}

/// A menu with its title on the left. A menu picker outside a form hides its own label.
struct SettingMenu<Selection: Hashable, Options: View>: View {
    private let title: LocalizedStringResource
    @Binding private var selection: Selection
    private let options: Options

    init(_ title: LocalizedStringResource, selection: Binding<Selection>, @ViewBuilder options: () -> Options) {
        self.title = title
        _selection = selection
        self.options = options()
    }

    var body: some View {
        HStack {
            Text(title)
                .font(.subheadline)
                // The picker says it.
                .accessibilityHidden(true)
            Spacer()
            Picker(selection: $selection) { options } label: { Text(title) }
                .labelsHidden()
                .pickerStyle(.menu)
        }
    }
}

/// An error as the system or the pairing library worded it.
struct ErrorText: View {
    private let message: String

    init(_ message: String) { self.message = message }

    var body: some View {
        Text(verbatim: message)
            .mwMono(size: 11)
            .foregroundStyle(Color.mwDanger)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }
}
