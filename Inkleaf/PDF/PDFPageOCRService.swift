import Foundation
import PDFKit
import UIKit
import Vision

/// Resolves original PDF pages on demand. Each caller can cancel independently, even when
/// another caller (for example Find) is waiting on the same page.
final class PDFPageOCRService: PDFPageTextProviding, @unchecked Sendable {
    static let shared = PDFPageOCRService()

    enum ResolutionError: Error {
        case pageUnavailable
        case renderFailed
        case sourceChanged
    }

    private struct InFlight {
        let id: UUID
        let task: Task<PDFPageTextDocument, Error>
        var waiters: Set<UUID>
    }

    private enum Lookup {
        case cached(PDFPageTextDocument)
        case inFlight(InFlight)
    }

    private let lock = NSLock()
    private let cacheLimit: Int
    private var documents: [PDFPageTextCacheKey: PDFPageTextDocument] = [:]
    private var recency: [PDFPageTextCacheKey] = []
    private var inFlight: [PDFPageTextCacheKey: InFlight] = [:]
    private let resolver: @Sendable (PDFPageTextCacheKey) async throws -> PDFPageTextDocument

    init(cacheLimit: Int = 64) {
        self.cacheLimit = max(1, cacheLimit)
        self.resolver = { try await Self.readPage($0) }
    }

    init(resolver: @escaping @Sendable (PDFPageTextCacheKey) async throws -> PDFPageTextDocument) {
        self.cacheLimit = 64
        self.resolver = resolver
    }

    static func cacheKey(for url: URL, pageIndex: Int) -> PDFPageTextCacheKey? {
        guard pageIndex >= 0, let fingerprint = PDFDocumentCache.sourceFingerprint(for: url) else { return nil }
        return PDFPageTextCacheKey(fingerprint: fingerprint, pageIndex: pageIndex)
    }

    func cachedDocument(for url: URL, pageIndex: Int) -> PDFPageTextDocument? {
        guard let key = Self.cacheKey(for: url, pageIndex: pageIndex) else { return nil }
        return lock.withLock {
            guard let document = documents[key] else { return nil }
            touch(key)
            return document
        }
    }

    func resolveDocument(
        for url: URL, pageIndex: Int, forceRefresh: Bool = false
    ) async throws -> PDFPageTextDocument {
        try Task.checkCancellation()
        guard let key = Self.cacheKey(for: url, pageIndex: pageIndex) else {
            throw ResolutionError.pageUnavailable
        }
        let waiter = UUID()
        let lookup: Lookup = lock.withLock {
            if forceRefresh {
                documents.removeValue(forKey: key)
                recency.removeAll { $0 == key }
                inFlight.removeValue(forKey: key)?.task.cancel()
            } else if let document = documents[key] {
                touch(key)
                return .cached(document)
            }
            if var existing = inFlight[key] {
                existing.waiters.insert(waiter)
                inFlight[key] = existing
                return .inFlight(existing)
            }
            let id = UUID()
            let resolver = self.resolver
            let task = Task.detached(priority: .userInitiated) { [weak self] in
                defer { self?.removeTask(for: key, id: id) }
                let document = try await resolver(key)
                try Task.checkCancellation()
                guard PDFDocumentCache.sourceFingerprint(for: key.fingerprint.url) == key.fingerprint else {
                    throw ResolutionError.sourceChanged
                }
                guard self?.store(document, for: key, id: id) == true else { throw CancellationError() }
                return document
            }
            let request = InFlight(id: id, task: task, waiters: [waiter])
            inFlight[key] = request
            return .inFlight(request)
        }

        let request: InFlight
        switch lookup {
        case .cached(let document):
            try Task.checkCancellation()
            guard Self.cacheKey(for: url, pageIndex: pageIndex) == key else { throw ResolutionError.sourceChanged }
            return document
        case .inFlight(let pending):
            request = pending
        }
        return try await withTaskCancellationHandler {
            let document = try await request.task.value
            try Task.checkCancellation()
            guard Self.cacheKey(for: url, pageIndex: pageIndex) == key else {
                throw ResolutionError.sourceChanged
            }
            return document
        } onCancel: {
            self.removeWaiter(waiter, for: key, id: request.id)
        }
    }

    func cancelTasks(except activeKey: PDFPageTextCacheKey?) {
        lock.withLock {
            for key in Array(inFlight.keys) where key != activeKey {
                inFlight.removeValue(forKey: key)?.task.cancel()
            }
        }
    }

    private func removeWaiter(_ waiter: UUID, for key: PDFPageTextCacheKey, id: UUID) {
        lock.withLock {
            guard var request = inFlight[key], request.id == id else { return }
            request.waiters.remove(waiter)
            if request.waiters.isEmpty {
                inFlight.removeValue(forKey: key)
                request.task.cancel()
            } else {
                inFlight[key] = request
            }
        }
    }

    private func removeTask(for key: PDFPageTextCacheKey, id: UUID) {
        lock.withLock {
            if inFlight[key]?.id == id {
                inFlight.removeValue(forKey: key)
            }
        }
    }

    private func store(_ document: PDFPageTextDocument, for key: PDFPageTextCacheKey, id: UUID) -> Bool {
        lock.withLock {
            guard inFlight[key]?.id == id else { return false }
            recency.removeAll { candidate in
                guard candidate.fingerprint.url == key.fingerprint.url,
                      candidate.fingerprint != key.fingerprint else { return false }
                documents.removeValue(forKey: candidate)
                return true
            }
            documents[key] = document
            touch(key)
            if recency.count > cacheLimit {
                documents.removeValue(forKey: recency.removeFirst())
            }
            return true
        }
    }

    private func touch(_ key: PDFPageTextCacheKey) {
        recency.removeAll { $0 == key }
        recency.append(key)
    }
}

// MARK: - Extraction and layout

private extension PDFPageOCRService {
    struct Piece {
        let text: String
        let pdfRect: CGRect
        let displayRect: CGRect
        let source: PDFPageTextSource
        let separator: String?
        let runID: Int
    }

    struct Row {
        var pieces: [Piece]
        var bounds: CGRect
    }

    struct Raster {
        let image: CGImage
        let renderRect: CGRect
        let transform: CGAffineTransform

        func displayRect(for normalizedRect: CGRect) -> CGRect {
            // Vision's .up image coordinates are already Y-up. They match the coordinate
            // system PDFPageRenderer enters after flipping the UIKit CGContext.
            CGRect(x: normalizedRect.minX * renderRect.width, y: normalizedRect.minY * renderRect.height,
                   width: normalizedRect.width * renderRect.width, height: normalizedRect.height * renderRect.height)
        }
    }

    static let tokenPattern = try! NSRegularExpression(
        pattern: #"\p{Han}\p{M}*|(?:(?!\p{Han})[\p{L}\p{M}\p{N}_])+(?:['’\-](?:(?!\p{Han})[\p{L}\p{M}\p{N}_])+)*|\S"#
    )
    static let pageNumberPattern = try! NSRegularExpression(
        pattern: #"^(?:[-–—\s(\[])*(?:(?:page|p\.)\s*|第\s*)?\p{Nd}+(?:\s*(?:of|/)\s*\p{Nd}+)?(?:\s*页)?(?:[-–—\s)\].])*$"#,
        options: .caseInsensitive
    )

    static func readPage(_ key: PDFPageTextCacheKey) async throws -> PDFPageTextDocument {
        try Task.checkCancellation()
        // Use a private PDFKit document so extraction and rendering do not share a mutable
        // PDFKit object with the visible page or with another background request.
        guard let pdf = PDFDocument(url: key.fingerprint.url), key.pageIndex < pdf.pageCount,
              let page = pdf.page(at: key.pageIndex), let cgPage = page.pageRef else {
            throw ResolutionError.pageUnavailable
        }
        let crop = cgPage.getBoxRect(.cropBox)
        let bounds = crop.isEmpty ? cgPage.getBoxRect(.mediaBox) : crop
        let rotated = abs(cgPage.rotationAngle % 180) == 90
        let size = rotated ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        let display = CGRect(origin: .zero, size: size)
        guard let transform = PDFPageRenderer.drawingTransform(for: page, in: display, extraRotation: 0) else {
            throw ResolutionError.renderFailed
        }
        let native = try nativePieces(in: page, cropBounds: bounds, transform: transform)
        let nativePieces = removingDuplicatePieces(native.pieces)
        let nativeDocument = makeDocument(key: key, pieces: nativePieces, display: display)
        if nativeDocument.hasUsableBodyText, !native.missingGeometry, !containsRaster(in: cgPage) {
            return nativeDocument
        }

        try Task.checkCancellation()
        let scale = min(4, 2600 / max(size.width, size.height))
        guard let image = PDFPageRenderer.render(page: page, size: size, scale: scale, extraRotation: 0)?.cgImage else {
            throw ResolutionError.renderFailed
        }
        let raster = Raster(image: image, renderRect: display, transform: transform)
        do {
            let recognized = try await recognize(raster, cropBounds: bounds)
            let additions = removingDuplicatePieces(recognized).filter { !isCovered($0, by: nativePieces) }
            return makeDocument(key: key, pieces: nativePieces + additions, display: display)
        } catch {
            try Task.checkCancellation()
            // Native text can still be used if Vision is unavailable for a mixed page.
            if nativeDocument.hasUsableBodyText { return nativeDocument }
            throw error
        }
    }

    static func nativePieces(
        in page: PDFPage, cropBounds: CGRect, transform: CGAffineTransform
    ) throws -> (pieces: [Piece], missingGeometry: Bool) {
        guard let text = page.string, !text.isEmpty else { return ([], false) }
        var pieces: [Piece] = []
        var missingGeometry = false
        var runID = 0
        for line in text.split(whereSeparator: \.isNewline) {
            try Task.checkCancellation()
            let start = line.startIndex.utf16Offset(in: text)
            let line = String(line)
            let spans = tokenRanges(in: line)
            let string = line as NSString
            var lastEnd: Int?
            for span in spans {
                let token = string.substring(with: span)
                let range = NSRange(location: start + span.location, length: span.length)
                let isReadable = token.unicodeScalars.allSatisfy { scalar in
                    scalar != "\u{FFFD}" && scalar.properties.generalCategory != .privateUse
                }
                guard isReadable, let selection = page.selection(for: range),
                      let rect = validRect(selection.bounds(for: page), in: cropBounds) else {
                    missingGeometry = missingGeometry || token.unicodeScalars.contains { !CharacterSet.punctuationCharacters.contains($0) }
                    lastEnd = nil
                    continue
                }
                pieces.append(Piece(text: token, pdfRect: rect, displayRect: rect.applying(transform),
                                    source: .native, separator: separator(in: string, after: lastEnd, before: span),
                                    runID: runID))
                lastEnd = NSMaxRange(span)
            }
            runID += 1
        }
        return (pieces, missingGeometry)
    }

    static func recognize(_ raster: Raster, cropBounds: CGRect) async throws -> [Piece] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        let supported = try request.supportedRecognitionLanguages()
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"].filter { supported.contains($0) }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try VNImageRequestHandler(cgImage: raster.image, orientation: .up).perform([request])
            try Task.checkCancellation()
            var pieces: [Piece] = []
            let inverse = raster.transform.inverted()
            for (index, observation) in (request.results ?? []).enumerated() {
                try Task.checkCancellation()
                guard let candidate = observation.topCandidates(1).first else { continue }
                let text = candidate.string
                let spans = tokenRanges(in: text)
                var boxes = spans.map { span -> CGRect in
                    if let range = Range(span, in: text),
                       let observation = try? candidate.boundingBox(for: range) {
                        return observation.boundingBox
                    }
                    return observation.boundingBox
                }
                let string = text as NSString
                splitSharedBoxes(&boxes, spans: spans, text: string, image: raster.image)
                var lastEnd: Int?
                for (span, normalized) in zip(spans, boxes) {
                    let displayRect = raster.displayRect(for: normalized)
                    guard let rect = validRect(displayRect.applying(inverse), in: cropBounds) else { continue }
                    pieces.append(Piece(text: string.substring(with: span), pdfRect: rect, displayRect: displayRect,
                                        source: .ocr, separator: separator(in: string, after: lastEnd, before: span),
                                        runID: index))
                    lastEnd = NSMaxRange(span)
                }
            }
            return pieces
        } onCancel: {
            request.cancel()
        }
    }

    static func tokenRanges(in text: String) -> [NSRange] {
        tokenPattern.matches(in: text, range: NSRange(location: 0, length: text.utf16.count)).map(\.range)
    }

    static func separator(in text: NSString, after previousEnd: Int?, before range: NSRange) -> String? {
        guard let previousEnd, previousEnd <= range.location else { return nil }
        return text.substring(with: NSRange(location: previousEnd, length: range.location - previousEnd))
    }

    static func validRect(_ rect: CGRect, in bounds: CGRect) -> CGRect? {
        let clipped = rect.standardized.intersection(bounds)
        guard !clipped.isNull, !clipped.isInfinite, clipped.width > 0, clipped.height > 0 else { return nil }
        return clipped
    }

    /// Vision's accurate path can return a single box for a contiguous Chinese phrase.
    /// Use nearby low-ink columns to place the individual boundaries inside that box.
    static func splitSharedBoxes(_ boxes: inout [CGRect], spans: [NSRange], text: NSString, image: CGImage) {
        var first = 0
        while first < boxes.count {
            let box = boxes[first]
            var end = first + 1
            while end < boxes.count, boxes[end].equalTo(box) {
                end += 1
            }
            defer { first = end }
            guard end - first > 1, box.width > 0, box.height > 0 else { continue }
            let weights = spans[first..<end].map { span in
                text.substring(with: span).reduce(CGFloat.zero) { width, character in
                    let isWide = character.unicodeScalars.contains {
                        $0.properties.isIdeographic || $0.value >= 0xFF00
                    }
                    return width + (isWide ? 1 : 0.58)
                }
            }
            let total = weights.reduce(0, +)
            let ink = columnInk(in: box, image: image)
            var previous = box.minX
            var position: CGFloat = 0
            for index in first..<end {
                position += weights[index - first]
                let fraction = position / total
                let target = box.minX + fraction * box.width
                let boundary: CGFloat
                if index < end - 1, let ink {
                    let reference = min(ink.values.count - 1, Int(fraction * CGFloat(ink.values.count)))
                    let radius = Int(CGFloat(ink.values.count) / total * 0.24)
                    let lower = max(0, reference - radius)
                    let upper = min(ink.values.count - 1, reference + radius)
                    let best = (lower...upper).min { a, b in
                        let scoreA = ink.values[a] * 2 + abs(a - reference)
                        let scoreB = ink.values[b] * 2 + abs(b - reference)
                        return scoreA < scoreB
                    } ?? reference
                    let adjusted = (CGFloat(ink.x + best) + 0.5) / CGFloat(image.width)
                    boundary = adjusted > previous && adjusted < box.maxX ? adjusted : target
                } else {
                    boundary = index == end - 1 ? box.maxX : target
                }
                boxes[index] = CGRect(x: previous, y: box.minY, width: boundary - previous, height: box.height)
                previous = boundary
            }
        }
    }

    static func columnInk(in box: CGRect, image: CGImage) -> (x: Int, values: [Int])? {
        let size = CGSize(width: image.width, height: image.height)
        let region = CGRect(x: box.minX * size.width, y: (1 - box.maxY) * size.height,
                            width: box.width * size.width, height: box.height * size.height)
            .integral.intersection(CGRect(origin: .zero, size: size))
        guard region.width >= 2, region.height >= 2, let crop = image.cropping(to: region) else { return nil }
        let (width, height) = (crop.width, crop.height)
        var pixels = [UInt8](repeating: 255, count: width * height)
        return pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
            context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))
            var columns = [Int](repeating: 0, count: width)
            let bytes = buffer.bindMemory(to: UInt8.self)
            for y in 0..<height {
                for x in 0..<width where bytes[y * width + x] < 175 {
                    columns[x] += 1
                }
            }
            return (Int(region.minX), columns)
        }
    }

    static func isCovered(_ candidate: Piece, by native: [Piece]) -> Bool {
        let box = candidate.displayRect
        let overlaps = native.compactMap { piece -> ClosedRange<CGFloat>? in
            let other = piece.displayRect
            let intersection = box.intersection(other)
            guard !intersection.isNull, intersection.height >= min(box.height, other.height) * 0.55,
                  intersection.width > 0 else { return nil }
            return intersection.minX...intersection.maxX
        }.sorted { $0.lowerBound < $1.lowerBound }
        var covered: CGFloat = 0
        var last = box.minX
        for overlap in overlaps where overlap.upperBound > last {
            covered += overlap.upperBound - max(last, overlap.lowerBound)
            last = overlap.upperBound
        }
        return covered >= box.width * 0.65
    }

    static func makeDocument(key: PDFPageTextCacheKey, pieces: [Piece], display: CGRect) -> PDFPageTextDocument {
        var rows: [Row] = []
        for piece in pieces.sorted(by: { first, second in
            if first.displayRect.midY == second.displayRect.midY {
                return first.displayRect.minX < second.displayRect.minX
            }
            return first.displayRect.midY > second.displayRect.midY
        }) {
            let box = piece.displayRect
            let rowIndex = rows.indices.reversed().first { index in
                let row = rows[index].bounds
                let verticalOverlap = min(row.maxY, box.maxY) - max(row.minY, box.minY)
                return verticalOverlap >= min(row.height, box.height) * 0.55 &&
                    abs(row.midY - box.midY) <= max(row.height, box.height) * 0.5
            }
            if let rowIndex {
                rows[rowIndex].pieces.append(piece)
                rows[rowIndex].bounds = rows[rowIndex].bounds.union(box)
            } else {
                rows.append(Row(pieces: [piece], bounds: box))
            }
        }

        var fullText = ""
        var offset = 0
        var tokens: [PDFTextToken] = []
        var lines: [PDFTextLine] = []
        var hasBody = false
        for row in readingOrder(rows) {
            if !lines.isEmpty {
                fullText += "\n"
                offset += 1
            }
            let start = offset
            let firstToken = tokens.count
            let lineIndex = lines.count
            var lineRect = CGRect.null
            var lineText = ""
            var previous: Piece?
            for piece in row.pieces {
                if let previous {
                    let gap = joining(previous, to: piece)
                    lineText += gap
                    offset += gap.utf16.count
                }
                let length = piece.text.utf16.count
                tokens.append(PDFTextToken(id: tokens.count, text: piece.text,
                                           utf16Range: NSRange(location: offset, length: length),
                                           pdfRect: piece.pdfRect, source: piece.source, lineIndex: lineIndex))
                offset += length
                lineText += piece.text
                lineRect = lineRect.union(piece.pdfRect)
                previous = piece
            }
            let indices = firstToken..<tokens.count
            let source = combinedSource(tokens[indices].map(\.source))
            lines.append(PDFTextLine(id: lineIndex, text: lineText, utf16Range: NSRange(location: start, length: offset - start),
                                     pdfRect: lineRect, source: source, tokenIndices: indices))
            fullText += lineText
            hasBody = hasBody || isBody(lineText, row: row.bounds, display: display)
        }

        return PDFPageTextDocument(cacheKey: key, source: combinedSource(lines.map(\.source)), fullText: fullText,
                                   hasUsableBodyText: hasBody, lines: lines, tokens: tokens, isBlank: tokens.isEmpty)
    }

    static func removingDuplicatePieces(_ pieces: [Piece]) -> [Piece] {
        var positions: [String: [CGRect]] = [:]
        return pieces.filter { piece in
            let key = piece.text.lowercased()
            let rect = piece.displayRect
            let duplicate = positions[key, default: []].contains { earlier in
                let overlap = rect.intersection(earlier)
                return overlap.width >= rect.width * 0.8 && overlap.height >= rect.height * 0.8
            }
            if !duplicate { positions[key, default: []].append(rect) }
            return !duplicate
        }
    }

    /// Split large gaps on the same baseline, then read aligned column blocks left to right.
    /// A spanning line, such as a headline, ends the preceding column block.
    static func readingOrder(_ rows: [Row]) -> [Row] {
        var gutters: [CGFloat] = []
        let fragments = rows.flatMap { row -> [Row] in
            let pieces = row.pieces.sorted { $0.displayRect.minX < $1.displayRect.minX }
            var fragments: [Row] = []
            for piece in pieces {
                let box = piece.displayRect
                if let previous = fragments.last,
                   box.minX - previous.bounds.maxX <= max(box.height, previous.bounds.height) * 2.5 {
                    fragments[fragments.count - 1].pieces.append(piece)
                    fragments[fragments.count - 1].bounds = previous.bounds.union(box)
                } else {
                    if let previous = fragments.last { gutters.append((previous.bounds.maxX + box.minX) / 2) }
                    fragments.append(Row(pieces: [piece], bounds: box))
                }
            }
            return fragments
        }
        guard gutters.count > 1 else { return fragments }
        let gutter = gutters.sorted()[gutters.count / 2]
        var result: [Row] = []
        var block: [Row] = []
        func appendBlock() {
            let left = block.filter { $0.bounds.maxX <= gutter }
            let right = block.filter { $0.bounds.minX >= gutter }
            result += left.count > 1 && right.count > 1 ? left + right : block
            block.removeAll(keepingCapacity: true)
        }
        for fragment in fragments {
            if fragment.bounds.minX < gutter, fragment.bounds.maxX > gutter {
                appendBlock()
                result.append(fragment)
            } else {
                block.append(fragment)
            }
        }
        appendBlock()
        return result
    }

    static func combinedSource(_ sources: [PDFPageTextSource]) -> PDFPageTextSource {
        guard let first = sources.first else { return .ocr }
        return sources.allSatisfy { $0 == first } ? first : .hybrid
    }

    static func joining(_ previous: Piece, to current: Piece) -> String {
        if previous.source == current.source, previous.runID == current.runID,
           let separator = current.separator {
            return separator
        }
        let gap = current.displayRect.minX - previous.displayRect.maxX
        return gap > min(current.displayRect.height, previous.displayRect.height) * 0.12 ? " " : ""
    }

    static func isBody(_ text: String, row: CGRect, display: CGRect) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let numberRange = NSRange(location: 0, length: trimmed.utf16.count)
        guard pageNumberPattern.firstMatch(in: trimmed, range: numberRange) == nil else { return false }
        let letters = trimmed.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        let isNearEdge = row.midY < display.height * 0.13 || row.midY > display.height * 0.87
        let digits = trimmed.unicodeScalars.filter { CharacterSet.decimalDigits.contains($0) }.count
        return isNearEdge ? letters >= 24 : letters > 0 || digits >= 2
    }
}

// MARK: - Detect raster content on pages that already contain selectable text

private extension PDFPageOCRService {
    struct RasterScan {
        var found = false
        var depth = 0
        let operators: CGPDFOperatorTableRef
    }

    static func containsRaster(in page: CGPDFPage) -> Bool {
        guard let operators = CGPDFOperatorTableCreate() else { return true }
        let content = CGPDFContentStreamCreateWithPage(page)
        defer {
            CGPDFContentStreamRelease(content)
            CGPDFOperatorTableRelease(operators)
        }
        CGPDFOperatorTableSetCallback(operators, "EI") { _, context in
            context?.assumingMemoryBound(to: RasterScan.self).pointee.found = true
        }
        CGPDFOperatorTableSetCallback(operators, "Do") { scanner, context in
            guard let context else { return }
            let state = context.assumingMemoryBound(to: RasterScan.self)
            guard !state.pointee.found else { return }
            var name: UnsafePointer<CChar>?
            var stream: CGPDFStreamRef?
            var subtype: UnsafePointer<CChar>?
            let content = CGPDFScannerGetContentStream(scanner)
            guard CGPDFScannerPopName(scanner, &name), let name,
                  let resource = CGPDFContentStreamGetResource(content, "XObject", name),
                  CGPDFObjectGetValue(resource, .stream, &stream), let stream,
                  let dictionary = CGPDFStreamGetDictionary(stream),
                  CGPDFDictionaryGetName(dictionary, "Subtype", &subtype), let subtype else { return }
            switch String(cString: subtype) {
            case "Image":
                state.pointee.found = true
            case "Form":
                guard state.pointee.depth < 12 else {
                    state.pointee.found = true
                    return
                }
                var resources: CGPDFDictionaryRef?
                CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources)
                guard let resources else {
                    state.pointee.found = true
                    return
                }
                let child = CGPDFContentStreamCreateWithStream(stream, resources, content)
                defer { CGPDFContentStreamRelease(child) }
                state.pointee.depth += 1
                PDFPageOCRService.scan(child, state: state)
                state.pointee.depth -= 1
            default:
                break
            }
        }
        var state = RasterScan(operators: operators)
        withUnsafeMutablePointer(to: &state) { scan(content, state: $0) }
        return state.found
    }

    static func scan(_ content: CGPDFContentStreamRef, state: UnsafeMutablePointer<RasterScan>) {
        let scanner = CGPDFScannerCreate(content, state.pointee.operators, state)
        defer { CGPDFScannerRelease(scanner) }
        if !CGPDFScannerScan(scanner) {
            state.pointee.found = true
        }
    }
}
