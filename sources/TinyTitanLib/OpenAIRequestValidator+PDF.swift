import Foundation
import TinyTitanCore

extension OpenAIRequestValidator {
    static func appendPDFPages(
        from dataURL: String,
        images: inout [Data],
        parts: inout [GFTokenizer.ContentPart],
        isPartsList: Bool
    ) throws {
        let pdf = try decodeDataURL(
            dataURL, kind: "PDF", mimes: ["application/pdf"],
            limit: maximumDocumentBytes)
        let pages: [Data]
        do {
            pages = try PDFPageRenderer.pageImages(
                data: pdf, maxEdge: PDFPageRenderer.configuredMaxEdge())
        } catch {
            throw invalid("PDF input: \(error)", "messages", "invalid_media")
        }
        for page in pages {
            images.append(page)
            if isPartsList { parts.append(.image) }
        }
    }
}
