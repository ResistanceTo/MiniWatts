import SwiftUI

/// The accessory-manager scan. This is the panel that decides whether MiniWatts
/// can ever say anything about the charger's own identity or the cable, so the
/// rows that came back empty are shown as well as the ones that answered: a key
/// that is absent everywhere is the finding.
struct RawAccessoryPanel: View {
    @Binding var report: AccessoryProbe.Report?
    let query: String
    @State private var isRunning = false

    var body: some View {
        Panel("Accessory manager", systemImage: "cable.connector",
              trailing: report.map { Text(verbatim: $0.headline) }) {
            VStack(alignment: .leading, spacing: 10) {
                if let report {
                    Text(verbatim: report.library).mwMono(size: 11).foregroundStyle(Color.mwMuted)
                    ForEach(report.classes) { reading in
                        AccessoryClassRows(reading: reading, query: query)
                    }
                } else {
                    Button {
                        isRunning = true
                        Task {
                            report = await AccessoryProbe.run()
                            isRunning = false
                        }
                    } label: {
                        Label("Probe the accessory registry", systemImage: "magnifyingglass")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .tint(.mwAccent)
                    .disabled(isRunning)
                    EmptyNote(text: "Reads the IOAccessoryManager registry family — the charger's connect type, current limit, manufacturer, model and serial — plus the USB-PD nodes macOS publishes for the cable. Registry reads only: nothing is opened and nothing is written.")
                }
            }
        }
    }
}

private struct AccessoryClassRows: View {
    let reading: AccessoryProbe.ClassReading
    let query: String

    var body: some View {
        let status = reading.matchError ?? (reading.services.isEmpty ? "no service" : "\(reading.services.count)")
        let services = reading.services.map { (reading: $0, rows: Self.rows(of: $0)) }
        if RawRow(name: reading.className, value: status).matches(query)
            || services.contains(where: { $0.rows.contains { $0.matches(query) } }) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(verbatim: reading.className).mwMono(size: 11).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(verbatim: status).mwMono(size: 10).foregroundStyle(Color.mwMuted)
                }
                .padding(.vertical, 2)
                ForEach(services, id: \.reading.id) { service in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: "\(service.reading.className) · \(service.reading.name)")
                            .mwMono(size: 10)
                            .foregroundStyle(Color.mwMuted)
                            .padding(.leading, 10)
                        RawRows(rows: service.rows, query: query)
                        DetailRow(rawLabel: "bulk fetch", value: service.reading.bulkError)
                        if service.rows.isEmpty {
                            EmptyNote(text: "Matched, but every key came back empty.")
                        }
                    }
                }
            }
        }
    }

    /// The targeted reads first: these are the keys the question is actually about.
    /// Then whatever the bulk fetch returned that they did not already cover.
    private static func rows(of service: AccessoryProbe.ServiceReading) -> [RawRow] {
        let targeted = service.readableKeys.map { RawRow(name: $0.key, value: $0.value?.shown ?? "") }
        let covered = Set(targeted.map(\.name))
        return targeted + [RawRow](service.bulk.filter { !covered.contains($0.key) })
    }
}
