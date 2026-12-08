import Foundation
import TinyTitanCore
import TinyTitanLib
import TinyTitanPluginAPI
import TinyTitanVariants

extension ModelCapabilities {
    /// The capabilities the plugin that claims `directory` will actually
    /// honour.
    ///
    /// Read from the plugin's declared `ParameterSupport` and the factory's own
    /// encoders, plus the sidecar the install carries, so the answer is the
    /// install's and not a table's: a route whose vision weights are absent
    /// reports text-only, and one whose plugin refuses video does not advertise
    /// it even if its factory has an encoder.
    ///
    /// A directory no plugin claims falls back to text-only rather than
    /// guessing; the catalog already refuses such an install by name.
    static func resolveIfPossible(
        directory: URL,
        contextWindow: Int
    ) -> ModelCapabilities {
        guard
            let resolved = try? EngineFactories.pluginRegistry.resolve(directory)
        else { return .textOnly(contextWindow: contextWindow) }
        let parameters = resolved.parameters
        let factory = resolved.engineFactory()
        let vision =
            (factory.visionIsAvailable?(directory) ?? (factory.encodeImage != nil))
            && parameters.imageInput.accepts(true)
        var reasoning = true
        if let metadata = try? factory.metadata(directory) {
            reasoning = metadata.reasoningControl.supportedLevels.count > 1
        }
        return ModelCapabilities(
            contextWindow: contextWindow,
            supportsVision: vision,
            supportsVideo: vision && parameters.videoInput.accepts(true)
                && factory.encodeVideo != nil,
            supportsPDF: vision && parameters.pdfInput.accepts(true),
            supportsTools: true,
            supportsReasoning: reasoning)
    }
}
