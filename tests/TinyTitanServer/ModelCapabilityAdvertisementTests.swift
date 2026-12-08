import Foundation
import Testing

@testable import TinyTitanLib
@testable import TinyTitanServerCore

/// `GET /v1/models` is how a client learns a route is multimodal. A listing
/// that omits the capability fields makes every client treat the model as
/// text-only, which is the shape issue #37 reported (TT-151). These pin the
/// wire fields clients actually read, and that a text-only route never claims
/// media it would refuse.
@Suite("Model capability advertisement")
struct ModelCapabilityAdvertisementTests {
    private func object(_ model: OpenAIModelList.Model) throws -> [String: Any] {
        let data = try JSONEncoder().encode(model)
        return try #require(
            try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func multimodalRouteAdvertisesEveryFieldClientsRead() throws {
        let capabilities = ModelCapabilities(
            contextWindow: 262_144,
            supportsVision: true,
            supportsVideo: true,
            supportsPDF: true,
            supportsTools: true,
            supportsReasoning: true)
        let model = OpenAIModelList.Model(
            id: "qwen4-35b-a3b_4E16R", object: "model", created: nil,
            ownedBy: "tinytitan", capabilities: capabilities)
        let json = try object(model)

        #expect((json["context_length"] as? Int) == 262_144)
        #expect((json["max_model_len"] as? Int) == 262_144)
        #expect((json["input_modalities"] as? [String]) == ["text", "image", "video", "pdf"])

        let architecture = try #require(json["architecture"] as? [String: Any])
        #expect((architecture["modality"] as? String) == "text+image+video+pdf->text")
        #expect(
            (architecture["input_modalities"] as? [String])
                == ["text", "image", "video", "pdf"])
        #expect((architecture["output_modalities"] as? [String]) == ["text"])

        let caps = try #require(json["capabilities"] as? [String: Any])
        #expect((caps["vision"] as? Bool) == true)
        #expect((caps["video"] as? Bool) == true)
        #expect((caps["pdf"] as? Bool) == true)
        #expect((caps["tools"] as? Bool) == true)
        #expect((caps["reasoning"] as? Bool) == true)
        #expect((caps["streaming"] as? Bool) == true)

        let meta = try #require(json["meta"] as? [String: Any])
        #expect((meta["n_ctx"] as? Int) == 262_144)
        #expect((meta["multimodal"] as? Bool) == true)
    }

    @Test func textOnlyRouteClaimsNoMedia() throws {
        let capabilities = ModelCapabilities.textOnly(contextWindow: 32_768)
        let model = OpenAIModelList.Model(
            id: "text-route", object: "model", created: nil,
            ownedBy: "tinytitan", capabilities: capabilities)
        let json = try object(model)

        #expect((json["context_length"] as? Int) == 32_768)
        let architecture = try #require(json["architecture"] as? [String: Any])
        #expect((architecture["input_modalities"] as? [String]) == ["text"])
        #expect((architecture["modality"] as? String) == "text->text")
        let caps = try #require(json["capabilities"] as? [String: Any])
        #expect((caps["vision"] as? Bool) == false)
        #expect((caps["video"] as? Bool) == false)
        #expect((caps["pdf"] as? Bool) == false)
        let meta = try #require(json["meta"] as? [String: Any])
        #expect((meta["multimodal"] as? Bool) == false)
    }

    @Test func omittedCapabilitiesKeepTheHistoricalShape() throws {
        let model = OpenAIModelList.Model(
            id: "legacy", object: "model", created: nil, ownedBy: "tinytitan")
        let json = try object(model)
        #expect(json["context_length"] == nil)
        #expect(json["architecture"] == nil)
        #expect(json["capabilities"] == nil)
    }
}
