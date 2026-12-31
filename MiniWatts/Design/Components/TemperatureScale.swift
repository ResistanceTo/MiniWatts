import SwiftUI

/// The colour key for the map, written in the scale the rest of the screen uses.
/// The colour steps themselves stay where they are in Celsius.
struct TemperatureScale: View {
    var unit: TemperatureDisplayUnit = .celsius

    var body: some View {
        HStack(spacing: 6) {
            ForEach([25.0, 31.0, 36.0, 41.0, 46.0], id: \.self) { celsius in
                HStack(spacing: 3) {
                    Circle()
                        .fill(Color.mwTemperature(celsius))
                        .frame(width: 6, height: 6)
                    Text(verbatim: unit.number(celsius, decimals: 0) + (celsius >= 46 ? "+" : ""))
                        .mwMono(size: 9)
                        .foregroundStyle(Color.mwMuted)
                }
            }
            Text(verbatim: unit.symbol).mwMono(size: 9).foregroundStyle(Color.mwMuted)
        }
    }
}
