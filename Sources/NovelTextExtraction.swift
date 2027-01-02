import Foundation
import SwiftUI
import UIKit

/// The one wrapping rule for novel text, shared by
/// the generated text-display HTML, the page-display
/// style script and the fixed failure page, so long
/// lines and long URLs wrap inside the screen width
/// the same way at every entrance.
enum NovelTextWrapStyle {
    static let declarations =
        "overflow-wrap: anywhere; word-break: break-all;"
    static let importantDeclarations =
        "overflow-wrap: anywhere !important; "
        + "word-break: break-all !important;"
}

/// One extracted novel episode: the chapter title
/// recorded on its own, the body paragraphs (and
/// kept images) between the domain's body markers,
/// and the previous/next page URLs recorded at save
/// time. The chapter title never enters the body
/// blocks, so display and copying add it exactly
/// once. Stored in the page's text-data folder as
/// `<base>.noveltext`, with kept images beside it
/// as `img1`, `img2`, ... and the page's conversion
/// table (`1,https...` lines) mapping each number
/// to its image URL; the display HTML is assembled
/// from this record when shown, never stored.
/// Copying uses `plainText`, so no tags ever reach
/// the pasteboard.
struct NovelExtractedPage: Codable, Equatable {
    var version: Int = 1
    var pageURLString: String
    /// The chapter title, apart from the body blocks.
    var title: String? = nil
    /// The chapter heading this page stands under,
    /// when the page itself shows one (a chapter's
    /// first page on some sites). Apart from the
    /// body blocks and from `title`: the contents
    /// shows it once, without a link, when it first
    /// appears. Absent in records written before
    /// chapter headings existed.
    var chapterHeading: String? = nil
    var previousURLString: String? = nil
    var nextURLString: String? = nil
    var blocks: [Block] = []
    var extractedAt: Date = Date()

    /// Whether the record holds readable body text:
    /// at least one paragraph or heading block with
    /// non-whitespace text. Judged in this one place
    /// wherever a text file is created, so a file
    /// that exists always holds a body; the cleanup
    /// screen and the HTML削除 menu keep judging by
    /// the file's existence alone.
    var hasBodyText: Bool {
        blocks.contains {
            ($0.kind == "paragraph" || $0.kind == "heading")
                && !($0.text ?? "")
                    .trimmingCharacters(
                        in: .whitespacesAndNewlines)
                    .isEmpty
        }
    }

    struct Block: Codable, Equatable {
        /// "paragraph", "heading" or "image".
        var kind: String
        var text: String? = nil
        var imageURLString: String? = nil
        /// Image bytes held in memory as base64
        /// between extraction, saving and display:
        /// the saved page archive's copy. An image
        /// the saved data does not hold is not put
        /// in the text and is never fetched again.
        /// On disk the bytes live in the
        /// `imageFileName` file, never in this
        /// record.
        var imageDataBase64: String? = nil
        var imageMIMEType: String? = nil
        var altText: String? = nil
        /// File name of the kept image inside the
        /// page's text-data folder (`img1`, `img2`,
        /// ...), numbered per page in first-appearance
        /// order. The same link destination always
        /// gets the same name within the page, so one
        /// image is one file however often it appears.
        /// The extracted text carries this name; the
        /// conversion table beside it maps the number
        /// back to `imageURLString`.
        var imageFileName: String? = nil

        private enum CodingKeys: String, CodingKey {
            case kind, text, imageURLString
            case imageDataBase64, imageMIMEType
            case altText, imageFileName
        }

        init(
            kind: String, text: String? = nil,
            imageURLString: String? = nil,
            imageDataBase64: String? = nil,
            imageMIMEType: String? = nil,
            altText: String? = nil,
            imageFileName: String? = nil
        ) {
            self.kind = kind
            self.text = text
            self.imageURLString = imageURLString
            self.imageDataBase64 = imageDataBase64
            self.imageMIMEType = imageMIMEType
            self.altText = altText
            self.imageFileName = imageFileName
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(
                keyedBy: CodingKeys.self)
            kind = try container.decode(
                String.self, forKey: .kind)
            text = try container.decodeIfPresent(
                String.self, forKey: .text)
            imageURLString = try container
                .decodeIfPresent(
                    String.self, forKey: .imageURLString)
            // Older records (and older backups) embed
            // the image bytes here; they still decode,
            // and the next save writes them out as
            // img files instead.
            imageDataBase64 = try container
                .decodeIfPresent(
                    String.self, forKey: .imageDataBase64)
            imageMIMEType = try container
                .decodeIfPresent(
                    String.self, forKey: .imageMIMEType)
            altText = try container.decodeIfPresent(
                String.self, forKey: .altText)
            imageFileName = try container
                .decodeIfPresent(
                    String.self, forKey: .imageFileName)
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(
                keyedBy: CodingKeys.self)
            try container.encode(kind, forKey: .kind)
            try container.encodeIfPresent(
                text, forKey: .text)
            try container.encodeIfPresent(
                imageURLString, forKey: .imageURLString)
            // Image bytes are never embedded in the
            // stored record: they live in the img file
            // `imageFileName` names, in the same
            // text-data folder. `imageDataBase64` is
            // only the in-memory form between
            // extraction, saving and display.
            try container.encodeIfPresent(
                imageMIMEType, forKey: .imageMIMEType)
            try container.encodeIfPresent(
                altText, forKey: .altText)
            try container.encodeIfPresent(
                imageFileName, forKey: .imageFileName)
        }
    }

    /// Numbers the kept images of this page
    /// `img1`, `img2`, ... in first-appearance
    /// order. The same link destination (or, for an
    /// inline data image, the same bytes) always
    /// gets the same name, so the page holds one
    /// file per image. Page unit only: nothing is
    /// shared across pages or sites.
    mutating func assignImageFileNames() {
        var nameByKey: [String: String] = [:]
        for index in blocks.indices
        where blocks[index].kind == "image"
            && !(blocks[index].imageDataBase64 ?? "")
                .isEmpty {
            let key = blocks[index].imageURLString
                ?? blocks[index].imageDataBase64.map {
                    "data:" + $0
                }
            guard let key else { continue }
            if let existing = nameByKey[key] {
                blocks[index].imageFileName = existing
            } else {
                let name = "img\(nameByKey.count + 1)"
                nameByKey[key] = name
                blocks[index].imageFileName = name
            }
        }
    }

    /// The page's conversion table, kept as a file
    /// in the text-data folder: one `number,URL`
    /// line per kept image, the number matching
    /// `img<number>`.
    var imageConversionTableText: String {
        var seen: Set<String> = []
        var lines: [String] = []
        for block in blocks where block.kind == "image" {
            guard let fileName = block.imageFileName,
                  let urlString = block.imageURLString,
                  seen.insert(fileName).inserted
            else { continue }
            let number = fileName.dropFirst(3)
            lines.append("\(number),\(urlString)")
        }
        return lines.joined(separator: "\n")
            + (lines.isEmpty ? "" : "\n")
    }

    var previousURL: URL? {
        previousURLString.flatMap { URL(string: $0) }
    }
    var nextURL: URL? {
        nextURLString.flatMap { URL(string: $0) }
    }
    var hasImages: Bool {
        blocks.contains { $0.kind == "image" }
    }
    /// Tag-free body text alone, without the chapter
    /// title.
    var bodyPlainText: String {
        blocks.compactMap { block -> String? in
            switch block.kind {
            case "paragraph", "heading":
                let text = block.text ?? ""
                return text.isEmpty ? nil : text
            default:
                return nil
            }
        }.joined(separator: "\n\n")
    }

    /// Tag-free text for copying and sharing: the
    /// chapter title once, then the body.
    var plainText: String {
        let body = bodyPlainText
        guard let title, !title.isEmpty else {
            return body
        }
        return body.isEmpty
            ? title : title + "\n\n" + body
    }

    /// Simple display HTML assembled from the record.
    /// Font size and background colour are applied by
    /// the existing novel style script after loading,
    /// exactly as for a saved page.
    func displayHTML(showImages: Bool) -> String {
        var body = ""
        if let title, !title.isEmpty {
            body += "<h1>"
                + Self.escaped(title)
                .replacingOccurrences(
                    of: "\n", with: "<br>")
                + "</h1>\n"
        }
        for block in blocks {
            switch block.kind {
            case "heading":
                // A heading inside the body (an author
                // comment heading and the like), below
                // the chapter title's h1.
                body += "<h2>"
                    + Self.escaped(block.text ?? "")
                    .replacingOccurrences(
                        of: "\n", with: "<br>")
                    + "</h2>\n"
            case "paragraph":
                body += "<p>"
                    + Self.escaped(block.text ?? "")
                    .replacingOccurrences(
                        of: "\n", with: "<br>")
                    + "</p>\n"
            case "image":
                guard showImages else { continue }
                // Only an image the saved data holds
                // is shown. A URL-only block (held
                // before this rule, or an image the
                // saved data did not carry) is not
                // put in the text and is never
                // fetched for display.
                guard let data = block.imageDataBase64,
                      !data.isEmpty
                else { continue }
                let source = "data:"
                    + (block.imageMIMEType
                        ?? "image/jpeg")
                    + ";base64," + data
                body += "<p class=\"novel-image\"><img src=\""
                    + Self.escapedAttribute(source)
                    + "\" alt=\""
                    + Self.escapedAttribute(
                        block.altText ?? "")
                    + "\"></p>\n"
            default:
                continue
            }
        }
        return """
        <!DOCTYPE html>
        <html lang="ja"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
        html, body { max-width: 100%; overflow-x: hidden; }
        body { font-family: -apple-system, sans-serif; line-height: 1.8; margin: 0; padding: 16px; box-sizing: border-box; \(NovelTextWrapStyle.declarations) -webkit-text-size-adjust: 100%; }
        h1 { font-size: 1.25em; line-height: 1.5; \(NovelTextWrapStyle.declarations) }
        h2 { font-size: 1.1em; line-height: 1.5; \(NovelTextWrapStyle.declarations) }
        p { margin: 0 0 1em 0; max-width: 100%; \(NovelTextWrapStyle.declarations) }
        .novel-image { text-align: center; }
        .novel-image img { max-width: 100%; height: auto; }
        </style></head><body>
        \(body)</body></html>
        """
    }

    /// The same display HTML assembled off the
    /// main actor: a one-page novel's whole body
    /// is one document, and assembling it (with
    /// image data folded in) on the main actor
    /// held the screen right after showing.
    func displayHTMLOffMain(
        showImages: Bool
    ) async -> String {
        let record = self
        return await Task.detached(
            priority: .userInitiated
        ) {
            record.displayHTML(
                showImages: showImages)
        }.value
    }

    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func escapedAttribute(
        _ text: String
    ) -> String {
        escaped(text).replacingOccurrences(
            of: "\"", with: "&quot;")
    }
}

/// Extracts the chapter title and the body text
/// between a domain's body start and end markers
/// from a page's HTML. The judgement is generic:
/// markers are the registered wordings compared
/// against each element's text, id and class,
/// exactly like the previous/next wordings; no site
/// is named here. The chapter title is taken from
/// its own marker element and kept out of the body
/// blocks; a page without one extracts its body
/// alone. Returns nil when either body marker is
/// unregistered or unmatched, or when the range
/// holds no text: the caller then keeps the saved
/// page as it is.
enum NovelTextExtractor {
    /// `imageResources` maps a resolved image URL to
    /// the bytes and MIME type the saved page archive
    /// carried for it. An image the saved data holds
    /// is used as it is; one it does not hold is
    /// left out of the text and never fetched again.
    /// `links` is the previous/next judgement the
    /// caller already made for this same HTML,
    /// carried in as a value: extraction itself
    /// judges no links and reads no store, so it
    /// runs off the main actor and the same HTML
    /// is never judged twice for one save.
    static func extract(
        html: String, pageURL: URL,
        settings: NovelDomainSettings,
        imageResources: [String: (data: Data, mimeType: String?)] = [:],
        links: (previous: URL?, next: URL?)? = nil
    ) -> NovelExtractedPage? {
        let startWordings = settings.effectiveBodyStartWording
        let endWordings = settings.effectiveBodyEndWording
        guard !startWordings.isEmpty,
              !endWordings.isEmpty else { return nil }
        let document = HTMLDocument.parse(html)
        guard let start = document.markerElement(
                wordings: startWordings, isEnd: false),
              let end = document.markerElement(
                wordings: endWordings, isEnd: true),
              start.order <= end.order
        else { return nil }
        // The chapter title, from its own marker. No
        // marker, no match or an empty element leaves
        // the title unset; the document title is not
        // used, since it can carry the work title and
        // the site name as well.
        let chapterElement = settings
            .effectiveChapterTitleWording.isEmpty
            ? nil
            : document.markerElement(
                wordings: settings
                    .effectiveChapterTitleWording,
                isEnd: false)
        func markerText(
            _ element: HTMLNode?
        ) -> String? {
            element.flatMap { element -> String? in
                let text = element.textContent(
                    keepFurigana: settings.keepsFurigana)
                    .split(whereSeparator: {
                        $0.isWhitespace
                    })
                    .joined(separator: " ")
                return text.isEmpty ? nil : text
            }
        }
        let chapterTitle = markerText(chapterElement)
        // The chapter heading, from its own marker,
        // kept apart from the episode title above.
        // A page that shows none (most pages of a
        // chapter) records none; the contents
        // carries the last heading seen until the
        // next one appears.
        let headingElement = settings
            .effectiveChapterHeadingWording.isEmpty
            ? nil
            : document.markerElement(
                wordings: settings
                    .effectiveChapterHeadingWording,
                isEnd: false)
        let chapterHeading = markerText(headingElement)
        let blocks = document.blocks(
            from: start, to: end,
            excluding: [chapterElement, headingElement]
                .compactMap { $0 },
            keepFurigana: settings.keepsFurigana,
            keepImages: settings.keepsBodyImages,
            pageURL: pageURL,
            imageResources: imageResources)
        guard NovelExtractedPage(
            pageURLString: pageURL.absoluteString,
            blocks: blocks).hasBodyText
        else { return nil }
        return NovelExtractedPage(
            pageURLString: pageURL.absoluteString,
            title: chapterTitle,
            chapterHeading: chapterHeading,
            previousURLString:
                links?.previous?.absoluteString,
            nextURLString: links?.next?.absoluteString,
            blocks: blocks)
    }
}

// MARK: - Small HTML tree

/// A tolerant HTML tree for extraction only: tags,
/// attributes and text, with script/style/head
/// content dropped. It never renders anything.
private final class HTMLNode {
    enum Child {
        case element(HTMLNode)
        case text(String)
    }

    var tag: String
    var attributes: [String: String] = [:]
    var children: [Child] = []
    weak var parent: HTMLNode?
    /// Document order of the opening tag.
    var order = 0
    var depth = 0

    init(tag: String) { self.tag = tag }

    var elementChildren: [HTMLNode] {
        children.compactMap {
            if case .element(let node) = $0 { return node }
            return nil
        }
    }

    func textContent(keepFurigana: Bool) -> String {
        var result = ""
        for child in children {
            switch child {
            case .text(let text):
                result += text
            case .element(let node):
                if node.tag == "script"
                    || node.tag == "style" {
                    continue
                }
                if node.tag == "rt" || node.tag == "rp" {
                    if keepFurigana, node.tag == "rt" {
                        result += "（"
                            + node.textContent(
                                keepFurigana: keepFurigana)
                            + "）"
                    }
                    continue
                }
                if node.tag == "br" {
                    result += "\n"
                    continue
                }
                result += node.textContent(
                    keepFurigana: keepFurigana)
            }
        }
        return result
    }
}

private struct HTMLDocument {
    var root: HTMLNode
    var elements: [HTMLNode]
    var title: String?

    private static let voidTags: Set<String> = [
        "area", "base", "br", "col", "embed", "hr",
        "img", "input", "link", "meta", "param",
        "source", "track", "wbr",
    ]
    private static let blockTags: Set<String> = [
        "address", "article", "aside", "blockquote",
        "dd", "details", "div", "dl", "dt",
        "figcaption", "figure", "footer", "h1", "h2",
        "h3", "h4", "h5", "h6", "header", "hr", "li",
        "main", "nav", "ol", "p", "pre", "section",
        "table", "td", "th", "tr", "ul",
    ]

    static func parse(_ html: String) -> HTMLDocument {
        let root = HTMLNode(tag: "#root")
        var stack: [HTMLNode] = [root]
        var elements: [HTMLNode] = []
        var title: String?
        var order = 0
        var index = html.startIndex
        func appendText(_ raw: String) {
            let text = decodeEntities(raw)
            guard !text.isEmpty else { return }
            stack.last?.children.append(.text(text))
        }
        while index < html.endIndex {
            guard let open = html[index...].firstIndex(of: "<")
            else {
                appendText(String(html[index...]))
                break
            }
            if open > index {
                appendText(String(html[index..<open]))
            }
            // Comments and declarations carry no body.
            if html[open...].hasPrefix("<!--") {
                if let close = html[open...]
                    .range(of: "-->") {
                    index = close.upperBound
                } else {
                    break
                }
                continue
            }
            guard let close = tagClose(in: html, from: open)
            else {
                appendText(String(html[open...]))
                break
            }
            let inside = String(
                html[html.index(after: open)..<close])
            index = html.index(after: close)
            let trimmed = inside.trimmingCharacters(
                in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("!") || trimmed.hasPrefix("?")
            {
                continue
            }
            if trimmed.hasPrefix("/") {
                let name = trimmed.dropFirst()
                    .split(whereSeparator: {
                        $0.isWhitespace
                    }).first.map(String.init)?.lowercased()
                    ?? ""
                // Close the nearest matching open tag;
                // anything above it closes with it.
                if let position = stack.lastIndex(where: {
                    $0.tag == name
                }), position > 0 {
                    stack.removeSubrange(position...)
                }
                continue
            }
            let selfClosing = trimmed.hasSuffix("/")
            let tagText = selfClosing
                ? String(trimmed.dropLast()) : trimmed
            let name = tagText.split(whereSeparator: {
                $0.isWhitespace
            }).first.map(String.init)?.lowercased() ?? ""
            guard !name.isEmpty else { continue }
            // A new paragraph or list item closes an
            // open one, as browsers do; without this a
            // page of unclosed <p> nests forever.
            if ["p", "li", "tr", "td", "th"].contains(name),
               stack.last?.tag == name {
                stack.removeLast()
            }
            let node = HTMLNode(tag: name)
            node.attributes = parseAttributes(
                String(tagText.dropFirst(name.count)))
            node.parent = stack.last
            node.depth = stack.count
            order += 1
            node.order = order
            stack.last?.children.append(.element(node))
            elements.append(node)
            if name == "script" || name == "style"
                || name == "title" {
                // Raw content up to the closing tag.
                let closer = "</" + name
                if let range = html[index...].range(
                    of: closer, options: .caseInsensitive) {
                    if name == "title" {
                        let raw = String(
                            html[index..<range.lowerBound])
                        let text = decodeEntities(raw)
                            .trimmingCharacters(
                                in: .whitespacesAndNewlines)
                        if title == nil, !text.isEmpty {
                            title = text
                        }
                    }
                    if let gt = html[range.lowerBound...]
                        .firstIndex(of: ">") {
                        index = html.index(after: gt)
                    } else {
                        index = html.endIndex
                    }
                } else {
                    index = html.endIndex
                }
                continue
            }
            if !selfClosing, !voidTags.contains(name) {
                stack.append(node)
            }
        }
        return HTMLDocument(
            root: root, elements: elements, title: title)
    }

    /// The `>` closing a tag, ignoring `>` inside
    /// quoted attribute values.
    private static func tagClose(
        in html: String, from open: String.Index
    ) -> String.Index? {
        var quote: Character?
        var index = html.index(after: open)
        while index < html.endIndex {
            let character = html[index]
            if let active = quote {
                if character == active { quote = nil }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if character == ">" {
                return index
            }
            index = html.index(after: index)
        }
        return nil
    }

    private static func parseAttributes(
        _ text: String
    ) -> [String: String] {
        var attributes: [String: String] = [:]
        var index = text.startIndex
        while index < text.endIndex {
            while index < text.endIndex,
                  text[index].isWhitespace
                    || text[index] == "/" {
                index = text.index(after: index)
            }
            guard index < text.endIndex else { break }
            var name = ""
            while index < text.endIndex,
                  !text[index].isWhitespace,
                  text[index] != "=" {
                name.append(text[index])
                index = text.index(after: index)
            }
            while index < text.endIndex,
                  text[index].isWhitespace {
                index = text.index(after: index)
            }
            var value = ""
            if index < text.endIndex, text[index] == "=" {
                index = text.index(after: index)
                while index < text.endIndex,
                      text[index].isWhitespace {
                    index = text.index(after: index)
                }
                if index < text.endIndex,
                   text[index] == "\"" || text[index] == "'" {
                    let quote = text[index]
                    index = text.index(after: index)
                    while index < text.endIndex,
                          text[index] != quote {
                        value.append(text[index])
                        index = text.index(after: index)
                    }
                    if index < text.endIndex {
                        index = text.index(after: index)
                    }
                } else {
                    while index < text.endIndex,
                          !text[index].isWhitespace {
                        value.append(text[index])
                        index = text.index(after: index)
                    }
                }
            }
            let key = name.lowercased()
            if !key.isEmpty, attributes[key] == nil {
                attributes[key] = decodeEntities(value)
            }
        }
        return attributes
    }

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = ""
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            guard character == "&",
                  let semi = text[index...]
                    .prefix(12).firstIndex(of: ";")
            else {
                result.append(character)
                index = text.index(after: index)
                continue
            }
            let entity = String(
                text[text.index(after: index)..<semi])
            let decoded: String?
            switch entity.lowercased() {
            case "amp": decoded = "&"
            case "lt": decoded = "<"
            case "gt": decoded = ">"
            case "quot": decoded = "\""
            case "apos", "#39": decoded = "'"
            case "nbsp": decoded = "\u{00A0}"
            default:
                if entity.hasPrefix("#x")
                    || entity.hasPrefix("#X"),
                   let value = UInt32(
                    entity.dropFirst(2), radix: 16),
                   let scalar = UnicodeScalar(value) {
                    decoded = String(scalar)
                } else if entity.hasPrefix("#"),
                          let value = UInt32(
                            entity.dropFirst()),
                          let scalar = UnicodeScalar(value) {
                    decoded = String(scalar)
                } else {
                    decoded = nil
                }
            }
            if let decoded {
                result += decoded
                index = text.index(after: semi)
            } else {
                result.append(character)
                index = text.index(after: index)
            }
        }
        return result
    }

    /// The element a marker list names. Entries are
    /// tried in list order; within one entry, an
    /// id/class match wins over a text match. A start
    /// marker takes the first matching element (the
    /// shallowest for id/class, the deepest for text,
    /// so an ancestor that merely contains the text
    /// is not chosen); an end marker takes the last.
    func markerElement(
        wordings: [NovelWording], isEnd: Bool
    ) -> HTMLNode? {
        for wording in wordings where !wording.isEmpty {
            var attributeMatches: [HTMLNode] = []
            var textMatches: [HTMLNode] = []
            for element in elements {
                if element.tag == "script"
                    || element.tag == "style"
                    || element.tag == "head" {
                    continue
                }
                let id = element.attributes["id"] ?? ""
                let className =
                    element.attributes["class"] ?? ""
                if wording.matches(id)
                    || wording.matches(className) {
                    attributeMatches.append(element)
                    continue
                }
                let text = NovelLinkDetector.trimmedWording(
                    element.textContent(keepFurigana: true)
                        .replacingOccurrences(
                            of: "\n", with: " "))
                if wording.matches(text) {
                    textMatches.append(element)
                }
            }
            if !attributeMatches.isEmpty {
                if isEnd {
                    return attributeMatches.max {
                        $0.order < $1.order
                    }
                }
                return attributeMatches.min {
                    ($0.depth, $0.order)
                        < ($1.depth, $1.order)
                }
            }
            if !textMatches.isEmpty {
                if isEnd {
                    return textMatches.max {
                        ($0.order, $0.depth)
                            < ($1.order, $1.depth)
                    }
                }
                return textMatches.min {
                    (-$0.depth, $0.order)
                        < (-$1.depth, $1.order)
                }
            }
        }
        return nil
    }

    /// The saved page's copy of an image whose URL
    /// changed on the way (a redirect to another
    /// host or path): the archive resource whose
    /// URL shares a name part with the page's image
    /// URL. The last path component matching (the
    /// `saved_resource` of a browser-saved page is
    /// the same name on both sides), or one shared
    /// path component carrying a digit, is enough
    /// when it names exactly one resource; anything
    /// ambiguous is no match, and the image is then
    /// fetched from its URL instead.
    private static func archiveResource(
        matching resolved: URL,
        in imageResources: [String: (
            data: Data, mimeType: String?)]
    ) -> (data: Data, mimeType: String?)? {
        func components(of urlString: String) -> [String] {
            URL(string: urlString)?.pathComponents
                .filter { $0 != "/" } ?? []
        }
        let wanted = components(
            of: resolved.absoluteString)
        guard let last = wanted.last, !last.isEmpty
        else { return nil }
        var byLastName: [(data: Data, mimeType: String?)] = []
        var bySharedPart: [(data: Data, mimeType: String?)] = []
        let sharedParts = Set(wanted.filter {
            $0.count >= 5
                && $0.contains(where: { $0.isNumber })
        })
        for (key, resource) in imageResources {
            let parts = components(of: key)
            if parts.last == last {
                byLastName.append(resource)
            } else if !sharedParts.isDisjoint(
                with: Set(parts)) {
                bySharedPart.append(resource)
            }
        }
        if byLastName.count == 1 {
            return byLastName.first
        }
        if byLastName.isEmpty, bySharedPart.count == 1 {
            return bySharedPart.first
        }
        return nil
    }

    /// Paragraph / heading / image blocks between the
    /// start element's opening and the end element's
    /// closing, in document order. The excluded
    /// element (the chapter title, when a hand-set
    /// body range happens to contain it) contributes
    /// nothing, unless it contains the range itself.
    func blocks(
        from start: HTMLNode, to end: HTMLNode,
        excluding excluded: [HTMLNode] = [],
        keepFurigana: Bool, keepImages: Bool,
        pageURL: URL,
        imageResources: [String: (data: Data, mimeType: String?)]
    ) -> [NovelExtractedPage.Block] {
        var blocks: [NovelExtractedPage.Block] = []
        var current = ""
        var currentIsHeading = false
        var finished = false

        func flush() {
            let lines = current
                .split(separator: "\n",
                       omittingEmptySubsequences: false)
                .map {
                    $0.trimmingCharacters(
                        in: .whitespaces)
                }
            var kept: [String] = []
            for line in lines {
                if line.isEmpty {
                    if let last = kept.last, !last.isEmpty {
                        kept.append("")
                    }
                } else {
                    kept.append(line)
                }
            }
            while kept.last?.isEmpty == true {
                kept.removeLast()
            }
            let text = kept.joined(separator: "\n")
            if !text.isEmpty {
                blocks.append(.init(
                    kind: currentIsHeading
                        ? "heading" : "paragraph",
                    text: text))
            }
            current = ""
            currentIsHeading = false
        }

        func imageBlock(
            _ node: HTMLNode
        ) -> NovelExtractedPage.Block? {
            let rawSource = node.attributes["data-src"]
                ?? node.attributes["src"]
                ?? node.attributes["srcset"]?
                    .split(separator: ",").first?
                    .split(whereSeparator: {
                        $0.isWhitespace
                    }).first.map(String.init)
            guard let rawSource,
                  !rawSource.isEmpty
            else { return nil }
            let alt = node.attributes["alt"]
            if rawSource.hasPrefix("data:") {
                // data:<mime>;base64,<data>
                let parts = rawSource.dropFirst(5)
                    .split(separator: ",", maxSplits: 1)
                guard parts.count == 2 else { return nil }
                let header = String(parts[0])
                let mime = header.split(separator: ";")
                    .first.map(String.init)
                return .init(
                    kind: "image",
                    imageDataBase64: String(parts[1]),
                    imageMIMEType: mime,
                    altText: alt)
            }
            guard let resolved = URL(
                string: rawSource, relativeTo: pageURL)?
                .absoluteURL,
                ShareSiteStore.isSupportedScheme(resolved)
            else { return nil }
            // An image the saved data does not
            // hold is not put in the text at all:
            // it is not fetched again, and its
            // absence (a broken link, or a copy
            // that cannot be matched) does not
            // hold back extraction or page-data
            // discard.
            guard let resource = imageResources[
                    PageArchiveStore.normalizedURLKey(resolved)]
                ?? Self.archiveResource(
                    matching: resolved,
                    in: imageResources)
            else { return nil }
            return .init(
                kind: "image",
                imageURLString: resolved.absoluteString,
                imageDataBase64: resource.data
                    .base64EncodedString(),
                imageMIMEType: resource.mimeType,
                altText: alt)
        }

        func isAncestor(
            _ ancestor: HTMLNode, of node: HTMLNode
        ) -> Bool {
            var current = node.parent
            while let parent = current {
                if parent === ancestor { return true }
                current = parent.parent
            }
            return false
        }
        // Only a chapter element sitting inside the
        // range is excluded; one wrapping the range
        // (a marker that matched a container) must
        // not take the body with it.
        let excludedElements = excluded.filter {
            element in
            element !== start && element !== end
                && !isAncestor(element, of: start)
                && !isAncestor(element, of: end)
        }

        func walk(_ node: HTMLNode, inside: Bool) {
            guard !finished else { return }
            if excludedElements.contains(where: {
                $0 === node
            }) {
                flush()
                return
            }
            let here = inside || node === start
            if here, node.tag == "script"
                || node.tag == "style"
                || node.tag == "head"
                || node.tag == "noscript" {
                if node === end { finished = true }
                return
            }
            let isBlock = Self.blockTags.contains(node.tag)
            let isHeading = node.tag.hasPrefix("h")
                && node.tag.count == 2
                && node.tag.last?.isNumber == true
            if here, isBlock {
                flush()
                if isHeading { currentIsHeading = true }
            }
            if here, node.tag == "br" {
                current += "\n"
            }
            if here, node.tag == "img", keepImages,
               let block = imageBlock(node) {
                flush()
                blocks.append(block)
            }
            if here, node.tag == "rt" || node.tag == "rp" {
                if keepFurigana, node.tag == "rt" {
                    current += "（"
                        + node.textContent(
                            keepFurigana: keepFurigana)
                        + "）"
                }
                if node === end { finished = true }
                return
            }
            for child in node.children {
                guard !finished else { break }
                switch child {
                case .text(let text):
                    if here {
                        current += text.replacingOccurrences(
                            of: "\r\n", with: "\n")
                    }
                case .element(let element):
                    walk(element, inside: here)
                }
            }
            if here, isBlock {
                flush()
            }
            if node === end {
                flush()
                finished = true
            }
        }
        walk(root, inside: false)
        flush()
        return blocks
    }
}



/// Chapter headings and episode titles read from a
/// contents page when that page is saved, in the
/// page's own order: an element matching the
/// domain's chapter-heading markers (by id, class
/// or tag name) starts a chapter, and every episode
/// link after it belongs to that chapter until the
/// next heading. The result is recorded in the
/// database at save time; opening the contents
/// never reads a contents page again, however many
/// episodes the work has.
///
/// The judgement is generic — the markers are the
/// domain's registered wordings, and a link is one
/// of this work's episodes when its address is
/// already known as one (chain, remembered list,
/// saved pages or an earlier contents record), or
/// when it stands under a registered contents
/// page's own path on the same host (the work's
/// contents at /work/ and its episodes at
/// /work/<episode>), or when it matches the
/// domain's registered novel-page patterns. Links
/// to other works on the same page meet none of
/// these and never enter. A chapter that starts on
/// an earlier contents page does not repeat its
/// heading at the top of the next one, so the
/// caller seeds `initialHeading` from the records
/// of the earlier contents pages.
enum NovelContentsChapterParser {
    struct Assignment: Equatable {
        var urlString: String
        var chapterHeading: String?
        var title: String?
        var contentsIndex: Int
        var contentsOrder: Int
        /// Whether a link to this episode matched
        /// the domain's first-episode wordings
        /// (「1話目から読む」 and the like) anywhere
        /// on the page. The contents recording
        /// ignores it; the first-episode judgement
        /// puts such an episode ahead of page
        /// order, because a continue / latest /
        /// last-read link can stand before the
        /// episode list.
        var isFirstEpisodeLink = false
    }

    static func parse(
        page: (html: String, pageURL: URL,
               contentsIndex: Int),
        settings: NovelDomainSettings,
        knownEpisodeKeys: Set<String>,
        contentsURLs: [URL],
        initialHeading: String?
    ) -> [String: Assignment] {
        let headingWordings =
            settings.effectiveChapterHeadingWording
        // Episode titles are read even when no
        // heading marker is registered yet, so a
        // work without chapters (or a domain whose
        // heading marker is still unregistered)
        // still gets its episode titles.
        let contentsKeys = Set(contentsURLs.map(
            PageArchiveStore.normalizedURLKey))
        func isEpisodeLink(_ url: URL) -> Bool {
            let key = PageArchiveStore
                .normalizedURLKey(url)
            if contentsKeys.contains(key) { return false }
            if knownEpisodeKeys.contains(key) {
                return true
            }
            // Host identity folds host case, as the
            // whole-URL normalisation does; the path
            // judgement below is separate, so http
            // vs https and a trailing slash are not
            // folded here.
            guard PageArchiveStore.hasSameHost(
                url, page.pageURL)
            else { return false }
            // Under a contents page's own path: the
            // contents path itself is the work, and
            // anything below it on the same host is
            // part of the work. A contents path of
            // "/" names no work, so it admits nothing
            // on its own.
            for contentsURL in contentsURLs
            where PageArchiveStore.hasSameHost(
                contentsURL, url) {
                var base = contentsURL.path
                if !base.hasSuffix("/") { base += "/" }
                if base != "/",
                   url.path.hasPrefix(base),
                   url.path.count > base.count {
                    return true
                }
            }
            return settings
                .matchesEpisodeRegexPatterns(url)
        }
        var result: [String: Assignment] = [:]
        var currentHeading = initialHeading
        var order = 0
        let document = HTMLDocument.parse(page.html)
        // Heading elements, outermost only: a
        // marker matching both a container and
        // the element inside it is one heading.
        var headingOrders: [Int: String] = [:]
        var headingElements: [HTMLNode] = []
        for element in document.elements {
            guard element.tag != "script",
                  element.tag != "style",
                  element.tag != "head",
                  headingWordings.contains(where: {
                      $0.matches(
                          element.attributes["id"]
                              ?? "")
                          || $0.matches(
                              element.attributes[
                                  "class"] ?? "")
                          || $0.matches(element.tag)
                  }),
                  !headingElements.contains(where: {
                      isAncestor($0, of: element)
                  })
            else { continue }
            let text = element.textContent(
                keepFurigana: settings.keepsFurigana)
                .split(whereSeparator: {
                    $0.isWhitespace
                })
                .joined(separator: " ")
            guard !text.isEmpty else { continue }
            headingElements.append(element)
            headingOrders[element.order] = text
        }
        for element in document.elements {
            if let heading =
                headingOrders[element.order] {
                currentHeading = heading
                continue
            }
            guard element.tag == "a",
                  let href = element.attributes["href"],
                  let resolved = URL(
                      string: href,
                      relativeTo: page.pageURL)?
                      .absoluteURL
            else { continue }
            let key = PageArchiveStore
                .normalizedURLKey(resolved)
            guard isEpisodeLink(resolved)
            else { continue }
            // The first-episode wordings judge the
            // link's text, id and class, like the
            // previous/next wordings. Every link to
            // the episode counts: the read-from-the-
            // first-episode button and the episode's
            // own contents row name the same address.
            let firstEpisodeWordings =
                settings.effectiveFirstEpisodeWording
            let isFirstEpisodeLink =
                !firstEpisodeWordings.isEmpty
                && firstEpisodeWordings.contains {
                    $0.matches(element.attributes["id"]
                        ?? "")
                        || $0.matches(
                            element.attributes["class"]
                                ?? "")
                        || $0.matches(
                            element.textContent(
                                keepFurigana:
                                    settings
                                        .keepsFurigana))
                }
            if var held = result[key] {
                if isFirstEpisodeLink,
                   !held.isFirstEpisodeLink {
                    held.isFirstEpisodeLink = true
                    result[key] = held
                }
                continue
            }
            result[key] = Assignment(
                urlString: resolved.absoluteString,
                chapterHeading: currentHeading,
                title: episodeTitle(
                    of: element,
                    keepFurigana:
                        settings.keepsFurigana),
                contentsIndex: page.contentsIndex,
                contentsOrder: order,
                isFirstEpisodeLink: isFirstEpisodeLink)
            order += 1
        }
        return result
    }

    private static func isAncestor(
        _ ancestor: HTMLNode, of node: HTMLNode
    ) -> Bool {
        var current = node.parent
        while let parent = current {
            if parent === ancestor { return true }
            current = parent.parent
        }
        return false
    }

    /// The episode title inside a contents link:
    /// a descendant whose id or class names a title
    /// (the title element sites put inside the
    /// link, apart from dates and counts), else
    /// the link's own text.
    private static func episodeTitle(
        of link: HTMLNode, keepFurigana: Bool
    ) -> String? {
        func cleaned(_ node: HTMLNode) -> String? {
            let text = node.textContent(
                keepFurigana: keepFurigana)
                .split(whereSeparator: {
                    $0.isWhitespace
                })
                .joined(separator: " ")
            return text.isEmpty ? nil : text
        }
        var stack = link.elementChildren
        var index = 0
        while index < stack.count {
            let node = stack[index]
            index += 1
            let id = (node.attributes["id"] ?? "")
                .lowercased()
            let className =
                (node.attributes["class"] ?? "")
                .lowercased()
            if id.contains("title")
                || className.contains("title"),
               let text = cleaned(node) {
                return text
            }
            stack.append(
                contentsOf: node.elementChildren)
        }
        return cleaned(link)
    }
}

/// The one place a save decides whether body-text
/// extraction applies, so every save entrance
/// (opened page, auto update, prefetch, pending
/// save, leaving the page) extracts the same way.
/// Novel sites only: an unregistered domain, novel
/// mode off, or the contents page extracts nothing
/// and records no links.
///
/// The store is read once on the main actor into
/// plain values (settings, registration, contents
/// position); everything after that — HTML
/// reading, login judgement, body extraction,
/// contents parsing, catalogue reading and the
/// save writing the caller does with the result —
/// runs off the main actor. The one judgement
/// still made on the main actor is the
/// previous/next link judgement, whose only
/// entrance (`NovelLinkDetector.judgeHTML`)
/// takes the main-actor store; it is made once
/// per HTML here and carried into the extraction
/// as a value, never judged again inside it.
enum NovelBodyExtractionService {
    enum PrepareOutcome {
        case extracted
        case contentsRecorded
        case failed
        case login
        case notApplicable
        /// A saved-page removal happened after the
        /// operation began: nothing was recorded,
        /// and the caller must not install the
        /// result over the cleared page.
        case superseded
    }

    struct Prepared {
        var record: NovelExtractedPage?
        var linkRecord: PageArchiveStore.RecordedNovelLinks?
        var discardPageData = false
        var outcome: PrepareOutcome = .notApplicable
        /// Settings this preparation judged with,
        /// recorded with a failure so display does
        /// not retry while they are unchanged.
        var signature: NovelExtractionSettingsSignature?
        /// A contents page prepared without
        /// recording it (the unified update's
        /// comparison): everything recording it
        /// later needs, carried with the result so
        /// the save side reuses this preparation
        /// instead of preparing the same HTML
        /// again. Nil for an episode page and for
        /// a contents page already recorded.
        var contentsRecording: ContentsRecording? = nil
    }

    /// What recording one contents page needs,
    /// as values: the registration as it stood
    /// at preparation, the page, its contents
    /// position, its HTML and the domain
    /// settings of that moment.
    struct ContentsRecording {
        var item: LinkItem
        var pageURL: URL
        var contentsIndex: Int
        var html: String
        var settings: NovelDomainSettings
    }

    /// The store values one preparation judges
    /// from, read on the main actor in one pass.
    private struct Snapshot {
        var enabled: Bool
        var registeredDomain: String?
        var item: LinkItem?
        var settings: NovelDomainSettings
        var contentsIndex: Int?

        var signature: NovelExtractionSettingsSignature {
            NovelExtractionSettingsSignature(
                enabled: enabled,
                registeredDomain: registeredDomain,
                settings: settings)
        }
    }

    @MainActor
    private static func snapshot(
        itemID: UUID, pageURL: URL,
        itemOverride: LinkItem?
    ) -> Snapshot {
        let store = NovelStore.shared
        // A caller fetching a contents page before
        // it is registered as one (the editor's
        // button, a contents-only registration)
        // names the registration as it will stand,
        // so the contents page is judged as one
        // here and in `prepare`, never extracted
        // or discarded as an episode page.
        let item = itemOverride
            ?? store.registration(for: itemID)
        return Snapshot(
            enabled: store.settings.enabled,
            registeredDomain: store.registeredDomain(
                forHost: pageURL.host),
            item: item,
            settings: store.domainSettings(
                forHost: pageURL.host),
            contentsIndex: item.flatMap {
                store.contentsIndex(of: pageURL, for: $0)
            })
    }

    /// Waits the domain's body-extraction wait after
    /// the page finishes loading, before it is saved
    /// and extracted, for sites that fill the body in
    /// after load. The one place every save entrance
    /// (opened page, auto update, prefetch, pending
    /// save, leaving the page) waits, so they all
    /// behave the same. 0 seconds, novel mode off, an
    /// unregistered domain and the contents page wait
    /// not at all. The sample re-extraction works on
    /// the held saved page and never waits. Callers
    /// re-check the shown page and their generation /
    /// accept condition after the wait, so a page the
    /// user left meanwhile is not saved over the new
    /// one.
    static func waitBeforeSave(
        itemID: UUID, pageURL: URL,
        itemOverride: LinkItem? = nil
    ) async {
        let seconds = await MainActor.run {
            let snapshot = snapshot(
                itemID: itemID, pageURL: pageURL,
                itemOverride: itemOverride)
            guard snapshot.enabled,
                  snapshot.registeredDomain != nil,
                  snapshot.contentsIndex == nil
            else { return 0 }
            return snapshot.settings
                .effectiveBodyExtractionWaitSeconds
        }
        guard seconds > 0 else { return }
        try? await Task.sleep(for: .seconds(seconds))
    }

    /// Episode addresses already known for this
    /// work from the store alone (the remembered
    /// list and the previous/next chains), read
    /// on the main actor. The catalogue and
    /// contents-record addresses are added off
    /// the main actor in `knownEpisodeKeys`.
    @MainActor
    private static func storeKnownEpisodeKeys(
        item: LinkItem, store: NovelStore
    ) -> Set<String> {
        var knownKeys = Set(
            store.episodeList(for: item.id).map(
                PageArchiveStore.normalizedURLKey))
        for chain in store.episodeChainsByItem[
            item.id.uuidString] ?? [] {
            for urlString in chain {
                if let url = URL(string: urlString) {
                    knownKeys.insert(
                        PageArchiveStore
                            .normalizedURLKey(url))
                }
            }
        }
        return knownKeys
    }

    /// Every episode address already known for
    /// this work: the store's, the saved-page
    /// catalogue's (this registration's rows
    /// alone) and earlier contents records'. The
    /// one set both the contents recording and
    /// the contents-only first-episode judgement
    /// read, so a link known as an episode in
    /// one place is known in the other too.
    private static func knownEpisodeKeys(
        itemID: UUID, storeKeys: Set<String>
    ) -> Set<String> {
        var knownKeys = storeKeys
        for entry in CoreDatabase.savedPageCatalog(
            siteID: itemID) {
            knownKeys.insert(entry.normalizedURL)
        }
        for record in CoreDatabase
            .loadNovelContentsRecords(siteID: itemID) {
            knownKeys.insert(record.normalizedURL)
        }
        return knownKeys
    }

    /// The episode links one contents page names,
    /// judged by the same parser that records
    /// chapter headings and episode titles when
    /// the page is saved. A contents-only
    /// registration and the editor's
    /// 「目次から1話目を設定」 button read the first
    /// episode from here. An episode whose link
    /// matches the domain's first-episode wordings
    /// (「1話目から読む」 and the like) comes first,
    /// ahead of page order: a contents page can
    /// show a continue / latest-episode link, or
    /// the last-read episode, before the episode
    /// list, so the first link in page order is
    /// not always the first episode. With no such
    /// wording registered, page order decides, as
    /// before. The episode-link judgement itself
    /// is the existing one — a link already known
    /// as an episode, a link under a registered
    /// contents page's own path, or a link matching
    /// the domain's novel-page patterns.
    ///
    /// Synchronous for its caller, so the parse
    /// stands on the main actor here; the values
    /// it judges from are already plain values,
    /// so an async caller could move it off.
    @MainActor
    static func contentsEpisodeURLs(
        item: LinkItem, pageURL: URL, html: String,
        settings: NovelDomainSettings,
        store: NovelStore
    ) -> [URL] {
        let assignments = NovelContentsChapterParser
            .parse(
                page: (html: html, pageURL: pageURL,
                       contentsIndex: 0),
                settings: settings,
                knownEpisodeKeys: knownEpisodeKeys(
                    itemID: item.id,
                    storeKeys: storeKnownEpisodeKeys(
                        item: item, store: store)),
                contentsURLs:
                    store.contentsURLs(for: item),
                initialHeading: nil)
        return assignments.values
            .sorted {
                if $0.isFirstEpisodeLink
                    != $1.isFirstEpisodeLink {
                    return $0.isFirstEpisodeLink
                }
                return $0.contentsOrder
                    < $1.contentsOrder
            }
            .compactMap { URL(string: $0.urlString) }
    }

    /// How many episode links one contents page
    /// names, judged with the same parser and
    /// known-episode set as the contents
    /// recording, off the main actor. The light
    /// fetch asks this before saving: a contents
    /// page naming no episode link at all is
    /// fetched again the way as before, which is
    /// a different judgement from the first
    /// episode not being found.
    static func contentsEpisodeCount(
        item: LinkItem, pageURL: URL, html: String,
        settings: NovelDomainSettings
    ) async -> Int {
        let values = await MainActor.run {
            let store = NovelStore.shared
            return (
                storeKeys: storeKnownEpisodeKeys(
                    item: item, store: store),
                contentsURLs: store.contentsURLs(
                    for: item))
        }
        return await Task.detached(
            priority: .userInitiated
        ) {
            NovelContentsChapterParser.parse(
                page: (html: html, pageURL: pageURL,
                       contentsIndex: 0),
                settings: settings,
                knownEpisodeKeys: knownEpisodeKeys(
                    itemID: item.id,
                    storeKeys: values.storeKeys),
                contentsURLs: values.contentsURLs,
                initialHeading: nil).count
        }.value
    }

    /// Records one contents page from plain
    /// values: parses the episodes it names and
    /// merges their records into the database.
    /// Runs wherever the caller runs it; the
    /// async entrances run it off the main actor.
    private static func recordContentsPage(
        _ recording: ContentsRecording,
        storeKeys: Set<String>, contentsURLs: [URL]
    ) {
        let item = recording.item
        let knownKeys = knownEpisodeKeys(
            itemID: item.id, storeKeys: storeKeys)
        let held = CoreDatabase
            .loadNovelContentsRecords(siteID: item.id)
        let initialHeading = held
            .filter {
                ($0.contentsIndex ?? Int.max)
                    < recording.contentsIndex
                    && $0.chapterHeading != nil
            }
            .max {
                ($0.contentsIndex ?? 0,
                 $0.contentsOrder ?? 0)
                    < ($1.contentsIndex ?? 0,
                       $1.contentsOrder ?? 0)
            }?.chapterHeading
        let assignments = NovelContentsChapterParser
            .parse(
                page: (html: recording.html,
                       pageURL: recording.pageURL,
                       contentsIndex:
                           recording.contentsIndex),
                settings: recording.settings,
                knownEpisodeKeys: knownKeys,
                contentsURLs: contentsURLs,
                initialHeading: initialHeading)
        let records = assignments
            .sorted { $0.value.contentsOrder
                < $1.value.contentsOrder }
            .map { key, assignment in
                NovelContentsRecord(
                    urlString: assignment.urlString,
                    normalizedURL: key,
                    title: assignment.title,
                    chapterHeading:
                        assignment.chapterHeading,
                    contentsIndex:
                        assignment.contentsIndex,
                    contentsOrder:
                        assignment.contentsOrder)
            }
        CoreDatabase.mergeNovelContentsRecords(
            siteID: item.id, records: records)
    }

    /// Records a contents page off the main
    /// actor: the store values are read on the
    /// main actor, the parse and the database
    /// merge run detached.
    private static func recordContentsPageOffMain(
        _ recording: ContentsRecording
    ) async {
        let values = await MainActor.run {
            let store = NovelStore.shared
            return (
                storeKeys: storeKnownEpisodeKeys(
                    item: recording.item, store: store),
                contentsURLs: store.contentsURLs(
                    for: recording.item))
        }
        await Task.detached(priority: .userInitiated) {
            recordContentsPage(
                recording, storeKeys: values.storeKeys,
                contentsURLs: values.contentsURLs)
        }.value
    }

    /// Records the contents page a comparison
    /// preparation carried, when the page turned
    /// out changed and is being saved: the save
    /// side of the unified update reuses the
    /// comparison's `Prepared` whole (record,
    /// link record, discard judgement and this
    /// recording) instead of preparing the same
    /// HTML a second time. An episode page's
    /// preparation carries no recording and this
    /// does nothing.
    static func recordContentsPage(
        from prepared: Prepared
    ) async {
        guard let recording = prepared.contentsRecording
        else { return }
        await recordContentsPageOffMain(recording)
    }

    /// `judgedLinks` is the previous/next
    /// judgement the caller already made for
    /// this same HTML (the unified update judges
    /// the fetched page before comparing it):
    /// carried in, the HTML is not judged again
    /// here.
    /// `precomputedHTMLAndLogin` is the HTML
    /// already taken out of this same
    /// `archiveData` and the login judgement
    /// already made over it for this same
    /// `pageURL` (the fetch side of the unified
    /// update makes both before queueing):
    /// carried in, neither is made again here.
    /// A nil `html` in it means taking the HTML
    /// out already failed, and the preparation
    /// fails as it does when that happens here;
    /// an `html` with a nil `login` is judged
    /// for login here, so the login guard is
    /// never skipped by carrying the HTML in.
    /// `token` is the clear generation captured
    /// when the caller's operation began, carried
    /// from the fetch through the extraction queue
    /// to here: a removal since then supersedes
    /// the preparation, and a contents page is not
    /// recorded for a page that was cleared.
    static func prepare(
        itemID: UUID, registeredURL: URL?,
        pageURL: URL, archiveData: Data,
        shouldRecordContentsPage: Bool = true,
        itemOverride: LinkItem? = nil,
        judgedLinks: (previous: URL?, next: URL?)? = nil,
        precomputedHTMLAndLogin: (
            html: String?,
            login: LoginPageDetector.Assessment?
        )? = nil,
        token: PageArchiveStore.SaveToken? = nil
    ) async -> Prepared {
        _ = registeredURL
        if let token,
           !PageArchiveStore.isCurrent(token) {
            return Prepared(outcome: .superseded)
        }
        let snapshot = await MainActor.run {
            snapshot(
                itemID: itemID, pageURL: pageURL,
                itemOverride: itemOverride)
        }
        guard snapshot.enabled,
              snapshot.registeredDomain != nil
        else {
            return Prepared(
                outcome: .notApplicable,
                signature: snapshot.signature)
        }
        let item = snapshot.item
        let settings = snapshot.settings
        // Reading the HTML out of the archive and
        // the login judgement over it are plain
        // computation on values: off the main
        // actor. A caller that already made both
        // for this same archive carries them in
        // above and neither is made again; a
        // carried HTML without its login judgement
        // is judged here, never passed over.
        let judged: (html: String?,
                     login: LoginPageDetector
                         .Assessment?)
        if let precomputedHTMLAndLogin,
           precomputedHTMLAndLogin.html == nil
               || precomputedHTMLAndLogin.login != nil {
            judged = precomputedHTMLAndLogin
        } else {
            let carriedHTML =
                precomputedHTMLAndLogin?.html
            judged = await Task.detached(
                priority: .userInitiated
            ) { () -> (html: String?,
                        login: LoginPageDetector
                            .Assessment?) in
                let html: String?
                if let carriedHTML {
                    html = carriedHTML
                } else {
                    NovelPerformanceCounters
                        .recordHTMLExtraction()
                    html = PageArchiveStore
                        .mainResourceHTML(
                            from: archiveData)
                }
                guard let html else {
                    return (nil, nil)
                }
                NovelPerformanceCounters
                    .recordLoginJudgement()
                return (html, LoginPageDetector.assess(
                    url: pageURL, html: html))
            }.value
        }
        guard let html = judged.html,
              let loginAssessment = judged.login
        else {
            return Prepared(
                outcome: .failed,
                signature: snapshot.signature)
        }
        // A page the login judgement catches is not
        // body text: it is neither extracted nor a
        // reason to discard page data. Saving the
        // page itself (opened by hand) is unchanged;
        // only extraction and discarding stop here.
        if loginAssessment.isLikelyLoginPage {
            LoginPageDetector.recordDiagnostic(
                url: pageURL,
                assessment: loginAssessment,
                entrance: "本文抽出")
            return Prepared(
                outcome: .login,
                signature: snapshot.signature)
        }
        // A contents page extracts no body text.
        // Saving it is the one moment its chapter
        // headings and episode titles are read and
        // recorded in the database, so opening the
        // contents later reads records alone and
        // never this page again.
        if let item,
           let contentsIndex = snapshot.contentsIndex {
            let recording = ContentsRecording(
                item: item, pageURL: pageURL,
                contentsIndex: contentsIndex,
                html: html, settings: settings)
            // The unified novel update prepares a
            // fetched page only to compare it; a
            // page judged unchanged is not saved,
            // so its contents records must not be
            // written either. The recording is
            // carried with the result, so saving
            // the changed page records it from
            // this same preparation.
            guard shouldRecordContentsPage else {
                return Prepared(
                    outcome: .contentsRecorded,
                    signature: snapshot.signature,
                    contentsRecording: recording)
            }
            if let token,
               !PageArchiveStore.isCurrent(token) {
                return Prepared(
                    outcome: .superseded,
                    signature: snapshot.signature)
            }
            await recordContentsPageOffMain(recording)
            return Prepared(
                outcome: .contentsRecorded,
                signature: snapshot.signature)
        }
        // The previous/next judgement, once for
        // this HTML, through the same off-main
        // entrance as the save side; the result
        // is carried into the extraction below
        // as a value.
        let links: (previous: URL?, next: URL?)
        if let judgedLinks {
            links = judgedLinks
        } else {
            // The same off-main judgement entrance
            // the save side uses: judging a whole
            // one-page novel's HTML on the main
            // actor held the screen for its length.
            let judged = await NovelLinkDetector
                .judgementOffMain(
                    html: html, currentURL: pageURL,
                    item: item, store: NovelStore.shared)
                .links
            links = (previous: judged.previous,
                     next: judged.next)
        }
        var record: NovelExtractedPage?
        if settings.canExtractBodyText {
            record = await Task.detached(
                priority: .userInitiated
            ) { () -> NovelExtractedPage? in
                var extracted = NovelTextExtractor.extract(
                    html: html, pageURL: pageURL,
                    settings: settings,
                    imageResources: settings.keepsBodyImages
                        ? PageArchiveStore
                            .archiveImageResources(
                                from: archiveData)
                        : [:],
                    links: (previous: links.previous,
                            next: links.next))
                if extracted != nil,
                   settings.keepsBodyImages {
                    // Images come from the saved data
                    // alone; one it does not hold was
                    // left out of the blocks above and
                    // is never fetched again.
                    extracted?.assignImageFileNames()
                }
                return extracted
            }.value
        }
        let title = record?.title
        let chapterHeading = record?.chapterHeading
        let linkRecord: PageArchiveStore.RecordedNovelLinks? =
            (title != nil || chapterHeading != nil
                || links.previous != nil
                || links.next != nil)
            ? PageArchiveStore.RecordedNovelLinks(
                pageURL: pageURL, title: title,
                chapterHeading: chapterHeading,
                previousURL: links.previous,
                nextURL: links.next,
                hasNovelText: record != nil)
            : nil
        return Prepared(
            record: record,
            linkRecord: linkRecord,
            // An image the saved data did not hold
            // is not in the text, so it is no
            // reason to keep the page data either.
            discardPageData: record != nil
                && settings.discardsPageDataAfterExtraction,
            outcome: record != nil
                ? .extracted : .failed,
            signature: snapshot.signature)
    }

    /// Re-extraction sample for the site menu: runs
    /// the current domain markers over the held saved
    /// page and shows the result. Nothing is saved
    /// or overwritten; a text-only page shows the
    /// extraction it already holds.
    struct Sample {
        var record: NovelExtractedPage?
        var message: String?
    }

    static func sample(
        item: LinkItem, pageURL: URL
    ) async -> Sample {
        let settings = await MainActor.run {
            NovelStore.shared.domainSettings(for: item)
        }
        guard settings.canExtractBodyText else {
            return Sample(
                record: nil,
                message: "このドメインには本文テキストの"
                    + "本文開始目印と本文終了目印が登録されていません。"
                    + "小説ドメイン設定で登録してください。")
        }
        let saved = await Task.detached(
            priority: .userInitiated
        ) {
            PageArchiveStore.load(
                itemID: item.id, registeredURL: item.url,
                expectedURL: pageURL)
        }.value
        guard let saved else {
            let held = await Task.detached(
                priority: .userInitiated
            ) {
                PageArchiveStore.loadNovelText(
                    itemID: item.id, registeredURL: item.url,
                    pageURL: pageURL)
            }.value
            if let held {
                return Sample(
                    record: held,
                    message: "ページデータは残っていないため、"
                        + "保存済みの本文テキストを表示しています。")
            }
            return Sample(
                record: nil,
                message: "このページの保存ページがありません。"
                    + "ページを開いて保存してから確認してください。")
        }
        let html = await Task.detached(
            priority: .userInitiated
        ) {
            NovelPerformanceCounters
                .recordHTMLExtraction()
            return PageArchiveStore.mainResourceHTML(
                from: saved.data)
        }.value
        guard let html else {
            return Sample(
                record: nil,
                message: "保存ページから本文を取り出せませんでした。")
        }
        let links = await NovelLinkDetector
            .judgementOffMain(
                html: html, currentURL: pageURL,
                item: item, store: NovelStore.shared)
            .links
        let record = await Task.detached(
            priority: .userInitiated
        ) { () -> NovelExtractedPage? in
            var extracted = NovelTextExtractor.extract(
                html: html, pageURL: pageURL,
                settings: settings,
                imageResources: settings.keepsBodyImages
                    ? PageArchiveStore.archiveImageResources(
                        from: saved.data)
                    : [:],
                links: (previous: links.previous,
                        next: links.next))
            // Re-extraction works on the held saved page
            // alone: images come from the saved data,
            // never fetched again for a sample.
            extracted?.assignImageFileNames()
            return extracted
        }.value
        guard let record else {
            return Sample(
                record: nil,
                message: "本文開始目印と本文終了目印に合う本文が"
                    + "見つかりませんでした。"
                    + "保存ページはそのまま表示されます。")
        }
        return Sample(record: record, message: nil)
    }

}

/// Site-menu sample sheet: the re-extraction result
/// for the page being read, as plain text.
struct NovelTextSampleView: View {
    let item: LinkItem
    let pageURL: URL
    @Environment(\.dismiss) private var dismiss
    @State private var sample:
        NovelBodyExtractionService.Sample?
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let message = sample?.message {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if let record = sample?.record {
                        if let title = record.title {
                            Text(title)
                                .font(.headline)
                        }
                        // The chapter title is shown
                        // above on its own, so the body
                        // alone goes here; copying uses
                        // plainText, title once plus body.
                        Text(record.bodyPlainText)
                            .font(.body)
                            .textSelection(.enabled)
                        if record.previousURLString != nil
                            || record.nextURLString != nil {
                            Divider()
                            if let previous =
                                record.previousURLString {
                                Text("前へ: \(previous)")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            if let next =
                                record.nextURLString {
                                Text("次へ: \(next)")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .navigationTitle("本文テキストのサンプル")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
                if let record = sample?.record {
                    ToolbarItem(placement: .primaryAction) {
                        Button(copied ? "コピー済み" : "コピー") {
                            UIPasteboard.general.string =
                                record.plainText
                            copied = true
                        }
                    }
                }
            }
            .task {
                if sample == nil {
                    sample = await NovelBodyExtractionService
                        .sample(item: item, pageURL: pageURL)
                }
            }
        }
    }
}
