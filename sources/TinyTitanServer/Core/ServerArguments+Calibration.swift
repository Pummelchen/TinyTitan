import Foundation
import TinyTitanCore
import TinyTitanLib
import TinyTitanVariants

// The `--calibration-profile` half of argument parsing, split out of
// `ServerArguments.swift` as pure code motion when the added media flag put
// that file over the 500-line gate.

extension ServerArguments {
    /// Resolve a calibration profile against the install it names.
    ///
    /// The profile is evidence about one model; peeking the install's identity
    /// rejects a profile measured for a different checkpoint before its knobs
    /// are applied. A catalog server has no single model to bind to, so the
    /// check applies only when `--model` names one.
    ///
    /// Returns the effective knobs: an explicit flag wins over the profile,
    /// which is the documented precedence.
    static func calibrationApplication(
        path: String,
        model: String,
        contextTokens: Int,
        prefillChunkTokens: Int?,
        expertCacheSlots: Int?
    ) throws -> (prefillChunkTokens: Int?, expertCacheSlots: Int?, logLine: String) {
        let profile: CalibrationProfile
        let identity: EngineModelMetadata?
        do {
            profile = try CalibrationProfile.load(fileAt: URL(fileURLWithPath: path))
            identity =
                try model.isEmpty
                ? nil
                : {
                    let modelURL = URL(fileURLWithPath: model)
                    return try EngineFactories.gpuFactory(directoryURL: modelURL)
                        .metadata(modelURL)
                }()
            let application = try profile.application(
                for: CalibrationProfile.currentMachine(),
                contextTokens: contextTokens,
                modelID: identity?.modelID,
                family: identity?.family,
                weightBits: identity?.weightBits,
                explicitPrefillChunkTokens: prefillChunkTokens,
                explicitExpertCacheSlots: expertCacheSlots)
            return (
                prefillChunkTokens ?? application.prefillChunkTokens,
                expertCacheSlots ?? application.expertCacheSlots,
                application.logLine
            )
        } catch {
            throw ServerArgumentError.invalid("--calibration-profile: \(error)")
        }
    }
}
