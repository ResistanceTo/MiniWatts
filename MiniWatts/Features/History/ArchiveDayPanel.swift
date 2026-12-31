import SwiftUI

/// The day being looked at: its figures, and the way to the ones before and after it.
struct ArchiveDayPanel: View {
    let day: BatteryDay
    @Environment(BatteryArchive.self) private var archive

    var body: some View {
        let count = archive.days.count
        Panel("iOS analytics", systemImage: "battery.100", trailing: count == 1 ? Text("1 day") : Text("\(count) days")) {
            dayPicker
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 14) {
                Metric(caption: "Full charge", value: Formatting.logged(day.capacity), unit: "mAh", tint: .mwBattery, size: 21)
                Metric(caption: "Cycle count", value: Formatting.number(day.cycles), size: 21)
                Metric(caption: "Maximum capacity", value: Formatting.logged(day.maximumPercent), unit: "%", size: 21)
                Metric(caption: "Weighted Ra", value: Formatting.logged(day.resistance), unit: "mΩ", tint: .mwAccent, size: 21)
            }
            if let levels = day.levelRange {
                Divider()
                DetailRow(label: "Daily battery range",
                          value: "\(Formatting.logged(levels.lowerBound))% – \(Formatting.logged(levels.upperBound))%")
            }
            EmptyNote(text: "Dated by the day the log covers, usually the day before the one in its filename.")
            if let summary = archive.summary, summary.skipped == 0, !archive.isBusy, archive.errorMessage == nil {
                Label { Text(verbatim: summary.message) } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.mwBattery)
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(Color.mwMuted)
                if archive.lastImportWasShared { SharedImportNote() }
            }
        }
    }

    private var dayPicker: some View {
        @Bindable var archive = archive
        let index = archive.days.firstIndex { $0.id == day.id } ?? 0
        return HStack(spacing: 4) {
            Picker("Day covered", selection: $archive.chosenID) {
                ForEach(archive.days) { item in
                    Text(verbatim: item.id).tag(item.id)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .font(.headline.monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .layoutPriority(1)
            .tint(.mwBattery)
            Spacer(minLength: 0)
            // Newest first, so the earlier report is the next one.
            stepButton("Earlier report", systemImage: "chevron.left", to: index + 1)
            stepButton("Later report", systemImage: "chevron.right", to: index - 1)
        }
    }

    private func stepButton(_ title: LocalizedStringResource, systemImage: String, to index: Int) -> some View {
        let target = archive.days.indices.contains(index) ? archive.days[index].id : nil
        return Button {
            if let target { archive.selectedID = target }
        } label: {
            Label { Text(title) } icon: { Image(systemName: systemImage) }
                .labelStyle(.iconOnly)
                .frame(width: 44, height: 44)
        }
        .disabled(target == nil)
    }
}
