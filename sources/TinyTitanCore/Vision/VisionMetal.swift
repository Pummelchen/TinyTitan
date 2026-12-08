import Foundation
import Metal
import MetalPerformanceShaders

/// The vision tower's GPU path.
///
/// The tower is a stack of dense GEMMs plus per-head attention; both map to
/// MetalPerformanceShaders' matrix kernels, so the 27-block forward runs on the
/// GPU instead of the CPU. `VisionTower` keeps the CPU implementation as the
/// oracle and picks this one when a device exists.
///
/// Everything is float32, the same precision as the CPU path; the only
/// difference is summation order inside a dot product, which the parity test
/// bounds.
/// unchecked-invariant: the device and queue are set once in `init` and never
/// reassigned; every kernel, descriptor and buffer is created per call, and the
/// only shared objects (device, queue) are documented thread-safe for encoding.
package final class VisionMetal: @unchecked Sendable {
    package static let shared: VisionMetal? = VisionMetal()

    package let device: MTLDevice
    package let queue: MTLCommandQueue

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
            let queue = device.makeCommandQueue()
        else { return nil }
        self.device = device
        self.queue = queue
    }

    /// One immutable weight matrix, uploaded once. `VisionTower` releases the
    /// Swift array after this succeeds, so the GPU path does not hold two
    /// copies of the tower.
    package func buffer(_ values: [Float]) -> MTLBuffer? {
        guard !values.isEmpty else { return nil }
        return values.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return nil }
            return device.makeBuffer(
                bytes: base, length: raw.count, options: .storageModeShared)
        }
    }

    private func matrix(
        _ buffer: MTLBuffer, rows: Int, columns: Int
    ) -> MPSMatrix {
        MPSMatrix(
            buffer: buffer,
            descriptor: MPSMatrixDescriptor(
                rows: rows, columns: columns,
                rowBytes: columns * MemoryLayout<Float>.stride,
                dataType: .float32))
    }

    private func readback(_ buffer: MTLBuffer, count: Int) -> [Float] {
        var values = [Float](repeating: 0, count: count)
        values.withUnsafeMutableBytes { target in
            target.copyMemory(
                from: UnsafeRawBufferPointer(
                    start: buffer.contents(), count: count * MemoryLayout<Float>.stride))
        }
        return values
    }

    /// `y = x * weight^T + bias`, with `x` [rows, columns], `weight`
    /// [out, columns] and `bias` [out].
    package func linear(
        x: [Float], rows: Int, columns: Int,
        weight: MTLBuffer, out: Int, bias: [Float]
    ) -> [Float]? {
        let bytes = MemoryLayout<Float>.stride
        guard
            let xb = x.withUnsafeBytes({ raw -> MTLBuffer? in
                guard let base = raw.baseAddress else { return nil }
                return device.makeBuffer(
                    bytes: base, length: rows * columns * bytes,
                    options: .storageModeShared)
            }),
            let yb = device.makeBuffer(
                length: rows * out * bytes, options: .storageModeShared),
            let commandBuffer = queue.makeCommandBuffer()
        else { return nil }
        let multiplication = MPSMatrixMultiplication(
            device: device, transposeLeft: false, transposeRight: true,
            resultRows: rows, resultColumns: out, interiorColumns: columns,
            alpha: 1, beta: 0)
        multiplication.encode(
            commandBuffer: commandBuffer,
            leftMatrix: matrix(xb, rows: rows, columns: columns),
            rightMatrix: matrix(weight, rows: out, columns: columns),
            resultMatrix: matrix(yb, rows: rows, columns: out))
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        guard commandBuffer.status == .completed else { return nil }
        var y = readback(yb, count: rows * out)
        for row in 0..<rows {
            let base = row * out
            for index in 0..<out { y[base + index] += bias[index] }
        }
        return y
    }

    /// One head's attention: `softmax(q * k^T * scale) * v`, all on the GPU.
    /// `q`, `k` and `v` are [tokens, headDim] row-major.
    package func attention(
        q: [Float], k: [Float], v: [Float],
        tokens: Int, headDim: Int, scale: Float
    ) -> [Float]? {
        let bytes = MemoryLayout<Float>.stride
        func upload(_ values: [Float]) -> MTLBuffer? {
            values.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return nil }
                return device.makeBuffer(
                    bytes: base, length: raw.count, options: .storageModeShared)
            }
        }
        guard let qb = upload(q), let kb = upload(k), let vb = upload(v),
            let scores = device.makeBuffer(
                length: tokens * tokens * bytes, options: .storageModeShared),
            let outBuffer = device.makeBuffer(
                length: tokens * headDim * bytes, options: .storageModeShared),
            let commandBuffer = queue.makeCommandBuffer()
        else { return nil }

        let scoreMatrix = matrix(scores, rows: tokens, columns: tokens)
        let scoreProduct = MPSMatrixMultiplication(
            device: device, transposeLeft: false, transposeRight: true,
            resultRows: tokens, resultColumns: tokens, interiorColumns: headDim,
            alpha: Double(scale), beta: 0)
        scoreProduct.encode(
            commandBuffer: commandBuffer,
            leftMatrix: matrix(qb, rows: tokens, columns: headDim),
            rightMatrix: matrix(kb, rows: tokens, columns: headDim),
            resultMatrix: scoreMatrix)

        MPSMatrixSoftMax(device: device).encode(
            commandBuffer: commandBuffer,
            inputMatrix: scoreMatrix, resultMatrix: scoreMatrix)

        let valueProduct = MPSMatrixMultiplication(
            device: device, transposeLeft: false, transposeRight: false,
            resultRows: tokens, resultColumns: headDim, interiorColumns: tokens,
            alpha: 1, beta: 0)
        valueProduct.encode(
            commandBuffer: commandBuffer,
            leftMatrix: scoreMatrix,
            rightMatrix: matrix(vb, rows: tokens, columns: headDim),
            resultMatrix: matrix(outBuffer, rows: tokens, columns: headDim))
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        guard commandBuffer.status == .completed else { return nil }
        return readback(outBuffer, count: tokens * headDim)
    }
}
