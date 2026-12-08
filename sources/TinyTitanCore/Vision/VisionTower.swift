import Foundation
import Metal

/// A configurable vision transformer: patch embedding, interpolated learned
/// position embedding, axial-2D-RoPE attention, MLP blocks and the 2×2 merger.
///
/// Dense GEMMs and attention run on the GPU through MetalPerformanceShaders
/// when a device exists; the CPU implementation (Accelerate BLAS for the GEMMs
/// and scalar loops for attention) stays as the oracle and as the fallback, and
/// `TINYTITAN_VISION_SCALAR=1` pins it for an A/B. The same geometry serves the
/// 27×1152 and 23×1024 towers.
package final class VisionTower {
    private struct Block {
        let norm1Weight: [Float]
        let norm1Bias: [Float]
        let norm2Weight: [Float]
        let norm2Bias: [Float]
        let qkvWeight: Matrix
        let qkvBias: [Float]
        let projWeight: Matrix
        let projBias: [Float]
        let fc1Weight: Matrix
        let fc1Bias: [Float]
        let fc2Weight: Matrix
        let fc2Bias: [Float]
    }

    /// One tower weight: the CPU array, or the GPU buffer it was uploaded to.
    /// The GPU case releases the array, so a Metal tower does not hold the
    /// 893 MB sidecar twice.
    private enum Matrix {
        case cpu([Float])
        case gpu(MTLBuffer)
    }

    package let config: VisionTowerConfig
    /// Attention with the original scalar loops, for the A/B and the oracle.
    /// Off unless asked (`TINYTITAN_VISION_SCALAR=1` or the init argument) so
    /// the shipped path is the Metal one.
    package let scalarAttention: Bool
    private let metal: VisionMetal?
    private let patchWeight: Matrix
    private let patchBias: [Float]
    private let positionWeight: [Float]
    private let mergerNormWeight: [Float]
    private let mergerNormBias: [Float]
    private let mergerFC1Weight: Matrix
    private let mergerFC1Bias: [Float]
    private let mergerFC2Weight: Matrix
    private let mergerFC2Bias: [Float]
    private let blocks: [Block]

    package init(
        config: VisionTowerConfig, store: VisionWeightStore,
        scalarAttention: Bool? = nil
    ) throws {
        self.config = config
        let scalar =
            scalarAttention
            ?? (ProcessInfo.processInfo.environment["TINYTITAN_VISION_SCALAR"] == "1")
        let backend = scalar ? nil : VisionMetal.shared
        self.scalarAttention = scalar
        self.metal = backend
        func matrix(_ values: [Float]) -> Matrix {
            if let backend, let buffer = backend.buffer(values) { return .gpu(buffer) }
            return .cpu(values)
        }
        self.patchWeight = matrix(try store.float(named: "patch_embed.proj.weight"))
        self.patchBias = try store.float(named: "patch_embed.proj.bias")
        self.positionWeight = try store.float(named: "pos_embed.weight")
        self.mergerNormWeight = try store.float(named: "merger.norm.weight")
        self.mergerNormBias = try store.float(named: "merger.norm.bias")
        self.mergerFC1Weight = matrix(try store.float(named: "merger.linear_fc1.weight"))
        self.mergerFC1Bias = try store.float(named: "merger.linear_fc1.bias")
        self.mergerFC2Weight = matrix(try store.float(named: "merger.linear_fc2.weight"))
        self.mergerFC2Bias = try store.float(named: "merger.linear_fc2.bias")
        var loaded: [Block] = []
        loaded.reserveCapacity(config.depth)
        for layer in 0..<config.depth {
            func weight(_ suffix: String) throws -> [Float] {
                try store.float(named: "blocks.\(layer).\(suffix)")
            }
            loaded.append(
                Block(
                    norm1Weight: try weight("norm1.weight"),
                    norm1Bias: try weight("norm1.bias"),
                    norm2Weight: try weight("norm2.weight"),
                    norm2Bias: try weight("norm2.bias"),
                    qkvWeight: matrix(try weight("attn.qkv.weight")),
                    qkvBias: try weight("attn.qkv.bias"),
                    projWeight: matrix(try weight("attn.proj.weight")),
                    projBias: try weight("attn.proj.bias"),
                    fc1Weight: matrix(try weight("mlp.linear_fc1.weight")),
                    fc1Bias: try weight("mlp.linear_fc1.bias"),
                    fc2Weight: matrix(try weight("mlp.linear_fc2.weight")),
                    fc2Bias: try weight("mlp.linear_fc2.bias")))
        }
        self.blocks = loaded
    }

    /// `patches` is [tokens, patchElements] row-major; `positionIndices` and
    /// `positionWeights` are [tokens, mergeUnit] bilinear samples into the
    /// learned position grid; `positionIDs` is [tokens, 2] (h, w).
    package func forward(
        patches: [Float], tokens: Int,
        positionIndices: [Int32], positionWeights: [Float],
        positionIDs: [Int32], segmentLengths: [Int]? = nil
    ) throws -> [Float] {
        guard patches.count == tokens * config.patchElements,
            positionIndices.count == tokens * config.mergeUnit,
            positionWeights.count == tokens * config.mergeUnit,
            positionIDs.count == tokens * 2,
            tokens % config.mergeUnit == 0
        else {
            throw VisionTowerError.badGeometry("input shapes do not match the tower")
        }
        if let segmentLengths {
            guard segmentLengths.allSatisfy({ $0 > 0 }),
                segmentLengths.reduce(0, +) == tokens
            else {
                throw VisionTowerError.badGeometry(
                    "attention segments do not cover the token sequence")
            }
        }
        var hidden = try linear(
            patches, rows: tokens, columns: config.patchElements,
            weight: patchWeight, out: config.hiddenSize, bias: patchBias)
        let position = positionEmbedding(
            tokens: tokens, indices: positionIndices, weights: positionWeights)
        for index in 0..<hidden.count {
            hidden[index] += position[index]
        }

        for block in blocks {
            let normed = VisionMath.layerNorm(
                hidden, rows: tokens, columns: config.hiddenSize,
                weight: block.norm1Weight, bias: block.norm1Bias,
                eps: config.layerNormEps)
            let qkv = try linear(
                normed, rows: tokens, columns: config.hiddenSize,
                weight: block.qkvWeight, out: config.hiddenSize * 3,
                bias: block.qkvBias)
            let attention = try attention(
                qkv, tokens: tokens, positionIDs: positionIDs,
                segmentLengths: segmentLengths)
            let projected = try linear(
                attention, rows: tokens, columns: config.hiddenSize,
                weight: block.projWeight, out: config.hiddenSize, bias: block.projBias)
            for index in 0..<hidden.count { hidden[index] += projected[index] }

            let normed2 = VisionMath.layerNorm(
                hidden, rows: tokens, columns: config.hiddenSize,
                weight: block.norm2Weight, bias: block.norm2Bias,
                eps: config.layerNormEps)
            let expanded = try linear(
                normed2, rows: tokens, columns: config.hiddenSize,
                weight: block.fc1Weight, out: config.intermediateSize,
                bias: block.fc1Bias)
            let activated = VisionMath.geluTanh(expanded)
            let contracted = try linear(
                activated, rows: tokens, columns: config.intermediateSize,
                weight: block.fc2Weight, out: config.hiddenSize,
                bias: block.fc2Bias)
            for index in 0..<hidden.count { hidden[index] += contracted[index] }
        }

        let normalized = VisionMath.layerNorm(
            hidden, rows: tokens, columns: config.hiddenSize,
            weight: mergerNormWeight, bias: mergerNormBias,
            eps: config.layerNormEps)
        var merged = [Float](repeating: 0, count: (tokens / config.mergeUnit) * config.mergedHidden)
        for row in 0..<(tokens / config.mergeUnit) {
            let source = row * config.mergedHidden
            for index in 0..<config.mergedHidden {
                merged[source + index] = normalized[source + index]
            }
        }
        let mergedFC1 = try linear(
            merged, rows: tokens / config.mergeUnit, columns: config.mergedHidden,
            weight: mergerFC1Weight, out: config.mergedHidden, bias: mergerFC1Bias)
        let mergedActivated = VisionMath.geluTanh(mergedFC1)
        return try linear(
            mergedActivated, rows: tokens / config.mergeUnit,
            columns: config.mergedHidden, weight: mergerFC2Weight,
            out: config.outHiddenSize, bias: mergerFC2Bias)
    }

    /// `y = x * W^T + b` on whichever backend owns the weight. The GPU case has
    /// no CPU copy of the matrix, so a failed submission is an error rather than
    /// a silent fallback that would need the array back.
    private func linear(
        _ x: [Float], rows: Int, columns: Int,
        weight: Matrix, out: Int, bias: [Float]
    ) throws -> [Float] {
        switch weight {
        case .cpu(let values):
            return VisionMath.linear(
                x, rows: rows, columns: columns, weight: values,
                out: out, bias: bias)
        case .gpu(let buffer):
            guard let metal,
                let y = metal.linear(
                    x: x, rows: rows, columns: columns, weight: buffer,
                    out: out, bias: bias)
            else { throw VisionTowerError.gpu("linear submission failed") }
            return y
        }
    }

    private func positionEmbedding(
        tokens: Int, indices: [Int32], weights: [Float]
    ) -> [Float] {
        var result = [Float](repeating: 0, count: tokens * config.hiddenSize)
        for token in 0..<tokens {
            for corner in 0..<config.mergeUnit {
                let row = Int(indices[token * config.mergeUnit + corner])
                let weight = weights[token * config.mergeUnit + corner]
                let source = row * config.hiddenSize
                let target = token * config.hiddenSize
                for index in 0..<config.hiddenSize {
                    result[target + index] += positionWeight[source + index] * weight
                }
            }
        }
        return result
    }

    private func attention(
        _ qkv: [Float], tokens: Int, positionIDs: [Int32],
        segmentLengths: [Int]?
    ) throws -> [Float] {
        let hidden = config.hiddenSize
        let headDim = config.headDim
        let scale = 1 / Float(headDim).squareRoot()
        var result = [Float](repeating: 0, count: tokens * hidden)
        for head in 0..<config.numHeads {
            var q = [Float](repeating: 0, count: tokens * headDim)
            var k = [Float](repeating: 0, count: tokens * headDim)
            var v = [Float](repeating: 0, count: tokens * headDim)
            for token in 0..<tokens {
                let base = token * hidden * 3 + head * headDim
                let target = token * headDim
                for dim in 0..<headDim {
                    q[target + dim] = qkv[base + dim]
                    k[target + dim] = qkv[base + hidden + dim]
                    v[target + dim] = qkv[base + hidden * 2 + dim]
                }
            }
            VisionMath.applyAxialRoPE(
                q: &q, k: &k, tokens: tokens, headDim: headDim,
                positionIDs: positionIDs, theta: config.ropeTheta)
            // Video attention is per frame (`cu_seqlens` splits the packed
            // sequence); an image is one segment.
            var start = 0
            for length in segmentLengths ?? [tokens] {
                let end = start + length
                if let metal {
                    guard
                        let headOutput = metal.attention(
                            q: q, k: k, v: v, tokens: length, headDim: headDim,
                            scale: scale)
                    else {
                        throw VisionTowerError.gpu("attention submission failed")
                    }
                    for row in 0..<length {
                        let target = (start + row) * hidden + head * headDim
                        let source = row * headDim
                        for dim in 0..<headDim {
                            result[target + dim] = headOutput[source + dim]
                        }
                    }
                    start = end
                    continue
                }
                if scalarAttention {
                    // The oracle path: the reference port's own loops, kept so
                    // a BLAS result can be compared against it and a regression
                    // is attributed to the arithmetic change rather than the
                    // model.
                    var scores = [Float](repeating: 0, count: length * length)
                    for row in start..<end {
                        let rowBase = (row - start) * length
                        for column in start..<end {
                            var sum: Float = 0
                            for dim in 0..<headDim {
                                sum += q[row * headDim + dim] * k[column * headDim + dim]
                            }
                            scores[rowBase + column - start] = sum * scale
                        }
                        VisionMath.softmaxInPlace(&scores, offset: rowBase, count: length)
                    }
                    for row in start..<end {
                        let rowBase = (row - start) * length
                        for dim in 0..<headDim {
                            var sum: Float = 0
                            for column in start..<end {
                                sum +=
                                    scores[rowBase + column - start]
                                    * v[column * headDim + dim]
                            }
                            result[row * hidden + head * headDim + dim] = sum
                        }
                    }
                } else {
                    // Scores and values are two GEMMs. The scalar loops above
                    // were the profile's largest single cost (a 27-block tower
                    // runs 16 heads of length²×headDim twice per block); BLAS
                    // is the same float32 arithmetic in a different summation
                    // order.
                    var scores = VisionMath.multiplyABt(
                        q, k, rows: length, inner: headDim, columns: length)
                    for index in scores.indices { scores[index] *= scale }
                    for row in 0..<length {
                        VisionMath.softmaxInPlace(
                            &scores, offset: row * length, count: length)
                    }
                    let values = VisionMath.multiply(
                        scores, v, rows: length, inner: length, columns: headDim)
                    for row in 0..<length {
                        let target = row * hidden + head * headDim
                        let source = row * headDim
                        for dim in 0..<headDim {
                            result[target + dim] = values[source + dim]
                        }
                    }
                }
                start = end
            }
        }
        return result
    }
}
