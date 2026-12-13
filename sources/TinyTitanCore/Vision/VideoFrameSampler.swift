import AVFoundation
import Foundation

/// Samples frames from a video file into RGB images and their presentation
/// times. The reference processor defaults to 2 fps, at least 4 and at most
/// 768 frames; this keeps the same bounds and evenly spaced indices.
package enum VideoFrameSampler {
    package struct Sampled: Sendable {
        package let frames: [VisionImage.RGB]
        package let times: [Double]
    }

    package enum Failure: Error, CustomStringConvertible {
        case unreadable(String)
        case noVideoTrack

        package var description: String {
            switch self {
            case .unreadable(let detail): detail
            case .noVideoTrack: "the video has no video track"
            }
        }
    }

    package static func sample(
        video data: Data, fps: Double = 2,
        minFrames: Int = 4, maxFrames: Int = 768,
        maxPixels: Int = VideoPreprocessor.defaultMaxPixels
    ) async throws -> Sampled {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("tinytitan-video-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("clip.mp4")
        do {
            try data.write(to: file)
        } catch {
            throw Failure.unreadable("cannot stage the video: \(error)")
        }
        do {
            return try await sampleFile(
                file, fps: fps, minFrames: minFrames, maxFrames: maxFrames,
                maxPixels: maxPixels)
        } catch {
            // AVFoundation refuses some containers/profiles it did not write
            // ("Cannot Open", -11832). When ffmpeg is on PATH, transcode to a
            // plain H.264 yuv420p MP4 and retry once; without it the original
            // error is what the operator sees.
            let repaired = directory.appendingPathComponent("clip-repaired.mp4")
            guard transcodeWithFFmpeg(input: file, output: repaired) else {
                throw error
            }
            FileHandle.standardError.write(
                Data(
                    ("TinyTitan video: AVFoundation could not read the clip; "
                        + "using an ffmpeg-transcoded copy\n").utf8))
            return try await sampleFile(
                repaired, fps: fps, minFrames: minFrames, maxFrames: maxFrames,
                maxPixels: maxPixels)
        }
    }

    /// `ffmpeg -i in -c:v libx264 -pix_fmt yuv420p -an out`, run directly (no
    /// shell). False when ffmpeg is missing or refused the input.
    private static func transcodeWithFFmpeg(input: URL, output: URL) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [
            "ffmpeg", "-y", "-loglevel", "error", "-i", input.path,
            "-c:v", "libx264", "-pix_fmt", "yuv420p", "-preset", "ultrafast",
            "-an", output.path,
        ]
        // lint:allow-stdout ffmpeg's output is discarded, never forwarded.
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return false
        }
        process.waitUntilExit()
        return process.terminationStatus == 0
            && FileManager.default.fileExists(atPath: output.path)
    }

    private static func sampleFile(
        _ file: URL, fps: Double,
        minFrames: Int, maxFrames: Int, maxPixels: Int
    ) async throws -> Sampled {
        let asset = AVURLAsset(url: file)
        let duration: Double
        do {
            duration = try await asset.load(.duration).seconds
        } catch {
            throw Failure.unreadable("cannot read the video duration: \(error)")
        }
        guard duration > 0 else {
            throw Failure.unreadable("the video has no duration")
        }
        let tracks: [AVAssetTrack]
        do {
            tracks = try await asset.loadTracks(withMediaType: .video)
        } catch {
            throw Failure.unreadable("cannot read video tracks: \(error)")
        }
        guard let track = tracks.first else { throw Failure.noVideoTrack }
        let nominal = (try? await track.load(.nominalFrameRate)) ?? 24
        let sourceFPS = nominal > 0 ? Double(nominal) : 24
        let totalFrames = max(1, Int((duration * sourceFPS).rounded()))
        let count = min(
            max(Int((duration * fps).rounded()), minFrames),
            maxFrames, totalFrames)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        // Decode each frame at up to twice its final per-frame target, never at
        // the source resolution: a 4K clip sampled into a 32x32-per-frame grid
        // would otherwise decode 3840x2160 for every frame. The floor and
        // ceiling keep a supersample margin without allowing a 4K bitmap.
        let perFramePixels = max(1, maxPixels / max(count, 1))
        let edge = Int((Double(perFramePixels).squareRoot() * 2).rounded(.up))
        let bounded = min(max(edge, 256), 2_048)
        generator.maximumSize = CGSize(width: bounded, height: bounded)
        let tolerance = CMTime(seconds: 0.5 / sourceFPS, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        var frames: [VisionImage.RGB] = []
        var times: [Double] = []
        frames.reserveCapacity(count)
        times.reserveCapacity(count)
        for index in 0..<count {
            let position =
                count == 1
                ? 0
                : Double(index) * Double(totalFrames - 1) / Double(count - 1)
            let time = CMTime(
                seconds: position / sourceFPS, preferredTimescale: 600)
            do {
                let (image, actual) = try await generator.image(at: time)
                frames.append(try VisionImage.from(cgImage: image))
                times.append(actual.seconds)
            } catch {
                throw Failure.unreadable("cannot decode a video frame: \(error)")
            }
        }
        if frames.count == 1, let onlyFrame = frames.first, let onlyTime = times.first {
            frames.append(onlyFrame)
            times.append(onlyTime)
        }
        return Sampled(frames: frames, times: times)
    }
}
