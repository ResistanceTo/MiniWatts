import Foundation
import Testing

@Suite("Remote Pairing endpoint")
struct RemoteEndpointTests {
    @Test("A name or an address, with a port or without", arguments: [
        ("10.7.0.1", "10.7.0.1", nil), ("10.7.0.1:49152", "10.7.0.1", 49152), ("rp.loop:65535", "rp.loop", 65535),
        ("  rp.loop\n", "rp.loop", nil),
        // An IPv6 address without brackets has no port: it is not cut at its last colon.
        ("fd00::10", "fd00::10", nil), ("[fd00::1]:49152", "fd00::1", 49152), ("[fd00::1]", "fd00::1", nil),
    ] as [(String, String, UInt16?)])
    func parses(text: String, host: String, port: UInt16?) {
        #expect(RemoteEndpoint(parsing: text) == RemoteEndpoint(host: host, port: port))
    }

    @Test("Anything else is refused", arguments: [
        "", "   ", ":49152", "host:", "host:0", "host:65536", "host:-1", "host:port", "http://host", "host/path",
        "two hosts", "one,two", "[fd00::1", "[fd00::1]x", "[]:49152", "[]",
    ])
    func refuses(text: String) {
        #expect(RemoteEndpoint(parsing: text) == nil)
    }

    @Test("What is written is read back the same", arguments: ["10.7.0.1", "rp.loop:49152", "[fd00::1]:49152", "[fd00::1]"])
    func roundTrips(text: String) throws {
        let endpoint = try #require(RemoteEndpoint(parsing: text))
        #expect(endpoint.text == text)
    }
}

@Suite("Looking for the port")
struct PortScanPolicyTests {
    @Test("Scans that find nothing wait longer each time, up to a quarter of an hour")
    func backsOff() {
        var policy = PortScanPolicy()
        var now = Tick.start
        #expect(policy.allowsScan(at: now))
        for wait: TimeInterval in [60, 120, 240, 480, 900, 900] {
            policy.scanFoundNothing(at: now)
            #expect(!policy.allowsScan(at: now.addingTimeInterval(wait - 1)))
            now += wait
            #expect(policy.allowsScan(at: now))
        }
    }

    @Test("An answer or a changed setting starts over")
    func resets() {
        var policy = PortScanPolicy()
        policy.scanFoundNothing(at: Tick.start)
        policy.scanFoundNothing(at: Tick.start)
        policy.reset()
        #expect(policy.allowsScan(at: Tick.start))
        policy.scanFoundNothing(at: Tick.start)
        #expect(policy.allowsScan(at: Tick.start.addingTimeInterval(60)))
    }
}
