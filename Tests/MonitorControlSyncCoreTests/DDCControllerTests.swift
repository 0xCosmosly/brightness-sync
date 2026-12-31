import Testing
@testable import MonitorControlSyncCore

@Suite("DDCController reply parsing")
struct DDCControllerTests {
    private func makeReply(
        rc: UInt8 = 0x00,
        vcp: UInt8 = 0x10,
        maxValue: UInt16 = 100,
        currentValue: UInt16 = 60,
        corruptChecksum: Bool = false
    ) -> [UInt8] {
        var bytes: [UInt8] = [
            0x6E, 0x88, 0x02, rc, vcp, 0x00,
            UInt8((maxValue >> 8) & 0xFF), UInt8(maxValue & 0xFF),
            UInt8((currentValue >> 8) & 0xFF), UInt8(currentValue & 0xFF),
            0x00
        ]
        let checksum = bytes[0..<10].reduce(UInt8(0x50), ^)
        bytes[10] = corruptChecksum ? (checksum ^ 0xFF) : checksum
        return bytes
    }

    @Test("Valid DDC reply parses brightness and maxValue")
    func validReply() {
        let parsed = DDCController.parseLuminanceReply(makeReply(maxValue: 100, currentValue: 45))
        #expect(parsed != nil)
        #expect(parsed?.maxValue == 100)
        #expect(parsed?.currentValue == 45)
        #expect(abs((parsed?.brightness ?? 0) - 0.45) < 0.0001)
    }

    @Test("Corrupted checksum is rejected")
    func badChecksum() {
        #expect(DDCController.parseLuminanceReply(makeReply(corruptChecksum: true)) == nil)
    }

    @Test("Non-zero result code or wrong VCP is rejected")
    func badHeaderFields() {
        #expect(DDCController.parseLuminanceReply(makeReply(rc: 0x01)) == nil)
        #expect(DDCController.parseLuminanceReply(makeReply(vcp: 0x12)) == nil)
    }

    @Test("Zero maxValue and short buffers are rejected")
    func zeroMaxAndShortBuffer() {
        #expect(DDCController.parseLuminanceReply(makeReply(maxValue: 0)) == nil)
        #expect(DDCController.parseLuminanceReply([0x6E, 0x88, 0x02]) == nil)
    }

    @Test("Current value above maxValue clamps to 1.0")
    func clampsAboveMax() {
        let parsed = DDCController.parseLuminanceReply(makeReply(maxValue: 100, currentValue: 150))
        #expect(parsed?.brightness == 1.0)
    }
}
