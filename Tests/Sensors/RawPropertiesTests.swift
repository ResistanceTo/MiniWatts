import Foundation
import Testing

@Suite("Raw properties")
struct RawPropertiesTests {
    @Test("A negative number that arrives wrapped is read as negative")
    func unwrapsSignedValues() {
        let properties = RawProperties([
            "wrapped64": NSNumber(value: UInt64(18_446_744_073_709_550_958)),
            "wrapped32": NSNumber(value: UInt32(bitPattern: -658)),
            "plain": NSNumber(value: -658),
        ])
        #expect(properties.int("wrapped64") == -658)
        #expect(properties.int("wrapped32") == -658)
        #expect(properties.int("plain") == -658)
        #expect(properties.thousandths("wrapped64") == -0.658)
    }

    @Test("An `UpdateTime` is within the range that is left alone")
    func keepsTimestamps() {
        #expect(RawProperties(["UpdateTime": 1_798_459_845]).int("UpdateTime") == 1_798_459_845)
    }

    @Test("A value of another type is no value")
    func checksTypes() {
        let properties = RawProperties(["text": "9000", "number": 9000, "list": [["Index": 1], ["Index": 2]], "dictionary": ["a": 1]])
        #expect(properties.int("text") == nil)
        #expect(properties.string("number") == nil)
        #expect(properties.properties("list") == nil)
        #expect(properties.list("dictionary").isEmpty)
        #expect(properties.list("list").map { $0.int("Index") } == [1, 2])
        #expect(properties.properties("dictionary")?.int("a") == 1)
        #expect(properties.int("absent") == nil)
        #expect(properties.bool("absent") == nil)
    }
}
