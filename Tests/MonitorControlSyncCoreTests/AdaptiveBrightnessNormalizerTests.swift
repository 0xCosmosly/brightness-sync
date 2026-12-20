import Foundation
import Testing
@testable import MonitorControlSyncCore

@Suite("AdaptiveBrightnessNormalizer")
struct AdaptiveBrightnessNormalizerTests {
    @Test("Gamma estimation from a slider and linear-brightness pair")
    func gammaEstimation() throws {
        let gamma = try #require(AdaptiveBrightnessNormalizer.gamma(raw: 0.744, linear: 0.261))
        #expect(abs(gamma - 4.55) < 0.05)
        #expect(AdaptiveBrightnessNormalizer.gamma(raw: 0.01, linear: 0.00001) == nil)
        #expect(AdaptiveBrightnessNormalizer.gamma(raw: 0.744, linear: 1.0) == nil)
    }

    @Test("Normalization round-trips through the current EDR headroom")
    func normalizedRoundTrip() {
        let normalized = AdaptiveBrightnessNormalizer.normalized(raw: 0.744, headroom: 1.2, gamma: 4.55)
        let raw = AdaptiveBrightnessNormalizer.actual(normalized: normalized, headroom: 1.2, gamma: 4.55)
        #expect(abs(normalized - 0.7745) < 0.001)
        #expect(abs(raw - 0.744) < 0.001)
    }

    @Test("Dropping adaptive EDR headroom raises the physical slider to keep brightness steady")
    func headroomDropCompensates() {
        let normalizer = AdaptiveBrightnessNormalizer()
        var writes: [Float] = []
        let first = normalizer.normalizedBrightness(
            for: 1,
            raw: 0.744,
            headroom: 1.2,
            gamma: 4.55
        ) { writes.append($0); return true }
        #expect(abs(first - 0.7745) < 0.001)
        #expect(writes.isEmpty)

        // macOS exits EDR mode: raw brightness is still 0.744 but headroom is now 1.0.
        let after = normalizer.normalizedBrightness(
            for: 1,
            raw: 0.744,
            headroom: 1.0,
            gamma: 4.55
        ) { writes.append($0); return true }

        #expect(abs(after - first) < 0.001)
        #expect(writes.count == 1)
        #expect(abs((writes.first ?? 0) - first) < 0.001)
    }

    @Test("HDR headroom is ignored and does not move the slider")
    func hdrHeadroomIgnored() {
        let normalizer = AdaptiveBrightnessNormalizer()
        var writes: [Float] = []
        let base = normalizer.normalizedBrightness(
            for: 1,
            raw: 0.6,
            headroom: 1.0,
            gamma: 4.55
        ) { writes.append($0); return true }

        let hdr = normalizer.normalizedBrightness(
            for: 1,
            raw: 0.6,
            headroom: 5.9,
            gamma: 4.55
        ) { writes.append($0); return true }
        #expect(abs(hdr - base) < 0.001)
        #expect(writes.isEmpty)

        let afterHDR = normalizer.normalizedBrightness(
            for: 1,
            raw: 0.6,
            headroom: 1.0,
            gamma: 4.55
        ) { writes.append($0); return true }
        #expect(abs(afterHDR - base) < 0.001)
        #expect(writes.isEmpty)
    }

    @Test("Abrupt headroom jumps are ignored as HDR, gradual rises are followed")
    func abruptAndGradualRises() {
        let normalizer = AdaptiveBrightnessNormalizer()
        var writes: [Float] = []
        _ = normalizer.normalizedBrightness(
            for: 1,
            raw: 0.6,
            headroom: 1.0,
            gamma: 4.55
        ) { writes.append($0); return true }

        // HDR activation ramps headroom far too quickly to be adaptive brightness.
        _ = normalizer.normalizedBrightness(
            for: 1,
            raw: 0.6,
            headroom: 1.2,
            gamma: 4.55
        ) { writes.append($0); return true }
        #expect(writes.isEmpty)
        // Dropping back from that HDR hold must not move the slider either.
        _ = normalizer.normalizedBrightness(
            for: 1,
            raw: 0.6,
            headroom: 1.0,
            gamma: 4.55
        ) { writes.append($0); return true }
        #expect(writes.isEmpty)

        // A gradual adaptive rise is followed, keeping perceived brightness steady.
        let gradual = AdaptiveBrightnessNormalizer()
        _ = gradual.normalizedBrightness(for: 1, raw: 0.6, headroom: 1.0, gamma: 4.55) { writes.append($0); return true }
        _ = gradual.normalizedBrightness(for: 1, raw: 0.6, headroom: 1.04, gamma: 4.55) { writes.append($0); return true }
        _ = gradual.normalizedBrightness(for: 1, raw: 0.6, headroom: 1.08, gamma: 4.55) { writes.append($0); return true }
        #expect(writes.count == 2)
        #expect(writes.allSatisfy { $0 < 0.6 })
    }

    @Test("Writes are converted to the physical slider for the current headroom")
    func writesAreConverted() {
        let normalizer = AdaptiveBrightnessNormalizer()
        let boosted = normalizer.actualBrightness(for: 1, normalized: 0.7745, headroom: 1.2, gamma: 4.55)
        #expect(abs(boosted.actual - 0.744) < 0.002)
        let plain = normalizer.actualBrightness(for: 1, normalized: 0.7745, headroom: 1.0, gamma: 4.55)
        #expect(abs(plain.actual - 0.7745) < 0.001)
        let hdr = normalizer.actualBrightness(for: 1, normalized: 0.6, headroom: 5.9, gamma: 4.55)
        #expect(hdr.hdrHold)
        #expect(abs(hdr.actual - 0.6) < 0.001)
    }
}
