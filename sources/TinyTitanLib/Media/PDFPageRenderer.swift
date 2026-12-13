import CoreGraphics
import Foundation
import ImageIO

/// Renders PDF pages to images so the vision tower can read them. There is no
/// native PDF tensor path: a page becomes a PNG raster.
package enum PDFPageRenderer {
    /// 1024, not 512: measured on a page whose only answer was 6-point text, a
    /// 512-px raster made the model invent a value (`88472913`) while 1024 read
    /// it correctly (`WALRUS-7`). The cost is real — 206 -> 766 prompt tokens
    /// and 411 s -> 1321 s for that page — so `TINYTITAN_PDF_PAGE_EDGE=512`
    /// restores the cheap raster for operators who prefer speed.
    package static let defaultMaxEdge = 1024
    package static let defaultMaximumPages = 32

    /// The page raster edge: `TINYTITAN_PDF_PAGE_EDGE` (512...2048) or 1024.
    ///
    /// 512 keeps the CPU tower in tens of seconds but turns a normal A4 page
    /// into a thumbnail, so small print is unreadable to the model. Doubling
    /// the edge quadruples the page's visual tokens (512 -> 1024 is ~176 ->
    /// ~700 tokens per page) and the tower time with it, so operators who
    /// prefer speed can set `TINYTITAN_PDF_PAGE_EDGE=512`.
    package static func configuredMaxEdge() -> Int {
        guard
            let raw = ProcessInfo.processInfo.environment["TINYTITAN_PDF_PAGE_EDGE"],
            let value = Int(raw), (512...2048).contains(value)
        else {
            return defaultMaxEdge
        }
        return value
    }

    package enum Failure: Error, CustomStringConvertible {
        case invalid(String)
        case tooManyPages(Int, limit: Int)
        case renderFailed(Int)

        package var description: String {
            switch self {
            case .invalid(let detail): detail
            case .tooManyPages(let count, let limit):
                "PDF has \(count) pages; the limit is \(limit)"
            case .renderFailed(let page): "PDF page \(page) could not be rendered"
            }
        }
    }

    /// One PNG per page, in page order, longest edge `maxEdge` pixels.
    package static func pageImages(
        data: Data, maxEdge: Int = defaultMaxEdge,
        maximumPages: Int = defaultMaximumPages
    ) throws -> [Data] {
        guard let provider = CGDataProvider(data: data as CFData),
            let document = CGPDFDocument(provider)
        else {
            throw Failure.invalid("the document is not a readable PDF")
        }
        let pageCount = document.numberOfPages
        guard pageCount > 0 else {
            throw Failure.invalid("the PDF has no pages")
        }
        guard pageCount <= maximumPages else {
            throw Failure.tooManyPages(pageCount, limit: maximumPages)
        }
        var pages: [Data] = []
        pages.reserveCapacity(pageCount)
        for pageNumber in 1...pageCount {
            guard let page = document.page(at: pageNumber) else {
                throw Failure.renderFailed(pageNumber)
            }
            let box = page.getBoxRect(.mediaBox)
            let rotated = abs(page.rotationAngle) % 180 != 0
            let width = max(rotated ? box.height : box.width, 1)
            let height = max(rotated ? box.width : box.height, 1)
            let scale = Double(maxEdge) / Double(max(width, height))
            let pixelWidth = max(Int((width * scale).rounded()), 1)
            let pixelHeight = max(Int((height * scale).rounded()), 1)
            guard
                let context = CGContext(
                    data: nil, width: pixelWidth, height: pixelHeight,
                    bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else {
                throw Failure.renderFailed(pageNumber)
            }
            let targetRect = CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight)
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(targetRect)
            context.concatenate(
                page.getDrawingTransform(
                    .mediaBox, rect: targetRect, rotate: 0, preserveAspectRatio: true))
            context.drawPDFPage(page)
            guard let image = context.makeImage() else {
                throw Failure.renderFailed(pageNumber)
            }
            let output = NSMutableData()
            guard
                let destination = CGImageDestinationCreateWithData(
                    output, "public.png" as CFString, 1, nil)
            else {
                throw Failure.renderFailed(pageNumber)
            }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else {
                throw Failure.renderFailed(pageNumber)
            }
            pages.append(output as Data)
        }
        return pages
    }
}
