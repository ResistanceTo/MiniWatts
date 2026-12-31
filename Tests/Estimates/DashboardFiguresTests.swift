import Foundation
import Testing

@Suite("What the Power page counts down to and measures against")
struct DashboardFiguresTests {
    /// A percent a minute, now at 64.
    private let forecast = ChargeForecast(levelChanges: [(Tick.start.addingTimeInterval(-60), 63), (Tick.start, 64)])

    private func held(_ tick: Tick) -> PowerSnapshot {
        var snapshot = tick.snapshot
        snapshot.holdState = .held
        return snapshot
    }

    @Test("There is a level to count from only while the battery is filling")
    func findsChargingLevel() {
        #expect(DashboardFigures.chargingLevel(Tick(percent: 64).snapshot) == 64)
        #expect(DashboardFigures.chargingLevel(Tick(percent: 100).snapshot) == nil)
        #expect(DashboardFigures.chargingLevel(Tick(percent: nil).snapshot) == nil)
        #expect(DashboardFigures.chargingLevel(Tick(charging: false, percent: 64).snapshot) == nil)
        #expect(DashboardFigures.chargingLevel(Tick(connected: false, percent: 64).snapshot) == nil)
        #expect(DashboardFigures.chargingLevel(held(Tick(percent: 64))) == nil)
    }

    @Test("While charging, the time is the forecast's own, whatever else gives one")
    func prefersForecast() {
        // 16 points to 80 and 57.5 units beyond, a minute each.
        let toFull = DashboardFigures.TimeRemaining.toFull((16 + 57.5) * 60)
        #expect(DashboardFigures.timeRemaining(Tick(percent: 64).snapshot, forecast: forecast) == toFull)
        #expect(DashboardFigures.timeRemaining(Tick(percent: 64, registry: ["TimeRemaining": 46]).snapshot, forecast: forecast) == toFull)
    }

    @Test("The gauge's time through a paired reading does not stand in for the forecast")
    func refusesGaugeTime() {
        // It read 46 min at 15 % and at 27 %.
        let registry: [String: Any] = ["TimeRemaining": 46]
        #expect(DashboardFigures.timeRemaining(Tick(percent: 27, registry: registry, isPaired: true).snapshot, forecast: nil) == nil)
        #expect(DashboardFigures.timeRemaining(Tick(percent: 27, registry: registry).snapshot, forecast: nil) == .toFull(46 * 60))
    }

    @Test("On battery it is the time to empty, and on a charger that is not charging there is none")
    func countsDownOnBattery() {
        let registry: [String: Any] = ["TimeRemaining": 300]
        #expect(DashboardFigures.timeRemaining(Tick(connected: false, registry: registry, isPaired: true).snapshot, forecast: nil) == .toEmpty(300 * 60))
        #expect(DashboardFigures.timeRemaining(Tick(charging: false, registry: registry).snapshot, forecast: nil) == nil)
        #expect(DashboardFigures.timeRemaining(held(Tick(percent: 64)), forecast: forecast) == nil)
        #expect(DashboardFigures.timeRemaining(Tick(connected: false).snapshot, forecast: nil) == nil)
    }

    @Test("The dial's full scale is the charger's rating, with a floor under a low one")
    func scalesDial() {
        #expect(DashboardFigures.dialFullScale(Tick(connected: false).snapshot) == 15)
        #expect(DashboardFigures.dialFullScale(Tick(input: .init(9, 2), adapter: Charger.usbC20W).snapshot) == 20)
        #expect(DashboardFigures.dialFullScale(Tick(input: .init(9, 2)).snapshot) == 30)
        #expect(DashboardFigures.dialFullScale(Tick(input: .init(5, 0.5), adapter: ["Watts": 3]).snapshot) == 5)
        // Without an input reading: a pad whose ceiling comes to 4.5 W.
        #expect(DashboardFigures.dialFullScale(Tick(cell: .init(4, 1), adapter: Charger.pad).snapshot) == 10)
        #expect(DashboardFigures.dialFullScale(Tick(cell: .init(4, 1)).snapshot) == 25)
    }
}
