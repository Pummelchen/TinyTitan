import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import TinyTitanCore
@testable import TinyTitanLib
@testable import TinyTitanServerCore

@Suite("PDF media")
struct PDFMediaTests {
    /// An N-page PDF of solid red 200×200 pages.
    private func pdf(pages: Int) throws -> Data {
        let output = NSMutableData()
        guard let consumer = CGDataConsumer(data: output as CFMutableData) else {
            throw PDFPageRenderer.Failure.invalid("no consumer")
        }
        var mediaBox = CGRect(x: 0, y: 0, width: 200, height: 200)
        guard let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw PDFPageRenderer.Failure.invalid("no context")
        }
        for _ in 0..<pages {
            context.beginPDFPage(nil)
            context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
            context.fill(mediaBox)
            context.endPDFPage()
        }
        context.closePDF()
        return output as Data
    }

    @Test func theRendererProducesOneHighResolutionPageImage() throws {
        let pages = try PDFPageRenderer.pageImages(data: try pdf(pages: 2))
        #expect(pages.count == 2)
        for page in pages {
            let source = try #require(CGImageSourceCreateWithData(page as CFData, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(max(image.width, image.height) == PDFPageRenderer.defaultMaxEdge)
        }
    }

    @Test func aPDFFilePartBecomesOneImagePerPage() throws {
        let encoded = try pdf(pages: 3).base64EncodedString()
        let request: [String: Any] = [
            "model": "m",
            "messages": [
                [
                    "role": "user",
                    "content": [
                        ["type": "file", "file_data": "data:application/pdf;base64,\(encoded)"]
                    ],
                ]
            ],
        ]
        let decoded = try JSONDecoder().decode(
            OpenAIChatRequest.self,
            from: try JSONSerialization.data(withJSONObject: request))
        let validated = try OpenAIRequestValidator.validate(decoded, modelID: "m")
        #expect(validated.images.count == 3)
        #expect(validated.messages.first?.parts == [.image, .image, .image])
    }

    @Test func aNestedFilePartBecomesOneImagePerPage() throws {
        // The shape OpenAI's Chat API (and OpenCode's AI SDK) uses:
        // `{"type":"file","file":{"file_data":...}}`.
        let encoded = try pdf(pages: 3).base64EncodedString()
        let request: [String: Any] = [
            "model": "m",
            "messages": [
                [
                    "role": "user",
                    "content": [
                        [
                            "type": "file",
                            "file": [
                                "filename": "pages.pdf",
                                "file_data": "data:application/pdf;base64,\(encoded)",
                            ],
                        ]
                    ],
                ]
            ],
        ]
        let decoded = try JSONDecoder().decode(
            OpenAIChatRequest.self,
            from: try JSONSerialization.data(withJSONObject: request))
        let validated = try OpenAIRequestValidator.validate(decoded, modelID: "m")
        #expect(validated.images.count == 3)
        #expect(validated.messages.first?.parts == [.image, .image, .image])
    }

    @Test func aGIFImageIsAccepted() throws {
        // 1x1 GIF: clients pass GIF through unchanged, and CGImageSource reads
        // it, so the MIME whitelist must not be the thing that refuses it.
        let gif = "R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7"
        let request: [String: Any] = [
            "model": "m",
            "messages": [
                [
                    "role": "user",
                    "content": [
                        [
                            "type": "image_url",
                            "image_url": ["url": "data:image/gif;base64,\(gif)"],
                        ]
                    ],
                ]
            ],
        ]
        let decoded = try JSONDecoder().decode(
            OpenAIChatRequest.self,
            from: try JSONSerialization.data(withJSONObject: request))
        let validated = try OpenAIRequestValidator.validate(decoded, modelID: "m")
        #expect(validated.images.count == 1)
    }

    @Test func aPDFInAnImageURLBecomesPageImages() throws {
        // LiteLLM-backed clients (Aider) send a PDF as an `image_url` data URL.
        let encoded = try pdf(pages: 2).base64EncodedString()
        let request: [String: Any] = [
            "model": "m",
            "messages": [
                [
                    "role": "user",
                    "content": [
                        [
                            "type": "image_url",
                            "image_url": ["url": "data:application/pdf;base64,\(encoded)"],
                        ]
                    ],
                ]
            ],
        ]
        let decoded = try JSONDecoder().decode(
            OpenAIChatRequest.self,
            from: try JSONSerialization.data(withJSONObject: request))
        let validated = try OpenAIRequestValidator.validate(decoded, modelID: "m")
        #expect(validated.images.count == 2)
        #expect(validated.messages.first?.parts == [.image, .image])
    }

    @Test func aNestedFileImageBecomesAnImage() throws {
        // A 1x1 red PNG.
        let png =
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
        let request: [String: Any] = [
            "model": "m",
            "messages": [
                [
                    "role": "user",
                    "content": [
                        [
                            "type": "file",
                            "file": ["file_data": "data:image/png;base64,\(png)"],
                        ]
                    ],
                ]
            ],
        ]
        let decoded = try JSONDecoder().decode(
            OpenAIChatRequest.self,
            from: try JSONSerialization.data(withJSONObject: request))
        let validated = try OpenAIRequestValidator.validate(decoded, modelID: "m")
        #expect(validated.images.count == 1)
        #expect(validated.videos.isEmpty)
    }

    @Test func aNestedFileVideoBecomesAVideo() throws {
        let request: [String: Any] = [
            "model": "m",
            "messages": [
                [
                    "role": "user",
                    "content": [
                        [
                            "type": "file",
                            "file": ["file_data": "data:video/mp4;base64,AAAA"],
                        ]
                    ],
                ]
            ],
        ]
        let decoded = try JSONDecoder().decode(
            OpenAIChatRequest.self,
            from: try JSONSerialization.data(withJSONObject: request))
        let validated = try OpenAIRequestValidator.validate(decoded, modelID: "m")
        #expect(validated.videos.count == 1)
        #expect(validated.messages.first?.parts == [.video])
    }

    @Test func aNestedFileWithAnUnknownMediaTypeIsRefused() throws {
        let request: [String: Any] = [
            "model": "m",
            "messages": [
                [
                    "role": "user",
                    "content": [
                        [
                            "type": "file",
                            "file": ["file_data": "data:application/zip;base64,AAAA"],
                        ]
                    ],
                ]
            ],
        ]
        let decoded = try JSONDecoder().decode(
            OpenAIChatRequest.self,
            from: try JSONSerialization.data(withJSONObject: request))
        #expect(throws: ServerRequestError.self) {
            try OpenAIRequestValidator.validate(decoded, modelID: "m")
        }
    }

    @Test func theDefaultPageRasterIsReadableAt1024() throws {
        // Pinned because it is a quality decision, not a constant: 512 made the
        // model invent small print (88472913 for a 6-point "WALRUS-7").
        #expect(PDFPageRenderer.defaultMaxEdge == 1024)
        let pages = try PDFPageRenderer.pageImages(data: try pdf(pages: 1))
        let source = try #require(CGImageSourceCreateWithData(pages[0] as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(max(image.width, image.height) == 1024)
    }

    @Test func aPageCanBeRenderedAtAHigherEdge() throws {
        // TINYTITAN_PDF_PAGE_EDGE must actually change the raster, or the
        // small-print quality knob would be a no-op.
        let pages = try PDFPageRenderer.pageImages(
            data: try pdf(pages: 1), maxEdge: 1024)
        let source = try #require(
            CGImageSourceCreateWithData(pages[0] as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(max(image.width, image.height) == 1024)
    }

    @Test func anAnthropicDocumentBecomesPageImages() throws {
        let encoded = try pdf(pages: 1).base64EncodedString()
        let json = """
            {"model":"m","max_tokens":16,"messages":[{"role":"user","content":[
              {"type":"document","source":{"type":"base64","media_type":"application/pdf","data":"\(encoded)"}}
            ]}]}
            """
        let request = try JSONDecoder().decode(
            AnthropicMessagesRequest.self, from: Data(json.utf8))
        let chat = try AnthropicMapper.chatRequest(request)
        let validated = try OpenAIRequestValidator.validate(chat, modelID: "m")
        #expect(validated.images.count == 1)
    }

    @Test func aResponsesInputFileBecomesPageImages() throws {
        let encoded = try pdf(pages: 2).base64EncodedString()
        let request: [String: Any] = [
            "model": "m",
            "input": [
                [
                    "role": "user",
                    "content": [
                        [
                            "type": "input_file", "filename": "pages.pdf",
                            "file_data": "data:application/pdf;base64,\(encoded)",
                        ]
                    ],
                ]
            ],
        ]
        let decoded = try JSONDecoder().decode(
            ResponsesAPIRequest.self,
            from: try JSONSerialization.data(withJSONObject: request))
        let chat = try ResponsesAPIMapper.chatRequest(decoded)
        let validated = try OpenAIRequestValidator.validate(chat, modelID: "m")
        #expect(validated.images.count == 2)
    }

    @Test func aFileIDIsRefused() throws {
        let json = """
            {"model":"m","messages":[{"role":"user","content":[
              {"type":"file","file_id":"file-123"}
            ]}]}
            """
        let request = try JSONDecoder().decode(
            OpenAIChatRequest.self, from: Data(json.utf8))
        #expect(throws: ServerRequestError.self) {
            try OpenAIRequestValidator.validate(request, modelID: "m")
        }
    }
}
