import Foundation
import WidgetKit

struct BatteryEntry: TimelineEntry {
    let date: Date
    let reading: ChargeReading?
    /// True when the extension read the sensors itself for this entry; false when the
    /// reading is the app's last write, from the App Group container.
    let isLive: Bool
    let lastSession: WidgetSnapshot.Session?

    static func current() -> BatteryEntry {
        let stored = WidgetSnapshot.load()
        let live = ReadingProbe.read()
        return BatteryEntry(date: .now, reading: live ?? stored?.reading, isLive: live != nil,
                            lastSession: stored?.lastSession)
    }

    static let preview = BatteryEntry(
        date: .now,
        reading: ChargeReading(date: .now, percent: 72, externalConnected: true, isCharging: true,
                               watts: 18.4, source: .charger, batteryTemperature: 33.6),
        isLive: true,
        lastSession: WidgetSnapshot.Session(startPercent: 31, endPercent: 88,
                                            storedWattHours: 7.9, efficiencyPercent: 77))
}

struct BatteryProvider: TimelineProvider {
    func placeholder(in context: Context) -> BatteryEntry { .preview }

    func getSnapshot(in context: Context, completion: @escaping (BatteryEntry) -> Void) {
        completion(context.isPreview ? .preview : .current())
    }

    /// One entry per refresh. Charge power is not something to extrapolate into the
    /// future, so there is nothing to schedule ahead — only when to ask again: sooner
    /// while plugged in, when there is something moving to show. iOS treats the date
    /// as a request and fits it to the widget's budget.
    func getTimeline(in context: Context, completion: @escaping (Timeline<BatteryEntry>) -> Void) {
        let entry = BatteryEntry.current()
        let isPluggedIn = entry.reading?.externalConnected == true
        let next = Date.now.addingTimeInterval(isPluggedIn ? 5 * 60 : 30 * 60)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}
