import Darwin
import Foundation
import Testing

@Suite("Local Network check")
struct LocalNetworkCheckTests {
    @Test("Without a Wi-Fi interface no socket is opened", arguments: [nil, 0, -1, Int.max])
    func skipsWithoutWiFi(index: Int?) {
        let result = LocalNetworkCheck.run(wifiIndex: index) { _ in
            Issue.record("A missing Wi-Fi interface must skip the socket")
            return .attempted
        }
        #expect(result == .noWiFi)
    }

    @Test("It connects once to a random link-local address on that interface, and passes the outcome on",
          arguments: [LocalNetworkCheck.attempted, .failed(EPERM), .failed(ENETUNREACH)])
    func connectsOnce(outcome: LocalNetworkCheck) {
        var addresses: [sockaddr_in6] = []
        let result = LocalNetworkCheck.run(wifiIndex: 7) { address in
            addresses.append(address)
            return outcome
        }
        #expect(result == outcome)
        #expect(addresses.count == 1)
        for address in addresses {
            #expect(address.sin6_family == sa_family_t(AF_INET6))
            #expect(Int(address.sin6_len) == MemoryLayout<sockaddr_in6>.size)
            #expect(address.sin6_scope_id == 7)
            #expect(address.sin6_port == UInt16(9).bigEndian)
            let bytes = withUnsafeBytes(of: address.sin6_addr) { Array($0) }
            #expect(bytes.prefix(8) == [0xfe, 0x80, 0, 0, 0, 0, 0, 0])
            #expect(bytes.suffix(8).contains { $0 != 0 })
        }
    }
}

@Suite("Paired reader status")
struct PairingStatusTests {
    @Test("Only a refusal by iOS pauses the retries")
    func pausesOnRefusal() {
        #expect(RemoteBattery.Status.denied("Lockdown TCP").pausesRetries)
        for status in [RemoteBattery.Status.failed("connection reset"), .connecting, .discovering, .ok, .disabled, .notConfigured] {
            #expect(!status.pausesRetries, "\(status)")
        }
    }

    @Test("A failure carries its reason, and nothing else has one")
    func carriesReason() {
        #expect(RemoteBattery.Status.denied("Lockdown TCP").failureDetail == "Lockdown TCP")
        #expect(RemoteBattery.Status.failed("connection reset").failureDetail == "connection reset")
        #expect(RemoteBattery.Status.ok.failureDetail == nil)
        #expect(RemoteBattery.Status.connecting.failureDetail == nil)
    }
}
