import Foundation

/// What one served install can actually accept, independent of the wire shape
/// that reports it.
///
/// The canonical statement of a route's abilities. `GET /v1/models` renders it
/// in the fields clients read to decide whether an attachment is allowed
/// (`architecture.input_modalities`, `capabilities.vision`, `meta.multimodal`),
/// and the server derives it from the plugin that claims the install rather
/// than from a static table, so an install built without its vision sidecar
/// reports text-only.
///
/// Part of the library facade's internal surface: `package`, because the
/// promise to an embedder is `Engine`/`Session`, not this.
package struct ModelCapabilities: Sendable, Equatable {
    /// The window the server will accept, in tokens. The same number
    /// `/v1/models` reports as `context_length` and `max_model_len`.
    package var contextWindow: Int
    package var supportsVision: Bool
    package var supportsVideo: Bool
    package var supportsPDF: Bool
    package var supportsTools: Bool
    package var supportsReasoning: Bool

    package init(
        contextWindow: Int,
        supportsVision: Bool = false,
        supportsVideo: Bool = false,
        supportsPDF: Bool = false,
        supportsTools: Bool = true,
        supportsReasoning: Bool = false
    ) {
        self.contextWindow = contextWindow
        self.supportsVision = supportsVision
        self.supportsVideo = supportsVideo
        self.supportsPDF = supportsPDF
        self.supportsTools = supportsTools
        self.supportsReasoning = supportsReasoning
    }

    /// A route with no media path: text, tools and the window.
    package static func textOnly(contextWindow: Int) -> ModelCapabilities {
        ModelCapabilities(contextWindow: contextWindow)
    }

    /// The modalities a client may send, in the order the wire lists them.
    /// PDF is included because the server accepts a PDF part and renders its
    /// pages; it is not an OpenAI standard modality, so clients that do not
    /// know it simply ignore the entry.
    package var inputModalities: [String] {
        var modalities = ["text"]
        if supportsVision { modalities.append("image") }
        if supportsVideo { modalities.append("video") }
        if supportsPDF { modalities.append("pdf") }
        return modalities
    }

    /// OpenRouter's one-line description, e.g. `text+image+video->text`.
    package var modalityDescription: String {
        inputModalities.joined(separator: "+") + "->text"
    }

    package var isMultimodal: Bool {
        supportsVision || supportsVideo || supportsPDF
    }
}
