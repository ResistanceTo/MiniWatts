import Foundation

/// Figures from an analytics log, which are shown with as many decimals as Apple gave them.
extension Formatting {
    /// The number as the log has it, with its unit where it has one.
    static func logged(_ value: Double?, _ unit: String? = nil, grouped: Bool = true) -> String {
        guard let value else { return placeholder }
        let number = value.formatted(.number.grouping(grouped ? .automatic : .never))
        return unit.map { "\(number) \($0)" } ?? number
    }

    /// A difference between two of them, with its sign: "+12", "-3".
    static func change(_ value: Double) -> String {
        value.formatted(.number.sign(strategy: .always()))
    }
}
