import Foundation

/// Where the Remote Pairing listener is reached: a loopback host, and the port when it is
/// known. Without one the port is looked for.
nonisolated struct RemoteEndpoint: Hashable, Sendable {
    let host: String
    let port: UInt16?

    init(host: String, port: UInt16?) {
        self.host = host
        self.port = port
    }

    /// What someone typed: a name or an address, optionally with a port. An IPv6 address
    /// needs brackets to carry a port, `[fd00::1]:49152`, and may go without them when it
    /// has none. Nil for anything that is not an endpoint, a port out of range included:
    /// cutting it at the last colon instead dialled the host "fd00:" for `fd00::10`.
    init?(parsing text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: { $0.isWhitespace || $0 == "," || $0 == "/" }) else { return nil }
        var port: Substring?
        if text.hasPrefix("[") {
            guard let bracket = text.firstIndex(of: "]") else { return nil }
            host = String(text[text.index(after: text.startIndex)..<bracket])
            let rest = text[text.index(after: bracket)...]
            guard rest.isEmpty || rest.first == ":" else { return nil }
            port = rest.isEmpty ? nil : rest.dropFirst()
        } else if text.filter({ $0 == ":" }).count == 1, let colon = text.firstIndex(of: ":") {
            host = String(text[..<colon])
            port = text[text.index(after: colon)...]
        } else {
            host = text
        }
        guard !host.isEmpty else { return nil }
        if let port {
            guard let number = UInt16(port), number > 0 else { return nil }
            self.port = number
        } else {
            self.port = nil
        }
    }

    var text: String {
        let host = host.contains(":") ? "[\(host)]" : host
        return port.map { "\(host):\($0)" } ?? host
    }
}
