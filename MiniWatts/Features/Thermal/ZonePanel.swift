import SwiftUI

/// Every temperature sensor in one zone of the phone. Takes the zone rather than reading the
/// monitor, so one whose sensors have not moved is left alone by the tick.
struct ZonePanel: View {
    let group: ZoneTemperatures
    let unit: TemperatureDisplayUnit

    var body: some View {
        Panel(group.zone.title, systemImage: group.zone.symbol,
              trailing: group.representative.map { Text(verbatim: unit.reading($0)) }) {
            VStack(spacing: 10) {
                ForEach(group.readings) { reading in
                    BarRow(title: reading.titleText,
                           detail: unit.reading(reading.value),
                           fraction: (reading.value - 20) / 30,
                           tint: .mwTemperature(reading.value),
                           subtitle: reading.sourceText)
                }
            }
        }
    }
}

extension SensorReading {
    /// The translated name when the sensor is one we recognise, the bare hardware name when
    /// it is not.
    var titleText: Text {
        SensorCatalog.label(for: name).map { Text($0) } ?? Text(verbatim: name)
    }

    /// The hardware name, with what tells this sensor from others of the same name.
    var sourceText: Text {
        Text(verbatim: key.isEmpty ? "\(name) · #\(index)" : "\(name) · \(key) · #\(index)")
    }
}
