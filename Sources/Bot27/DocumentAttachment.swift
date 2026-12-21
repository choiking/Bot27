import AppKit
import PDFKit
import UniformTypeIdentifiers

struct DocumentAttachment: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var text: String
    var truncated: Bool
    var size: Int? = nil
    var detail: String? = nil
    var storedName: String? = nil

    var fileExtension: String {
        URL(fileURLWithPath: name).pathExtension.lowercased()
    }

    var kindLabel: String {
        switch fileExtension {
        case "pdf": return "PDF"
        case "doc", "docx": return "Word"
        case "xlsx": return "Excel"
        case "pptx": return "PowerPoint"
        case "csv": return "CSV"
        case "md", "markdown": return "Markdown"
        case "json": return "JSON"
        case "xml": return "XML"
        case "yaml", "yml": return "YAML"
        case "txt", "": return "Text"
        default: return fileExtension.uppercased()
        }
    }

    var badgeText: String {
        switch fileExtension {
        case "pdf": return "PDF"
        case "doc": return "DOC"
        case "docx": return "DOCX"
        case "xlsx": return "XLSX"
        case "pptx": return "PPTX"
        case "md", "markdown": return "MD"
        case "": return "TXT"
        default: return String(fileExtension.prefix(4)).uppercased()
        }
    }

    var formattedSize: String? {
        guard let size else { return nil }
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }

    var subtitle: String {
        var parts = [kindLabel]
        if let detail, !detail.isEmpty { parts.append(detail) }
        if let formattedSize { parts.append(formattedSize) }
        if truncated { parts.append("first 60k chars") }
        return parts.joined(separator: " · ")
    }

    var prompt: String {
        // Use a fence longer than any backtick run in the document.
        let longest = text.split(whereSeparator: { $0 != "`" }).map(\.count).max() ?? 0
        let fence = String(repeating: "`", count: max(3, longest + 1))
        return "Attached file: \(name) (extracted text)\n\(fence)\n\(text)\n\(fence)"
            + (truncated ? "\n[Attachment truncated to the first \(DocumentReader.maxCharacters) characters.]" : "")
    }

    /// Splits messages saved before `Message.documents` existed back into user text + file cards.
    static func extractLegacy(from content: String) -> (content: String, documents: [DocumentAttachment]) {
        guard content.contains("Attached file: "), content.contains(" (extracted text)\n") else {
            return (content, [])
        }
        let lines = content.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var kept: [String] = []
        var documents: [DocumentAttachment] = []
        var i = 0
        while i < lines.count {
            let line = lines[i]
            if line.hasPrefix("Attached file: "), line.hasSuffix(" (extracted text)"), i + 2 < lines.count {
                let fence = lines[i + 1]
                if fence.count >= 3, fence.allSatisfy({ $0 == "`" }),
                   let close = lines[(i + 2)...].firstIndex(of: fence) {
                    let name = String(line.dropFirst("Attached file: ".count).dropLast(" (extracted text)".count))
                    let text = lines[(i + 2)..<close].joined(separator: "\n")
                    var next = close + 1
                    var truncated = false
                    if next < lines.count,
                       lines[next].hasPrefix("[Attachment truncated to the first "),
                       lines[next].hasSuffix(" characters.]") {
                        truncated = true
                        next += 1
                    }
                    let ext = URL(fileURLWithPath: name).pathExtension.lowercased()
                    let detail = inferredDetail(ext: ext, text: text)
                    documents.append(DocumentAttachment(name: name, text: text, truncated: truncated, detail: detail))
                    i = next
                    continue
                }
            }
            kept.append(line)
            i += 1
        }
        guard !documents.isEmpty else { return (content, []) }
        let cleaned = kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (cleaned, documents)
    }

    static func unitLabel(_ count: Int, _ singular: String) -> String? {
        count > 0 ? "\(count) \(count == 1 ? singular : singular + "s")" : nil
    }

    private static func inferredDetail(ext: String, text: String) -> String? {
        let lines = text.split(separator: "\n")
        switch ext {
        case "pdf":
            return unitLabel(lines.filter { $0.hasPrefix("[Page ") && $0.hasSuffix("]") }.count, "page")
        case "xlsx":
            return unitLabel(lines.filter { $0.hasPrefix("[Sheet: ") && $0.hasSuffix("]") }.count, "sheet")
        case "pptx":
            return unitLabel(lines.filter { $0.hasPrefix("[Slide ") && $0.hasSuffix("]") }.count, "slide")
        default:
            return nil
        }
    }
}

/// Optional local copies of attached files so clicking a file card opens it in its native app.
enum DocumentStore {
    static let dir: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Bot27/documents", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static func save(fileURL: URL) -> String? {
        let safeName = URL(fileURLWithPath: fileURL.lastPathComponent).lastPathComponent
        guard !safeName.isEmpty, safeName != ".", safeName != ".." else { return nil }
        let id = UUID().uuidString
        let folder = dir.appendingPathComponent(id, isDirectory: true)
        let destination = folder.appendingPathComponent(safeName)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: fileURL, to: destination)
            return "\(id)/\(safeName)"
        } catch {
            try? FileManager.default.removeItem(at: folder)
            return nil
        }
    }

    private static func parts(of storedName: String) -> (id: String, file: String)? {
        let components = storedName.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count == 2 else { return nil }
        let id = String(components[0]), file = String(components[1])
        guard UUID(uuidString: id) != nil, !file.isEmpty, file != ".", file != ".." else { return nil }
        return (id, file)
    }

    static func url(_ storedName: String) -> URL? {
        guard let (id, file) = parts(of: storedName) else { return nil }
        let path = dir.appendingPathComponent(id, isDirectory: true).appendingPathComponent(file)
        return FileManager.default.fileExists(atPath: path.path) ? path : nil
    }

    static func delete(_ documents: [DocumentAttachment]) {
        for document in documents {
            guard let storedName = document.storedName, let (id, _) = parts(of: storedName) else { continue }
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(id, isDirectory: true))
        }
    }
}

enum AttachmentError: LocalizedError {
    case unsupported, invalid(String), tooLarge, empty

    var errorDescription: String? {
        switch self {
        case .unsupported:
            return "Choose an image, PDF, Word (.doc/.docx), Excel (.xlsx), PowerPoint (.pptx), or text file. Convert older .xls/.ppt files to .xlsx/.pptx first."
        case .invalid(let reason): return reason
        case .tooLarge: return "This file is too large to read. Try a smaller file (up to 100 MB)."
        case .empty: return "No readable text was found. For scanned documents, export a PDF with searchable text first."
        }
    }
}

/// Local text extraction shared by the file picker and Finder drops. No Office installation needed.
enum DocumentReader {
    static let maxCharacters = 60_000
    static let maxFileBytes = 100 * 1024 * 1024
    static let documentExtensions = ["pdf", "doc", "docx", "xlsx", "pptx"]
    static let textTypes: [UTType] = [.plainText, .sourceCode, .json, .commaSeparatedText, .xml, .yaml]
    static let allowedContentTypes: [UTType] = [.image] + textTypes
        + documentExtensions.compactMap { UTType(filenameExtension: $0) }

    static func read(_ url: URL) throws -> DocumentAttachment {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true else { throw AttachmentError.unsupported }
        guard (info.fileSize ?? 0) <= maxFileBytes else { throw AttachmentError.tooLarge }
        let raw: String
        var detail: String? = nil
        switch url.pathExtension.lowercased() {
        case "pdf": (raw, detail) = try pdf(url)
        case "doc":
            let data = try run("/usr/bin/textutil", ["-convert", "txt", "-stdout", "-encoding", "UTF-8", url.path])
            guard let text = String(data: data, encoding: .utf8) else {
                throw AttachmentError.invalid("This Word document could not be decoded.")
            }
            raw = text
        case "docx": raw = try word(OfficeArchive(url))
        case "xlsx": (raw, detail) = try spreadsheet(OfficeArchive(url))
        case "pptx": (raw, detail) = try presentation(OfficeArchive(url))
        default:
            let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
                ?? UTType(filenameExtension: url.pathExtension)
            guard let type, textTypes.contains(where: { type.conforms(to: $0) }) else {
                throw AttachmentError.unsupported
            }
            guard let text = String(data: try Data(contentsOf: url), encoding: .utf8) else {
                throw AttachmentError.invalid("This text file is not UTF-8. Save it as UTF-8 and try again.")
            }
            raw = text
        }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw AttachmentError.empty }
        return DocumentAttachment(name: url.lastPathComponent, text: String(text.prefix(maxCharacters)),
                                  truncated: text.count > maxCharacters, size: info.fileSize, detail: detail)
    }

    private static func pdf(_ url: URL) throws -> (String, String?) {
        guard let document = PDFDocument(url: url) else {
            throw AttachmentError.invalid("This PDF could not be opened. It may be damaged.")
        }
        guard !document.isLocked else {
            throw AttachmentError.invalid("This PDF is password-protected. Unlock it and save a copy first.")
        }
        var output = "", hasText = false
        for i in 0..<document.pageCount {
            let text = document.page(at: i)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            hasText = hasText || !text.isEmpty
            output += "[Page \(i + 1)]\n" + (text.isEmpty ? "[No searchable text on this page.]" : text) + "\n\n"
            if output.count > maxCharacters { break }
        }
        guard hasText else { throw AttachmentError.empty }
        return (output, DocumentAttachment.unitLabel(document.pageCount, "page"))
    }

    private static func word(_ archive: OfficeArchive) throws -> String {
        let document = try archive.xml("word/document.xml")
        guard let body = document.descendants("body").first else {
            throw AttachmentError.invalid("This Word document has no document body.")
        }
        return body.prose
    }

    private static func spreadsheet(_ archive: OfficeArchive) throws -> (String, String?) {
        let workbook = try archive.xml("xl/workbook.xml")
        let relations = try archive.relationships(for: "xl/workbook.xml")
        let sharedPath = relations.values.first { $0.type.hasSuffix("/sharedStrings") }?.path
        let strings = try sharedPath.map { try archive.xml($0).descendants("si").map(\.inlineText) } ?? []
        let stylePath = relations.values.first { $0.type.hasSuffix("/styles") }?.path
        let styles = try stylePath.map { try archive.xml($0) }
        let formats = styles?.descendants("cellXfs").first?.children.map { Int($0.attributes["numFmtId"] ?? "0") ?? 0 } ?? []
        let customFormats = Dictionary((styles?.descendants("numFmt") ?? []).compactMap { node -> (Int, String)? in
            guard let id = node.attributes["numFmtId"].flatMap(Int.init), let code = node.attributes["formatCode"] else { return nil }
            return (id, code)
        }, uniquingKeysWith: { _, last in last })
        let date1904 = ["1", "true"].contains(workbook.descendants("workbookPr").first?.attributes["date1904"] ?? "")
        let worksheets: [(name: String, path: String)] = try workbook.descendants("sheet").compactMap { sheet in
            guard let id = sheet.relationshipID, let relationship = relations[id] else {
                throw AttachmentError.invalid("This workbook contains a missing sheet reference.")
            }
            // Chart sheets have no cell data.
            guard relationship.type.hasSuffix("/worksheet") else { return nil }
            return (sheet.attributes["name"] ?? "Untitled", relationship.path)
        }
        let detail = DocumentAttachment.unitLabel(worksheets.count, "sheet")
        var output = "", hasValue = false
        for worksheet in worksheets {
            let root = try archive.xml(worksheet.path)
            output += "[Sheet: \(worksheet.name)]\n"
            for row in root.descendants("row") {
                var cells: [String] = []
                for cell in row.children where cell.name == "c" {
                    let value = cell.children.first { $0.name == "v" }?.value ?? ""
                    let formula = cell.children.first { $0.name == "f" }?.value
                    var rendered = value
                    switch cell.attributes["t"] {
                    case "s":
                        guard let index = Int(value), strings.indices.contains(index) else {
                            throw AttachmentError.invalid("This workbook contains an invalid shared string reference.")
                        }
                        rendered = strings[index]
                    case "inlineStr": rendered = cell.children.first { $0.name == "is" }?.inlineText ?? ""
                    case "b": rendered = value == "1" ? "TRUE" : "FALSE"
                    default:
                        if let style = cell.attributes["s"].flatMap(Int.init), formats.indices.contains(style),
                           let number = Double(value), number.isFinite {
                            rendered = formattedNumber(number, raw: value, format: formats[style],
                                                       custom: customFormats[formats[style]], date1904: date1904)
                        }
                    }
                    if let formula, !formula.isEmpty {
                        rendered += rendered.isEmpty ? "=\(formula) [no cached result]" : " [formula: =\(formula); cached result]"
                    }
                    guard !rendered.isEmpty else { continue }
                    hasValue = true
                    // Explicit addresses preserve empty columns/rows without huge sparse tables.
                    cells.append("\(cell.attributes["r"] ?? "Cell"): \(rendered)")
                }
                if !cells.isEmpty { output += cells.joined(separator: "\t") + "\n" }
                if output.count > maxCharacters { return (output, detail) }
            }
            output += "\n"
            if output.count > maxCharacters { break }
        }
        guard hasValue else { throw AttachmentError.empty }
        return (output, detail)
    }

    private static func formattedNumber(_ value: Double, raw: String, format: Int, custom: String?, date1904: Bool) -> String {
        // Interpret date styles in UTC, preserving Excel's 1900/1904 date systems.
        let code = (custom ?? "").lowercased()
            .replacingOccurrences(of: "\"[^\"]*\"|\\\\.|\\[[^\\]]*\\]", with: "", options: .regularExpression)
        let builtInDate = [14, 15, 16, 17, 22, 27, 28, 29, 30, 31, 34, 35, 36, 50, 51, 52, 53, 54, 57, 58].contains(format)
        let builtInTime = [18, 19, 20, 21, 22, 32, 33, 45, 47, 55, 56].contains(format)
        let hasDate = builtInDate || code.contains("y") || code.contains("d")
        let hasTime = builtInTime || code.contains("h") || code.contains("s")
        guard hasDate || hasTime, abs(value) < 3_000_000 else { return raw }
        if !date1904 && value >= 60 && value < 61 && hasDate { return "1900-02-29 [Excel serial: \(raw)]" }
        let base = date1904 ? -2_082_844_800.0 : -2_209_075_200.0 // 1904-01-01 / 1899-12-31
        let days = !date1904 && value >= 60 ? value - 1 : value
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = hasDate ? (hasTime ? "yyyy-MM-dd HH:mm:ss" : "yyyy-MM-dd") : "HH:mm:ss"
        return formatter.string(from: Date(timeIntervalSince1970: base + days * 86_400))
    }

    private static func presentation(_ archive: OfficeArchive) throws -> (String, String?) {
        let deck = try archive.xml("ppt/presentation.xml")
        let relations = try archive.relationships(for: "ppt/presentation.xml")
        var output = "", hasText = false
        let slides = deck.descendants("sldId")
        // Follow the presentation's relationship order, not slide filenames.
        for (index, slide) in slides.enumerated() {
            guard let id = slide.relationshipID, let path = relations[id]?.path else {
                throw AttachmentError.invalid("This presentation contains a missing slide reference.")
            }
            let text = try archive.xml(path).prose.trimmingCharacters(in: .whitespacesAndNewlines)
            hasText = hasText || !text.isEmpty
            output += "[Slide \(index + 1)]\n" + (text.isEmpty ? "[No text on this slide.]" : text) + "\n"
            let notes = try archive.relationships(for: path, optional: true).values.first { $0.type.hasSuffix("/notesSlide") }
            if let notes {
                let root = try archive.xml(notes.path)
                // Skip automatic slide numbers, headers and footers.
                let notesText = root.descendants("sp").filter { shape in
                    !shape.descendants("ph").contains { ["sldNum", "hdr", "ftr", "dt", "sldImg"].contains($0.attributes["type"] ?? "") }
                }.map(\.prose).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !notesText.isEmpty { output += "[Speaker notes]\n\(notesText)\n"; hasText = true }
            }
            output += "\n"
            if output.count > maxCharacters { break }
        }
        guard hasText else { throw AttachmentError.empty }
        return (output, DocumentAttachment.unitLabel(slides.count, "slide"))
    }

    /// Bounded subprocess output, with a timeout. Arguments never pass through a shell.
    fileprivate static func run(_ executable: String, _ arguments: [String], limit: Int = 32 * 1024 * 1024) throws -> Data {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30, execute: timeout)
        defer {
            timeout.cancel()
            try? pipe.fileHandleForReading.close()
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
        }
        var data = Data()
        while let chunk = try pipe.fileHandleForReading.read(upToCount: 64 * 1024), !chunk.isEmpty {
            guard data.count + chunk.count <= limit else { throw AttachmentError.tooLarge }
            data.append(chunk)
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw AttachmentError.invalid("The document could not be read. It may be damaged, encrypted, or too complex. Try exporting a new copy.")
        }
        return data
    }
}

private final class OfficeArchive {
    let url: URL
    let entries: Set<String>
    private var bytesRead = 0

    struct Relationship {
        let path: String
        let type: String
    }

    init(_ url: URL) throws {
        self.url = url
        let listing = try DocumentReader.run("/usr/bin/unzip", ["-Z1", url.path], limit: 2 * 1024 * 1024)
        guard let names = String(data: listing, encoding: .utf8) else {
            throw AttachmentError.invalid("The Office file has an invalid archive directory.")
        }
        entries = Set(names.split(separator: "\n").map(String.init))
    }

    func xml(_ path: String) throws -> OfficeNode {
        // unzip treats member names as patterns; don't allow wildcard matches.
        guard entries.contains(path), !path.contains(where: { "*?[]".contains($0) }) else {
            throw AttachmentError.invalid("The Office file is missing a required document part.")
        }
        let data = try DocumentReader.run("/usr/bin/unzip", ["-p", url.path, path])
        bytesRead += data.count
        guard bytesRead <= 64 * 1024 * 1024 else { throw AttachmentError.tooLarge }
        return try OfficeXML.parse(data)
    }

    func relationships(for part: String, optional: Bool = false) throws -> [String: Relationship] {
        let base = (part as NSString).deletingLastPathComponent
        let path = base + "/_rels/" + (part as NSString).lastPathComponent + ".rels"
        if optional && !entries.contains(path) { return [:] }
        let root = try xml(path)
        var result: [String: Relationship] = [:]
        for node in root.descendants("Relationship") {
            guard node.attributes["TargetMode"] != "External",
                  let id = node.attributes["Id"], let target = node.attributes["Target"],
                  let decoded = target.removingPercentEncoding else { continue }
            let combined = decoded.hasPrefix("/") ? decoded : "/" + base + "/" + decoded
            let normalized = (combined as NSString).standardizingPath
            guard normalized.hasPrefix("/"), !normalized.contains(":") else { continue }
            result[id] = Relationship(path: String(normalized.dropFirst()), type: node.attributes["Type"] ?? "")
        }
        return result
    }
}

private final class OfficeNode {
    let name: String
    let attributes: [String: String]
    var children: [OfficeNode] = []
    var value = ""

    init(_ name: String, _ attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }

    func descendants(_ name: String) -> [OfficeNode] {
        children.flatMap { ($0.name == name ? [$0] : []) + $0.descendants(name) }
    }

    var relationshipID: String? {
        attributes.first { $0.key.hasSuffix(":id") }?.value
    }

    var inlineText: String {
        if name == "t" { return value }
        if name == "rPh" { return "" } // Excel phonetic annotations are not cell text.
        return children.map(\.inlineText).joined()
    }

    var prose: String {
        switch name {
        case "t": return value
        case "tab": return "\t"
        case "br", "cr": return "\n"
        case "del", "instrText": return ""
        default:
            let text = children.map(\.prose).joined()
            return text + (["p", "tr"].contains(name) ? "\n" : name == "tc" ? "\t" : "")
        }
    }
}

private final class OfficeXML: NSObject, XMLParserDelegate {
    var root: OfficeNode?
    var stack: [OfficeNode] = []
    var nodes = 0

    static func parse(_ data: Data) throws -> OfficeNode {
        let delegate = OfficeXML(), parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), let root = delegate.root else {
            throw AttachmentError.invalid("The Office file contains invalid or overly complex XML.")
        }
        return root
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        nodes += 1
        guard nodes <= 250_000, stack.count < 100 else { parser.abortParsing(); return }
        let name = elementName.split(separator: ":").last.map(String.init) ?? elementName
        let node = OfficeNode(name, attributes)
        if let parent = stack.last { parent.children.append(node) } else { root = node }
        stack.append(node)
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { stack.last?.value += string }
    func parser(_ parser: XMLParser, didEndElement: String, namespaceURI: String?, qualifiedName: String?) { _ = stack.popLast() }
    func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName: String, value: String?) { parser.abortParsing() }
    func parser(_ parser: XMLParser, foundExternalEntityDeclarationWithName: String, publicID: String?, systemID: String?) { parser.abortParsing() }
}
