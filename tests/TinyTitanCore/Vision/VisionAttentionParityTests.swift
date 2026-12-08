import Foundation
import Testing

@testable import TinyTitanCore

/// The Metal path must be the scalar oracle's arithmetic to within
/// float32 noise. Run it with the real Qwen 4 tower:
///
///     TINYTITAN_VISION_WEIGHTS=models/qwen4-35b-a3b_4E16R/vision/vision_weights.safetensors \
///       swift test --no-parallel --filter VisionAttentionParity
///
/// The oracle test next door proves the tower against the reference model; this
/// one proves the optimisation did not move it, and reports both timings so a
/// future change to either path is a measurement rather than an assumption.
@Suite("Vision attention parity")
struct VisionAttentionParityTests {
    private static var weights: URL? {
        ProcessInfo.processInfo.environment["TINYTITAN_VISION_WEIGHTS"].map {
            URL(fileURLWithPath: $0)
        }
    }

    @Test(.enabled(if: weights != nil))
    func metalPathMatchesTheScalarOracle() throws {
        let url = try #require(Self.weights)
        let config = VisionTowerConfig(
            depth: 27, hiddenSize: 1_152, numHeads: 16, intermediateSize: 4_304,
            patchSize: 16, temporalPatchSize: 2, spatialMergeSize: 2,
            positionEmbeddings: 2_304, outHiddenSize: 2_048, ropeTheta: 10_000,
            layerNormEps: 1e-6)
        let tokens = 256
        let patches = (0..<(tokens * config.patchElements)).map {
            sin(Float($0) * 0.013) * 0.5
        }
        let sampler = try VisionPositions.sampler(
            plane: VisionPositions.Plane(height: 16, width: 16, temporal: 1),
            side: config.positionGridSide, merge: config.spatialMergeSize,
            alignCorners: config.positionAlignCorners)
        let store = try VisionWeightStore(path: url)
        let scalar = try VisionTower(
            config: config, store: store, scalarAttention: true)
        let metal = try VisionTower(
            config: config, store: store, scalarAttention: false)

        let scalarStart = Date()
        let expected = try scalar.forward(
            patches: patches, tokens: tokens,
            positionIndices: sampler.indices, positionWeights: sampler.weights,
            positionIDs: sampler.positionIDs)
        let scalarSeconds = Date().timeIntervalSince(scalarStart)

        let metalStart = Date()
        let actual = try metal.forward(
            patches: patches, tokens: tokens,
            positionIndices: sampler.indices, positionWeights: sampler.weights,
            positionIDs: sampler.positionIDs)
        let metalSeconds = Date().timeIntervalSince(metalStart)

        #expect(expected.count == actual.count)
        var maximum: Float = 0
        var total: Double = 0
        for index in 0..<expected.count {
            let delta = abs(expected[index] - actual[index])
            maximum = max(maximum, delta)
            total += Double(delta)
        }
        let mean = Float(total / Double(expected.count))
        print(
            "vision attention parity: max |diff| \(maximum), mean |diff| \(mean), "
                + "scalar \(scalarSeconds)s, metal \(metalSeconds)s "
                + "(\(scalarSeconds / max(metalSeconds, 0.001))x)")

        // A different summation order in a 72-wide dot product is float32
        // noise; the bounds are loose enough not to flake and tight enough that
        // a wrong index or scale cannot pass.
        #expect(mean < 1e-4, "mean absolute difference \(mean)")
        #expect(maximum < 5e-3, "maximum absolute difference \(maximum)")
    }
}
