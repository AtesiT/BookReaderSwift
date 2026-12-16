import SwiftUI
import SwiftData
import PDFKit
import UniformTypeIdentifiers
import Compression
import AppKit

extension Notification.Name {
    static let openBookRequested = Notification.Name("openBookRequested")
    static let focusSearchRequested = Notification.Name("focusSearchRequested")
    static let closeBookRequested = Notification.Name("closeBookRequested")
    static let addBookmarkRequested = Notification.Name("addBookmarkRequested")
    static let nextMatchRequested = Notification.Name("nextMatchRequested")
    static let previousMatchRequested = Notification.Name("previousMatchRequested")
    static let increaseFontSizeRequested = Notification.Name("increaseFontSizeRequested")
    static let decreaseFontSizeRequested = Notification.Name("decreaseFontSizeRequested")
    static let jumpToProgressRequested = Notification.Name("jumpToProgressRequested")
}

enum BookFormat: String, Codable, CaseIterable {
    case txt
    case md
    case pdf
    case epub

    var displayName: String {
        switch self {
        case .txt: return "TXT"
        case .md: return "Markdown"
        case .pdf: return "PDF"
        case .epub: return "EPUB"
        }
    }

    var systemImage: String {
        switch self {
        case .txt: return "doc.text"
        case .md: return "doc.richtext"
        case .pdf: return "doc.fill"
        case .epub: return "books.vertical"
        }
    }
}

enum ReadingTheme: String, Codable, CaseIterable, Identifiable {
    case light
    case sepia
    case dark

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .light: return "Светлая"
        case .sepia: return "Сепия"
        case .dark: return "Тёмная"
        }
    }

    var backgroundColor: Color {
        switch self {
        case .light: return Color.white
        case .sepia: return Color(red: 0.96, green: 0.92, blue: 0.82)
        case .dark: return Color(red: 0.11, green: 0.11, blue: 0.12)
        }
    }

    var textColor: Color {
        switch self {
        case .light: return Color.black
        case .sepia: return Color(red: 0.25, green: 0.18, blue: 0.1)
        case .dark: return Color(white: 0.92)
        }
    }
}

enum ReadingFont: String, Codable, CaseIterable, Identifiable {
    case system
    case serif
    case monospaced

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "Системный"
        case .serif: return "С засечками"
        case .monospaced: return "Моноширинный"
        }
    }

    func font(size: CGFloat) -> Font {
        switch self {
        case .system: return .system(size: size)
        case .serif: return .system(size: size, design: .serif)
        case .monospaced: return .system(size: size, design: .monospaced)
        }
    }
}

enum LibrarySortOrder: String, CaseIterable, Identifiable {
    case title
    case author
    case recentlyAdded
    case recentlyOpened

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .title: return "По названию"
        case .author: return "По автору"
        case .recentlyAdded: return "По дате добавления"
        case .recentlyOpened: return "По последнему чтению"
        }
    }
}

@Model
final class Book {
    var title: String
    var author: String?
    var formatRaw: String
    var content: String
    @Attribute(.externalStorage) var pdfData: Data?
    @Attribute(.externalStorage) var epubData: Data?
    var importedAt: Date
    var lastProgress: Double
    var lastPageIndex: Int
    var coverSeed: String

    @Relationship(deleteRule: .cascade, inverse: \Bookmark.book)
    var bookmarks: [Bookmark] = []

    @Relationship(deleteRule: .cascade, inverse: \ReadingSession.book)
    var readingSession: ReadingSession?

    var format: BookFormat {
        get { BookFormat(rawValue: formatRaw) ?? .txt }
        set { formatRaw = newValue.rawValue }
    }

    var lastOpenedDate: Date? {
        readingSession?.lastOpened
    }

    init(title: String, author: String? = nil, format: BookFormat, content: String = "", pdfData: Data? = nil, epubData: Data? = nil) {
        self.title = title
        self.author = author
        self.formatRaw = format.rawValue
        self.content = content
        self.pdfData = pdfData
        self.epubData = epubData
        self.importedAt = .now
        self.lastProgress = 0
        self.lastPageIndex = 0
        self.coverSeed = UUID().uuidString
    }
}

@Model
final class ReadingSession {
    var lastOpened: Date
    var openCount: Int
    var book: Book?

    init(lastOpened: Date = .now, openCount: Int = 0) {
        self.lastOpened = lastOpened
        self.openCount = openCount
    }
}

@Model
final class Bookmark {
    var label: String
    var progress: Double
    var createdAt: Date
    var book: Book?

    init(label: String, progress: Double, createdAt: Date = .now, book: Book? = nil) {
        self.label = label
        self.progress = progress
        self.createdAt = createdAt
        self.book = book
    }
}

struct ZipArchive {
    struct Entry {
        let name: String
        let compressionMethod: UInt16
        let compressedSize: UInt32
        let uncompressedSize: UInt32
        let localHeaderOffset: UInt32
    }
    
    private let data: Data
    let entries: [Entry]
    
    init?(data: Data) {
        self.data = data
        guard let entries = ZipArchive.parseCentralDirectory(data: data) else { return nil }
        self.entries = entries
    }
    
    private static func parseCentralDirectory(data: Data) -> [Entry]? {
        guard let eocdOffset = findEndOfCentralDirectory(in: data) else { return nil }
        guard eocdOffset + 22 <= data.count else { return nil }
        
        let entryCount = data.readUInt16(at: eocdOffset + 10)
        let centralDirectorySize = data.readUInt32(at: eocdOffset + 12)
        let centralDirectoryOffset = data.readUInt32(at: eocdOffset + 16)
        
        guard centralDirectoryOffset != 0xFFFFFFFF,
              entryCount != 0xFFFF,
              centralDirectorySize != 0xFFFFFFFF else {
            return nil
        }
        
        var entries: [Entry] = []
        var offset = Int(centralDirectoryOffset)
        let endOffset = offset + Int(centralDirectorySize)
        
        for _ in 0..<entryCount {
            guard offset + 46 <= data.count, offset + 46 <= endOffset else { break }
            let signature = data.readUInt32(at: offset)
            guard signature == 0x02014b50 else { break }
            
            let compressionMethod = data.readUInt16(at: offset + 10)
            let compressedSize = data.readUInt32(at: offset + 20)
            let uncompressedSize = data.readUInt32(at: offset + 24)
            let nameLength = Int(data.readUInt16(at: offset + 28))
            let extraLength = Int(data.readUInt16(at: offset + 30))
            let commentLength = Int(data.readUInt16(at: offset + 32))
            let localHeaderOffset = data.readUInt32(at: offset + 42)
            
            let nameStart = offset + 46
            guard nameStart + nameLength <= data.count else { break }
            let nameData = data.subdata(in: nameStart..<nameStart + nameLength)
            let name = String(data: nameData, encoding: .utf8)
            ?? String(data: nameData, encoding: .windowsCP1251)
            ?? String(data: nameData, encoding: .isoLatin1)
            ?? ""
            
            entries.append(Entry(
                name: name,
                compressionMethod: compressionMethod,
                compressedSize: compressedSize,
                uncompressedSize: uncompressedSize,
                localHeaderOffset: localHeaderOffset
            ))
            
            offset = nameStart + nameLength + extraLength + commentLength
        }
        
        return entries
    }
    
    private static func findEndOfCentralDirectory(in data: Data) -> Int? {
        guard data.count >= 22 else { return nil }
        let searchRange = max(0, data.count - 65557)
        var i = data.count - 22
        while i >= searchRange {
            if data.readUInt32(at: i) == 0x06054b50 {
                let commentLength = Int(data.readUInt16(at: i + 20))
                if i + 22 + commentLength <= data.count {
                    return i
                }
            }
            i -= 1
        }
        return nil
    }
    
    func contents(of entry: Entry) -> Data? {
        let offset = Int(entry.localHeaderOffset)
        guard offset + 30 <= data.count else { return nil }
        guard data.readUInt32(at: offset) == 0x04034b50 else { return nil }
        
        let nameLength = Int(data.readUInt16(at: offset + 26))
        let extraLength = Int(data.readUInt16(at: offset + 28))
        let dataStart = offset + 30 + nameLength + extraLength
        guard dataStart + Int(entry.compressedSize) <= data.count else { return nil }
        
        let compressedData = data.subdata(in: dataStart..<dataStart + Int(entry.compressedSize))
        
        switch entry.compressionMethod {
        case 0:
            return compressedData
        case 8:
            return ZipArchive.inflate(compressedData, expectedSize: Int(entry.uncompressedSize))
        default:
            return nil
        }
    }
    
    private static func inflate(_ data: Data, expectedSize: Int) -> Data? {
        let maxSize = 100 * 1024 * 1024
        guard expectedSize > 0, expectedSize <= maxSize else { return nil }
        var destBuffer = [UInt8](repeating: 0, count: expectedSize)
        let result = data.withUnsafeBytes { (srcPtr: UnsafeRawBufferPointer) -> Int in
            guard let srcBase = srcPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return destBuffer.withUnsafeMutableBufferPointer { destPtr -> Int in
                guard let destBase = destPtr.baseAddress else { return 0 }
                return compression_decode_buffer(destBase, expectedSize, srcBase, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard result == expectedSize else { return nil }
        return Data(destBuffer[0..<result])
    }
}

private extension Data {
    func readUInt16(at offset: Int) -> UInt16 {
        guard offset + 2 <= count else { return 0 }
        return UInt16(self[self.startIndex + offset]) | (UInt16(self[self.startIndex + offset + 1]) << 8)
    }

    func readUInt32(at offset: Int) -> UInt32 {
        guard offset + 4 <= count else { return 0 }
        let b0 = UInt32(self[self.startIndex + offset])
        let b1 = UInt32(self[self.startIndex + offset + 1])
        let b2 = UInt32(self[self.startIndex + offset + 2])
        let b3 = UInt32(self[self.startIndex + offset + 3])
        return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
    }
}

struct EPUBParser {
    struct ParsedBook {
        let title: String?
        let author: String?
        let content: String
    }

    private static let namedEntities: [String: String] = [
        "nbsp": " ",
        "amp": "&",
        "lt": "<",
        "gt": ">",
        "quot": "\"",
        "apos": "'",
        "shy": "",
        "laquo": "«",
        "raquo": "»",
        "mdash": "—",
        "ndash": "–",
        "hellip": "…",
        "lsquo": "‘",
        "rsquo": "’",
        "ldquo": "“",
        "rdquo": "”",
        "bdquo": "„",
        "sbquo": "‚",
        "copy": "©",
        "reg": "®",
        "trade": "™",
        "deg": "°",
        "sect": "§",
        "para": "¶",
        "middot": "·",
        "bull": "•",
        "thinsp": "\u{2009}",
        "ensp": "\u{2002}",
        "emsp": "\u{2003}"
    ]

    static func parse(data: Data) -> ParsedBook? {
        guard let archive = ZipArchive(data: data) else { return nil }

        var entriesByName: [String: ZipArchive.Entry] = [:]
        var entriesByLowercasedName: [String: ZipArchive.Entry] = [:]
        for entry in archive.entries {
            let normalizedName = normalizePath(basePath: "", href: entry.name)
            if entriesByName[normalizedName] == nil {
                entriesByName[normalizedName] = entry
            }
            let lower = normalizedName.lowercased()
            if entriesByLowercasedName[lower] == nil {
                entriesByLowercasedName[lower] = entry
            }
        }

        guard let containerEntry = entriesByName["META-INF/container.xml"] ?? entriesByLowercasedName["meta-inf/container.xml"],
              let containerData = archive.contents(of: containerEntry) else {
            return nil
        }
        let containerXML = TextDecoding.decodeTextFile(containerData)

        guard let opfPath = extractOPFPath(from: containerXML) else { return nil }

        guard let opfEntry = findEntry(
            href: opfPath,
            basePath: "",
            in: entriesByName,
            lowercasedEntries: entriesByLowercasedName
        ),
              let opfData = archive.contents(of: opfEntry) else {
            return nil
        }
        let opfXML = TextDecoding.decodeTextFile(opfData)
        let normalizedOpfName = normalizePath(basePath: "", href: opfEntry.name)
        let basePath = (normalizedOpfName as NSString).deletingLastPathComponent

        let title = extractMetadataTag("title", from: opfXML)
        let author = extractMetadataTag("creator", from: opfXML)

        let manifest = extractManifest(from: opfXML)
        let spine = extractSpine(from: opfXML)

        var chapters: [String] = []
        for idref in spine {
            guard let href = manifest[idref],
                  let entry = findEntry(
                    href: href,
                    basePath: basePath,
                    in: entriesByName,
                    lowercasedEntries: entriesByLowercasedName
                  ),
                  let itemData = archive.contents(of: entry) else { continue }

            let html = TextDecoding.decodeTextFile(itemData)
            let chapterText = stripHTML(html)
            guard !chapterText.isEmpty else { continue }
            chapters.append(chapterText)
        }

        let content = chapters.joined(separator: "\n\n")
        guard !content.isEmpty else { return nil }

        return ParsedBook(title: title, author: author, content: content)
    }

    private static func findEntry(
        href: String,
        basePath: String,
        in entries: [String: ZipArchive.Entry],
        lowercasedEntries: [String: ZipArchive.Entry]
    ) -> ZipArchive.Entry? {
        let withoutFragment = href
            .split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
            .first
            .map(String.init) ?? href

        var variants = [withoutFragment]
        if let decoded = withoutFragment.removingPercentEncoding, decoded != withoutFragment {
            variants.insert(decoded, at: 0)
        }

        for variant in variants {
            let candidate = normalizePath(basePath: basePath, href: variant)
            if let entry = entries[candidate] ?? lowercasedEntries[candidate.lowercased()] {
                return entry
            }
        }

        for variant in variants {
            let candidate = normalizePath(basePath: "", href: variant)
            if let entry = entries[candidate] ?? lowercasedEntries[candidate.lowercased()] {
                return entry
            }
        }

        return nil
    }

    private static func normalizePath(basePath: String, href: String) -> String {
        let sanitizedBase = basePath.replacingOccurrences(of: "\\", with: "/")
        let sanitizedHref = href.replacingOccurrences(of: "\\", with: "/")
        let combined = sanitizedBase.isEmpty ? sanitizedHref : sanitizedBase + "/" + sanitizedHref
        var parts: [Substring] = []
        for part in combined.split(separator: "/", omittingEmptySubsequences: true) {
            if part == "." { continue }
            if part == ".." {
                if !parts.isEmpty { parts.removeLast() }
                continue
            }
            parts.append(part)
        }
        return parts.joined(separator: "/")
    }

    private static func extractOPFPath(from xml: String) -> String? {
        let pattern = #"full-path\s*=\s*["']([^"']+)["']"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
            return nil
        }
        let nsString = xml as NSString
        guard let match = regex.firstMatch(in: xml, range: NSRange(location: 0, length: nsString.length)),
              match.numberOfRanges >= 2 else {
            return nil
        }
        return decodeEntities(nsString.substring(with: match.range(at: 1)))
    }

    private static func extractMetadataTag(_ localName: String, from xml: String) -> String? {
        let escaped = NSRegularExpression.escapedPattern(for: localName)
        let pattern = "<(?:[A-Za-z0-9_-]+:)?\(escaped)\\b[^>]*>(.*?)</(?:[A-Za-z0-9_-]+:)?\(escaped)\\s*>"
        guard let regex = try? NSRegularExpression(
            pattern: pattern,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) else {
            return nil
        }
        let nsString = xml as NSString
        guard let match = regex.firstMatch(in: xml, range: NSRange(location: 0, length: nsString.length)),
              match.numberOfRanges >= 2 else {
            return nil
        }
        let rawValue = nsString.substring(with: match.range(at: 1))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let withoutTags = rawValue.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let decoded = decodeEntities(withoutTags).trimmingCharacters(in: .whitespacesAndNewlines)
        return decoded.isEmpty ? nil : decoded
    }

    private static func extractManifest(from xml: String) -> [String: String] {
        var manifest: [String: String] = [:]
        for tagContent in extractOpeningTags(named: "item", from: xml) {
            let attrs = parseAttributes(from: tagContent)
            if let id = attrs["id"], let href = attrs["href"] {
                manifest[id] = decodeEntities(href)
            }
        }
        return manifest
    }

    private static func extractSpine(from xml: String) -> [String] {
        guard let spineStartRange = xml.range(of: "<spine"),
              let spineOpenEnd = xml.range(of: ">", range: spineStartRange.upperBound..<xml.endIndex),
              let spineCloseRange = xml.range(of: "</spine>", range: spineOpenEnd.upperBound..<xml.endIndex) else {
            return []
        }

        let spineXML = String(xml[spineOpenEnd.upperBound..<spineCloseRange.lowerBound])

        var spine: [String] = []
        for tagContent in extractOpeningTags(named: "itemref", from: spineXML) {
            let attrs = parseAttributes(from: tagContent)
            if let idref = attrs["idref"] {
                spine.append(idref)
            }
        }
        return spine
    }

    private static func extractOpeningTags(named tagName: String, from xml: String) -> [String] {
        let pattern = "<\(NSRegularExpression.escapedPattern(for: tagName))\\b([^>]*)>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
            return []
        }
        let nsString = xml as NSString
        let matches = regex.matches(in: xml, range: NSRange(location: 0, length: nsString.length))
        return matches.compactMap { match in
            guard match.numberOfRanges >= 2 else { return nil }
            return nsString.substring(with: match.range(at: 1))
        }
    }

    private static func parseAttributes(from fragment: String) -> [String: String] {
        var result: [String: String] = [:]
        let pattern = #"(\w[\w-]*)\s*=\s*(?:"([^"]*)"|'([^']*)')"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return result }
        let nsString = fragment as NSString
        let matches = regex.matches(in: fragment, range: NSRange(location: 0, length: nsString.length))
        for match in matches {
            guard match.numberOfRanges == 4 else { continue }
            let key = nsString.substring(with: match.range(at: 1))
            let doubleQuotedRange = match.range(at: 2)
            let singleQuotedRange = match.range(at: 3)
            if doubleQuotedRange.location != NSNotFound {
                result[key] = nsString.substring(with: doubleQuotedRange)
            } else if singleQuotedRange.location != NSNotFound {
                result[key] = nsString.substring(with: singleQuotedRange)
            }
        }
        return result
    }

    private static func decodeEntities(_ text: String) -> String {
        guard text.contains("&"),
              let regex = try? NSRegularExpression(
                pattern: #"&(#[xX][0-9a-fA-F]+|#[0-9]+|[A-Za-z][A-Za-z0-9]*);"#
              ) else {
            return text
        }

        let nsText = text as NSString
        var result = ""
        var lastEnd = 0

        for match in regex.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
            result += nsText.substring(with: NSRange(location: lastEnd, length: match.range.location - lastEnd))

            let body = nsText.substring(with: match.range(at: 1))
            if let decoded = decodeEntityBody(body) {
                result += decoded
            } else {
                result += nsText.substring(with: match.range)
            }

            lastEnd = match.range.location + match.range.length
        }

        result += nsText.substring(from: lastEnd)
        return result
    }

    private static func decodeEntityBody(_ body: String) -> String? {
        if body.hasPrefix("#") {
            let digits = body.dropFirst()
            let value: UInt32?
            if digits.hasPrefix("x") || digits.hasPrefix("X") {
                value = UInt32(digits.dropFirst(), radix: 16)
            } else {
                value = UInt32(digits, radix: 10)
            }
            guard let value, value != 0, let scalar = Unicode.Scalar(value) else { return nil }
            return String(Character(scalar))
        }
        return namedEntities[body]
    }

    private static func stripHTML(_ html: String) -> String {
        var text = html

        let removalPatterns = [
            #"(?s)<!--.*?-->"#,
            #"(?is)<(?:script|style|title)\b[^>]*/>"#,
            #"(?is)<head\b[^>]*>.*?</head\s*>"#,
            #"(?is)<title\b[^>]*>.*?</title\s*>"#,
            #"(?is)<style\b[^>]*>.*?</style\s*>"#,
            #"(?is)<script\b[^>]*>.*?</script\s*>"#
        ]
        for pattern in removalPatterns {
            text = text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }

        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)

        text = text.replacingOccurrences(of: #"(?i)<(?:br|hr)\s*/?>"#, with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(
            of: #"(?i)</(?:td|th|dt|dd)\s*>"#,
            with: " ",
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: #"(?i)<(?:p|div|h[1-6]|li|blockquote|section|article|tr|pre|figcaption|address|header|footer)\b[^>]*>"#,
            with: "\n\n",
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: #"(?i)</(?:p|div|h[1-6]|li|blockquote|section|article|tr|pre|figcaption|address|header|footer)\s*>"#,
            with: "\n\n",
            options: .regularExpression
        )

        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        text = decodeEntities(text)

        text = text.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"[ \t]*\n[ \t]*"#, with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)

        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum TextDecoding {
    static func decodeTextFile(_ data: Data) -> String {
        let bytes = [UInt8](data.prefix(4))

        if bytes.starts(with: [0xEF, 0xBB, 0xBF]),
           let string = String(data: data.dropFirst(3), encoding: .utf8) {
            return string
        }

        if bytes.starts(with: [0xFF, 0xFE, 0x00, 0x00]),
           let string = String(data: data.dropFirst(4), encoding: .utf32LittleEndian) {
            return string
        }

        if bytes.starts(with: [0x00, 0x00, 0xFE, 0xFF]),
           let string = String(data: data.dropFirst(4), encoding: .utf32BigEndian) {
            return string
        }

        if bytes.starts(with: [0xFF, 0xFE]),
           let string = String(data: data.dropFirst(2), encoding: .utf16LittleEndian) {
            return string
        }

        if bytes.starts(with: [0xFE, 0xFF]),
           let string = String(data: data.dropFirst(2), encoding: .utf16BigEndian) {
            return string
        }

        if let string = String(data: data, encoding: .utf8) {
            return string
        }

        if data.count >= 2 && data.count % 2 == 0 {
            let zeroCount = data.reduce(0) { $0 + ($1 == 0 ? 1 : 0) }
            if zeroCount > data.count / 4 {
                if let string = String(data: data, encoding: .utf16LittleEndian) {
                    return string
                }
                if let string = String(data: data, encoding: .utf16BigEndian) {
                    return string
                }
            }
        }

        let encodings: [String.Encoding] = [.windowsCP1251, .isoLatin1]
        for encoding in encodings {
            if let string = String(data: data, encoding: encoding) {
                return string
            }
        }
        return String(decoding: data, as: UTF8.self)
    }
}

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var books: [Book]

    var startupMessage: String? = nil

    @State private var currentBook: Book?
    @State private var errorMessage: String?
    @State private var didShowStartupMessage = false
    @State private var isProcessingImport = false
    @State private var isImporterPresented = false
    @State private var sortOrder: LibrarySortOrder = .recentlyAdded
    @State private var renamingBook: Book?
    @State private var renameText: String = ""
    @State private var lastMarkedBookID: PersistentIdentifier?
    @State private var importTask: Task<Void, Never>?

    private var sortedBooks: [Book] {
        switch sortOrder {
        case .title:
            return books.sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
        case .author:
            return books.sorted { lhs, rhs in
                let lhsAuthor = lhs.author?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                let rhsAuthor = rhs.author?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                switch (lhsAuthor, rhsAuthor) {
                case (nil, nil):
                    return lhs.title.localizedCompare(rhs.title) == .orderedAscending
                case (nil, _):
                    return false
                case (_, nil):
                    return true
                case let (l?, r?):
                    let cmp = l.localizedCompare(r)
                    if cmp == .orderedSame {
                        return lhs.title.localizedCompare(rhs.title) == .orderedAscending
                    }
                    return cmp == .orderedAscending
                }
            }
        case .recentlyAdded:
            return books.sorted { $0.importedAt > $1.importedAt }
        case .recentlyOpened:
            return books
                .map { ($0, $0.lastOpenedDate ?? .distantPast) }
                .sorted { $0.1 > $1.1 }
                .map { $0.0 }
        }
    }

    private var isErrorPresented: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )
    }
    
    private var sidebarSelection: Binding<Book?> {
        Binding(
            get: { currentBook },
            set: { newValue in
                if let newValue, newValue.isDeleted {
                    currentBook = nil
                } else {
                    currentBook = newValue
                }
            }
        )
    }

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detail
                .alert("Ошибка", isPresented: isErrorPresented, presenting: errorMessage) { _ in
                    Button("OK", role: .cancel) {}
                } message: { message in
                    Text(message)
                }
        }
        .fileImporter(
            isPresented: $isImporterPresented,
            allowedContentTypes: [
                .plainText,
                .pdf,
                UTType(filenameExtension: "md") ?? .plainText,
                UTType(filenameExtension: "epub") ?? .data
            ],
            allowsMultipleSelection: false
        ) { result in
            handleImportResult(result)
        }
        .alert("Переименовать книгу", isPresented: Binding(
            get: { renamingBook != nil },
            set: { if !$0 { renamingBook = nil } }
        )) {
            TextField("Название", text: $renameText)
            Button("Сохранить") {
                if let book = renamingBook {
                    renameBook(book, to: renameText)
                }
                renamingBook = nil
            }
            .disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Отмена", role: .cancel) { renamingBook = nil }
        }
        .overlay {
            if isProcessingImport {
                ProcessingOverlay()
            }
        }
        .onAppear {
            showStartupMessageIfNeeded()
            if let book = currentBook, book.isDeleted {
                currentBook = nil
                lastMarkedBookID = nil
            } else if let book = currentBook {
                markBookOpened(book)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openBookRequested)) { _ in
            guard !isProcessingImport else { return }
            isImporterPresented = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .closeBookRequested)) { _ in
            currentBook = nil
        }
        .onChange(of: currentBook?.persistentModelID) { _, _ in
            if let book = currentBook {
                markBookOpened(book)
            }
        }
        .onChange(of: books.map(\.persistentModelID)) { _, newIDs in
            guard let book = currentBook else { return }
            if !newIDs.contains(book.persistentModelID) {
                currentBook = nil
                lastMarkedBookID = nil
            }
        }
        .onDisappear {
            importTask?.cancel()
        }
    }

    @ViewBuilder
    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Сортировка", selection: $sortOrder) {
                    ForEach(LibrarySortOrder.allCases) { order in
                        Text(order.displayName).tag(order)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)

                Spacer()

                ToolbarIconButton(systemImage: "plus") {
                    guard !isProcessingImport else { return }
                    isImporterPresented = true
                }
            }
            .padding(8)

            Divider()

            List(selection: sidebarSelection) {
                LibrarySectionView(
                    books: sortedBooks,
                    currentBook: $currentBook,
                    onRename: { book in
                        renamingBook = book
                        renameText = book.title
                    },
                    onDelete: deleteBook
                )

                if let currentBook {
                    BookmarksSectionView(
                        book: currentBook,
                        onSelect: { bookmark in
                            openBookmark(bookmark, in: currentBook)
                        },
                        onDelete: deleteBookmark
                    )
                }
            }
            .listStyle(.sidebar)
        }
        .frame(minWidth: 220)
    }

    @ViewBuilder
    private var detail: some View {
        if let currentBook {
            ReaderView(book: currentBook, onClose: {
                self.currentBook = nil
            })
            .id(currentBook.persistentModelID)
            .transition(.opacity)
        } else if books.isEmpty {
            EmptyLibraryView {
                guard !isProcessingImport else { return }
                isImporterPresented = true
            }
        } else {
            LibraryGridView(
                books: sortedBooks,
                currentBook: $currentBook,
                onRename: { book in
                    renamingBook = book
                    renameText = book.title
                },
                onDelete: deleteBook
            )
        }
    }

    private func showStartupMessageIfNeeded() {
        guard !didShowStartupMessage else { return }
        didShowStartupMessage = true
        if let startupMessage {
            errorMessage = startupMessage
        }
    }

    private func handleImportResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            if isProcessingImport {
                errorMessage = "Дождитесь завершения текущего импорта"
                return
            }
            importFile(at: url)
        case .failure(let error):
            errorMessage = "Не удалось выбрать файл: \(error.localizedDescription)"
        }
    }

    private func importFile(at url: URL) {
        let ext = url.pathExtension.lowercased()

        switch ext {
        case "pdf":
            importPDF(at: url)
        case "epub":
            importEPUB(at: url)
        default:
            importPlainText(at: url, isMarkdown: ext == "md")
        }
    }

    private func importPDF(at url: URL) {
        isProcessingImport = true
        let needsSecurityScope = url.startAccessingSecurityScopedResource()
        let context = modelContext
        importTask?.cancel()
        importTask = Task { @MainActor in
            defer {
                if needsSecurityScope { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    try Data(contentsOf: url)
                }.value
                let isValid = await Task.detached(priority: .userInitiated) {
                    PDFDocument(data: data) != nil
                }.value
                guard isValid else {
                    isProcessingImport = false
                    errorMessage = "Файл не является корректным PDF"
                    return
                }
                let title = url.deletingPathExtension().lastPathComponent
                let book = Book(title: title, format: .pdf, pdfData: data)
                context.insert(book)
                do {
                    try context.save()
                    isProcessingImport = false
                    currentBook = book
                } catch {
                    context.delete(book)
                    try? context.save()
                    isProcessingImport = false
                    errorMessage = "Не удалось сохранить PDF: \(error.localizedDescription)"
                }
            } catch {
                isProcessingImport = false
                errorMessage = "Не удалось импортировать PDF: \(error.localizedDescription)"
            }
        }
    }
    
    private func importPlainText(at url: URL, isMarkdown: Bool) {
        isProcessingImport = true
        let needsSecurityScope = url.startAccessingSecurityScopedResource()
        let context = modelContext
        importTask?.cancel()
        importTask = Task { @MainActor in
            defer {
                if needsSecurityScope { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    try Data(contentsOf: url)
                }.value
                guard !Task.isCancelled else {
                    isProcessingImport = false
                    return
                }
                let text = await Task.detached(priority: .userInitiated) {
                    TextDecoding.decodeTextFile(data)
                }.value
                guard !Task.isCancelled else {
                    isProcessingImport = false
                    return
                }
                let title = url.deletingPathExtension().lastPathComponent
                let book = Book(title: title, format: isMarkdown ? .md : .txt, content: text)
                context.insert(book)
                do {
                    try context.save()
                    isProcessingImport = false
                    currentBook = book
                } catch {
                    context.delete(book)
                    try? context.save()
                    isProcessingImport = false
                    errorMessage = "Не удалось сохранить файл: \(error.localizedDescription)"
                }
            } catch {
                isProcessingImport = false
                errorMessage = "Не удалось импортировать файл: \(error.localizedDescription)"
            }
        }
    }

    private func importEPUB(at url: URL) {
        isProcessingImport = true
        let needsSecurityScope = url.startAccessingSecurityScopedResource()
        let context = modelContext
        Task { @MainActor in
            defer {
                if needsSecurityScope { url.stopAccessingSecurityScopedResource() }
                isProcessingImport = false
            }
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    try Data(contentsOf: url)
                }.value
                let parsed = await Task.detached(priority: .userInitiated) {
                    EPUBParser.parse(data: data)
                }.value
                guard let parsed else {
                    errorMessage = "Не удалось разобрать EPUB-файл"
                    return
                }
                let title = parsed.title ?? url.deletingPathExtension().lastPathComponent
                let book = Book(title: title, author: parsed.author, format: .epub, content: parsed.content)
                context.insert(book)
                do {
                    try context.save()
                    currentBook = book
                } catch {
                    errorMessage = "Не удалось сохранить EPUB: \(error.localizedDescription)"
                }
            } catch {
                errorMessage = "Не удалось импортировать EPUB: \(error.localizedDescription)"
            }
        }
    }

    private func openBookmark(_ bookmark: Bookmark, in book: Book) {
        guard !book.isDeleted else { return }
        let progress = min(max(bookmark.progress, 0), 1)
        book.lastProgress = progress
        do {
            try modelContext.save()
        } catch {
            errorMessage = "Не удалось сохранить прогресс: \(error.localizedDescription)"
            return
        }
        if currentBook?.persistentModelID == book.persistentModelID {
            NotificationCenter.default.post(
                name: .jumpToProgressRequested,
                object: nil,
                userInfo: ["progress": progress]
            )
        } else {
            currentBook = book
        }
    }

    private func deleteBookmark(_ bookmark: Bookmark) {
        guard !bookmark.isDeleted else { return }
        modelContext.delete(bookmark)
        do {
            try modelContext.save()
        } catch {
            errorMessage = "Не удалось удалить закладку: \(error.localizedDescription)"
        }
    }

    private func deleteBook(_ book: Book) {
        guard !book.isDeleted else { return }
        for bookmark in book.bookmarks {
            modelContext.delete(bookmark)
        }
        if let session = book.readingSession {
            modelContext.delete(session)
        }
        modelContext.delete(book)
        do {
            try modelContext.save()
            if currentBook?.persistentModelID == book.persistentModelID {
                currentBook = nil
                lastMarkedBookID = nil
            }
            if renamingBook?.persistentModelID == book.persistentModelID {
                renamingBook = nil
                renameText = ""
            }
        } catch {
            errorMessage = "Не удалось удалить книгу: \(error.localizedDescription)"
        }
    }

    @discardableResult
    private func renameBook(_ book: Book, to newTitle: String) -> Bool {
        guard !book.isDeleted else { return false }
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        book.title = trimmed
        do {
            try modelContext.save()
            return true
        } catch {
            errorMessage = "Не удалось переименовать книгу: \(error.localizedDescription)"
            return false
        }
    }

    private func markBookOpened(_ book: Book) {
        guard !book.isDeleted else { return }
        if lastMarkedBookID == book.persistentModelID,
           let session = book.readingSession,
           Date().timeIntervalSince(session.lastOpened) < 5 {
            return
        }
        lastMarkedBookID = book.persistentModelID

        if let session = book.readingSession {
            if session.book?.persistentModelID != book.persistentModelID {
                session.book = book
            }
            session.lastOpened = .now
            session.openCount += 1
        } else {
            let session = ReadingSession(lastOpened: .now, openCount: 1)
            session.book = book
            book.readingSession = session
            modelContext.insert(session)
        }
        do {
            try modelContext.save()
        } catch {
            errorMessage = "Не удалось обновить историю чтения: \(error.localizedDescription)"
        }
    }

    private func saveContext() {
        do {
            try modelContext.save()
        } catch {
            errorMessage = "Не удалось сохранить изменения: \(error.localizedDescription)"
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}

struct BookCoverView: View {
    let book: Book

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 8)
                .fill(generatedColor(from: book.coverSeed))

            VStack(alignment: .leading, spacing: 4) {
                Spacer()
                Image(systemName: book.format.systemImage)
                    .font(.title2)
                    .foregroundStyle(.white.opacity(0.9))
                Text(book.title)
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(.white)
                    .lineLimit(2)
            }
            .padding(10)
        }
        .aspectRatio(2 / 3, contentMode: .fit)
    }

    private func generatedColor(from seed: String) -> Color {
        var hash: UInt64 = 1469598103934665603
        for byte in seed.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        let goldenAngle = 0.618033988749895
        let baseHue = (Double(hash % 10_000) / 10_000.0 * goldenAngle).truncatingRemainder(dividingBy: 1.0)
        let saturation = 0.45 + Double((hash >> 8) % 20) / 100.0
        let brightness = 0.55 + Double((hash >> 16) % 20) / 100.0
        return Color(hue: baseHue, saturation: saturation, brightness: brightness)
    }
}

struct LibraryBookCell: View {
    let book: Book
    let isSelected: Bool
    var onRename: () -> Void
    var onDelete: () -> Void

    var body: some View {
        VStack {
            BookCoverView(book: book)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(isSelected ? Color.accentColor : .clear, lineWidth: 3)
                )

            Text(book.title)
                .font(.callout)
                .lineLimit(1)
        }
        .contextMenu {
            Button("Переименовать", action: onRename)
            Button("Удалить", role: .destructive, action: onDelete)
        }
    }
}

struct LibraryGridView: View {
    let books: [Book]
    @Binding var currentBook: Book?
    var onRename: (Book) -> Void
    var onDelete: (Book) -> Void

    private let columns = [GridItem(.adaptive(minimum: 140, maximum: 180), spacing: 20)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 24) {
                ForEach(books) { book in
                    LibraryBookCell(
                        book: book,
                        isSelected: currentBook?.persistentModelID == book.persistentModelID,
                        onRename: { onRename(book) },
                        onDelete: { onDelete(book) }
                    )
                    .onTapGesture {
                        currentBook = book
                    }
                }
            }
            .padding(24)
        }
    }
}

struct LibrarySectionView: View {
    let books: [Book]
    @Binding var currentBook: Book?
    var onRename: (Book) -> Void
    var onDelete: (Book) -> Void

    var body: some View {
        Section("Библиотека") {
            ForEach(books) { book in
                SidebarRow(book: book, isSelected: currentBook?.persistentModelID == book.persistentModelID)
                    .tag(Optional(book))
                    .contextMenu {
                        Button("Переименовать") { onRename(book) }
                        Button("Удалить", role: .destructive) { onDelete(book) }
                    }
            }
        }
    }
}

struct SidebarRow: View {
    let book: Book
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: book.format.systemImage)
                .foregroundStyle(.secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(book.title)
                    .lineLimit(1)
                if let author = book.author, !author.isEmpty {
                    Text(author)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            if book.lastProgress > 0 {
                Text("\(Int((book.lastProgress * 100).rounded()))%")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

struct BookmarksSectionView: View {
    let book: Book
    var onSelect: (Bookmark) -> Void
    var onDelete: (Bookmark) -> Void

    var body: some View {
        let activeBookmarks = book.bookmarks
            .filter { !$0.isDeleted }
            .sorted(by: { $0.createdAt < $1.createdAt })
        if !activeBookmarks.isEmpty {
            Section("Закладки — \(book.title)") {
                ForEach(activeBookmarks) { bookmark in
                    BookmarkRow(bookmark: bookmark)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            onSelect(bookmark)
                        }
                        .contextMenu {
                            Button("Удалить", role: .destructive) {
                                onDelete(bookmark)
                            }
                        }
                }
            }
        }
    }
}

struct BookmarkRow: View {
    let bookmark: Bookmark

    var body: some View {
        HStack {
            Image(systemName: "bookmark.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(bookmark.label)
                    .lineLimit(1)
                Text("\(Int((bookmark.progress * 100).rounded()))%")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }
}

struct EmptyLibraryView: View {
    var onImport: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "books.vertical")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Text("Библиотека пуста")
                .font(.title2)
                .fontWeight(.semibold)
            Text("Импортируйте книгу в формате TXT, Markdown, PDF или EPUB")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button("Импортировать книгу", action: onImport)
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: 400)
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ToolbarIconButton: View {
    let systemImage: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
        }
        .buttonStyle(.plain)
    }
}

struct ProcessingOverlay: View {
    var body: some View {
        ZStack {
            Color.black.opacity(0.3).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                Text("Импорт книги…")
                    .foregroundStyle(.white)
            }
            .padding(24)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

struct ReaderToolbarContent: View {
    @Bindable var book: Book
    @Binding var theme: ReadingTheme
    @Binding var font: ReadingFont
    @Binding var fontSize: CGFloat
    @Binding var isSearchActive: Bool
    @Binding var searchText: String
    let matchCount: Int
    @Binding var currentMatchIndex: Int
    let searchFocusTrigger: Int
    let isBookmarkDisabled: Bool
    var onClose: () -> Void
    var onAddBookmark: () -> Void

    @FocusState private var isSearchFieldFocused: Bool

    private var isSearchAvailable: Bool {
        book.format != .pdf
    }

    var body: some View {
        HStack(spacing: 12) {
            ToolbarIconButton(systemImage: "chevron.left", action: onClose)

            Text(book.title)
                .font(.headline)
                .lineLimit(1)

            Spacer()

            if isSearchActive && isSearchAvailable {
                HStack {
                    TextField("Поиск по тексту", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 200)
                        .focused($isSearchFieldFocused)
                        .onExitCommand {
                            isSearchActive = false
                            searchText = ""
                        }

                    if matchCount > 0 {
                        let displayIndex = min(currentMatchIndex + 1, matchCount)
                        Text("\(displayIndex)/\(matchCount)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        guard matchCount > 0 else { return }
                        currentMatchIndex = (currentMatchIndex + matchCount - 1) % matchCount
                    } label: {
                        Image(systemName: "chevron.up")
                    }
                    .buttonStyle(.plain)
                    .disabled(matchCount == 0)

                    Button {
                        guard matchCount > 0 else { return }
                        currentMatchIndex = (currentMatchIndex + 1) % matchCount
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .buttonStyle(.plain)
                    .disabled(matchCount == 0)
                }
            }

            if isSearchAvailable {
                ToolbarIconButton(systemImage: isSearchActive ? "xmark.circle" : "magnifyingglass") {
                    isSearchActive.toggle()
                    if !isSearchActive { searchText = "" }
                }
            }

            ToolbarIconButton(systemImage: "bookmark") {
                onAddBookmark()
            }
            .disabled(isBookmarkDisabled)

            Menu {
                Picker("Тема", selection: $theme) {
                    ForEach(ReadingTheme.allCases) { theme in
                        Text(theme.displayName).tag(theme)
                    }
                }
                Picker("Шрифт", selection: $font) {
                    ForEach(ReadingFont.allCases) { font in
                        Text(font.displayName).tag(font)
                    }
                }
                Stepper("Размер шрифта: \(Int(fontSize))", value: $fontSize, in: 12...28)
            } label: {
                Image(systemName: "textformat.size")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .onChange(of: isSearchActive) { _, newValue in
            if !newValue {
                isSearchFieldFocused = false
            }
        }
        .onChange(of: searchFocusTrigger) { _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                isSearchFieldFocused = true
            }
        }
    }
}

struct ReaderView: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable var book: Book
    var onClose: () -> Void
    
    @AppStorage("readingTheme") private var themeRawValue: String = ReadingTheme.light.rawValue
    @AppStorage("readingFont") private var fontRawValue: String = ReadingFont.serif.rawValue
    @AppStorage("readingFontSize") private var storedFontSize: Double = 17
    
    @State private var paragraphs: [String] = []
    @State private var totalContentLength: Int = 0
    @State private var searchText: String = ""
    @State private var searchMatches: [SearchMatch] = []
    @State private var matchesByParagraph: [Int: [Int]] = [:]
    @State private var currentMatchIndex: Int = 0
    @State private var isSearchActive = false
    @State private var searchFocusTrigger: Int = 0
    @State private var isAddingBookmark = false
    @State private var newBookmarkLabel = ""
    @State private var pdfDocument: PDFDocument?
    @State private var pdfProgress: Double = 0
    @State private var pdfPageIndex: Int = 0
    @State private var isLoadingContent = true
    @State private var isRestoringTextPosition = false
    @State private var progressSaveTask: Task<Void, Never>?
    @State private var searchTask: Task<Void, Never>?
    @State private var scrollProxy: ScrollViewProxy?
    @State private var viewportHeight: CGFloat = 0
    @State private var liveTextProgress: Double = 0
    @State private var lastStableContentHeight: CGFloat = 0
    @State private var restoreResetTask: Task<Void, Never>?
    @State private var lastSavedAt: Date = .distantPast
    @FocusState private var isBookmarkFieldFocused: Bool
    
    private struct ReaderTaskID: Equatable {
        let bookID: PersistentIdentifier
    }
    
    private struct SearchMatch {
        let paragraphIndex: Int
        let range: Range<String.Index>
    }
    
    private var currentTheme: ReadingTheme {
        ReadingTheme(rawValue: themeRawValue) ?? .light
    }
    
    private var currentFont: ReadingFont {
        ReadingFont(rawValue: fontRawValue) ?? .serif
    }
    
    private var fontSize: CGFloat {
        CGFloat(storedFontSize)
    }
    
    private var themeBinding: Binding<ReadingTheme> {
        Binding(
            get: { currentTheme },
            set: { themeRawValue = $0.rawValue }
        )
    }
    
    private var fontBinding: Binding<ReadingFont> {
        Binding(
            get: { currentFont },
            set: { fontRawValue = $0.rawValue }
        )
    }
    
    private var fontSizeBinding: Binding<CGFloat> {
        Binding(
            get: { CGFloat(storedFontSize) },
            set: { storedFontSize = Double($0) }
        )
    }
    
    var body: some View {
        VStack(spacing: 0) {
            ReaderToolbarContent(
                book: book,
                theme: themeBinding,
                font: fontBinding,
                fontSize: fontSizeBinding,
                isSearchActive: $isSearchActive,
                searchText: $searchText,
                matchCount: searchMatches.count,
                currentMatchIndex: $currentMatchIndex,
                searchFocusTrigger: searchFocusTrigger,
                isBookmarkDisabled: isLoadingContent || (book.format == .pdf && pdfDocument == nil),
                onClose: onClose,
                onAddBookmark: { isAddingBookmark = true }
            )
            
            Divider()
            
            content
        }
        .background(currentTheme.backgroundColor)
        .task(id: ReaderTaskID(bookID: book.persistentModelID)) {
            await loadContent()
        }
        .onChange(of: searchText) { _, _ in
            scheduleSearchRecompute()
        }
        .onChange(of: currentMatchIndex) { _, _ in
            scrollToCurrentMatch()
        }
        .onChange(of: pdfPageIndex) { _, newValue in
            guard book.format == .pdf else { return }
            book.lastPageIndex = newValue
        }
        .onReceive(NotificationCenter.default.publisher(for: .focusSearchRequested)) { _ in
            guard book.format != .pdf, !isLoadingContent else { return }
            isSearchActive = true
            searchFocusTrigger += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: .addBookmarkRequested)) { _ in
            guard !isLoadingContent else { return }
            isAddingBookmark = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .nextMatchRequested)) { _ in
            guard isSearchActive, !searchMatches.isEmpty else { return }
            currentMatchIndex = (currentMatchIndex + 1) % searchMatches.count
        }
        .onReceive(NotificationCenter.default.publisher(for: .previousMatchRequested)) { _ in
            guard isSearchActive, !searchMatches.isEmpty else { return }
            currentMatchIndex = (currentMatchIndex + searchMatches.count - 1) % searchMatches.count
        }
        .onReceive(NotificationCenter.default.publisher(for: .increaseFontSizeRequested)) { _ in
            storedFontSize = min(storedFontSize + 1, 28)
        }
        .onReceive(NotificationCenter.default.publisher(for: .decreaseFontSizeRequested)) { _ in
            storedFontSize = max(storedFontSize - 1, 12)
        }
        .onReceive(NotificationCenter.default.publisher(for: .jumpToProgressRequested)) { notification in
            guard !book.isDeleted else { return }
            guard let rawProgress = notification.userInfo?["progress"] as? Double else { return }
            let progress = min(max(rawProgress, 0), 1)
            progressSaveTask?.cancel()
            book.lastProgress = progress
            liveTextProgress = progress
            if book.format == .pdf {
                pdfProgress = progress
                return
            }
            guard !paragraphs.isEmpty else { return }
            restoreResetTask?.cancel()
            isRestoringTextPosition = true
            let index = min(max(Int(Double(paragraphs.count) * progress), 0), paragraphs.count - 1)
            
            func attemptScroll(remainingAttempts: Int) {
                guard remainingAttempts > 0, !Task.isCancelled else { return }
                scrollProxy?.scrollTo(index, anchor: .top)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    attemptScroll(remainingAttempts: remainingAttempts - 1)
                }
            }
            
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                attemptScroll(remainingAttempts: 3)
            }
            
            restoreResetTask = Task {
                try? await Task.sleep(nanoseconds: 600_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    isRestoringTextPosition = false
                }
            }
        }
        .sheet(isPresented: $isAddingBookmark) {
            addBookmarkSheet
        }
        .onChange(of: isAddingBookmark) { _, newValue in
            if newValue {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    isBookmarkFieldFocused = true
                }
            } else {
                isBookmarkFieldFocused = false
                newBookmarkLabel = ""
            }
        }
        .onDisappear {
            searchTask?.cancel()
            progressSaveTask?.cancel()
            restoreResetTask?.cancel()
            if !book.isDeleted {
                if book.format == .pdf {
                    book.lastProgress = pdfProgress
                } else {
                    book.lastProgress = liveTextProgress
                }
                saveProgress()
            }
            Task { @MainActor in
                scrollProxy = nil
            }
        }
    }
    
    @ViewBuilder
    private var content: some View {
        switch book.format {
        case .pdf:
            if let pdfDocument {
                PDFKitView(document: pdfDocument, currentPageIndex: $pdfPageIndex, progress: $pdfProgress)
            } else if isLoadingContent {
                ProgressView("Загрузка PDF…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 36))
                        .foregroundStyle(.orange)
                    Text("Не удалось открыть PDF")
                        .font(.headline)
                    Text("Файл повреждён или имеет неподдерживаемый формат.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        default:
            if isLoadingContent {
                ProgressView("Загрузка книги…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                textReader
            }
        }
    }
    
    private var textReader: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(paragraphs.enumerated()), id: \.offset) { index, paragraph in
                        Group {
                            if isSearchActive, !searchText.isEmpty, let matchIndices = matchesByParagraph[index], !matchIndices.isEmpty {
                                Text(highlightedText(for: paragraph, paragraphIndex: index))
                            } else {
                                Text(paragraph)
                            }
                        }
                        .font(currentFont.font(size: fontSize))
                        .foregroundStyle(currentTheme.textColor)
                        .textSelection(.enabled)
                        .id(index)
                        .padding(.horizontal)
                    }
                }
                .padding(.vertical, 24)
                .background(
                    GeometryReader { geo in
                        let frame = geo.frame(in: .named("scroll"))
                        Color.clear
                            .onAppear {
                                updateProgress(minY: frame.minY, contentHeight: geo.size.height)
                            }
                            .onChange(of: frame.minY) { _, minY in
                                updateProgress(minY: minY, contentHeight: geo.size.height)
                            }
                            .onChange(of: geo.size.height) { _, newHeight in
                                updateProgress(minY: frame.minY, contentHeight: newHeight)
                            }
                    }
                )
            }
            .coordinateSpace(name: "scroll")
            .background(
                GeometryReader { outerGeo in
                    Color.clear
                        .onAppear { viewportHeight = outerGeo.size.height }
                        .onChange(of: outerGeo.size.height) { _, newValue in
                            viewportHeight = newValue
                        }
                }
            )
            .onAppear {
                scrollProxy = proxy
                restoreTextPosition(proxy: proxy)
            }
        }
    }
    
    private var addBookmarkSheet: some View {
        VStack(spacing: 16) {
            Text("Новая закладка")
                .font(.headline)
            TextField("Название закладки", text: $newBookmarkLabel)
                .textFieldStyle(.roundedBorder)
                .focused($isBookmarkFieldFocused)
            HStack {
                Button("Отмена", role: .cancel) {
                    isAddingBookmark = false
                    newBookmarkLabel = ""
                }
                Spacer()
                Button("Сохранить") {
                    addBookmark()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 320)
    }
    
    private func loadContent() async {
        isLoadingContent = true
        pdfDocument = nil
        searchTask?.cancel()
        searchMatches = []
        matchesByParagraph = [:]
        currentMatchIndex = 0
        let loadedBookID = book.persistentModelID
        switch book.format {
        case .pdf:
            let data = book.pdfData
            let document = await Task.detached(priority: .userInitiated) {
                data.flatMap { PDFDocument(data: $0) }
            }.value
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard book.persistentModelID == loadedBookID, !book.isDeleted else { return }
                self.pdfDocument = document
                self.pdfProgress = book.lastProgress
                self.pdfPageIndex = book.lastPageIndex
                self.lastSavedAt = Date()
                self.isLoadingContent = false
            }
        default:
            let content = book.content
            let computedParagraphs = await Task.detached(priority: .userInitiated) {
                Self.splitParagraphs(from: content)
            }.value
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard book.persistentModelID == loadedBookID, !book.isDeleted else { return }
                self.paragraphs = computedParagraphs
                self.totalContentLength = content.count
                self.liveTextProgress = book.lastProgress
                self.isRestoringTextPosition = false
                self.lastSavedAt = Date()
                self.isLoadingContent = false
                if !self.searchText.isEmpty {
                    self.scheduleSearchRecompute(immediate: true)
                }
            }
        }
    }
    
    private static func splitParagraphs(from rawContent: String) -> [String] {
        let normalized = rawContent
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        
        let doubleNewlineChunks = normalized
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        
        if doubleNewlineChunks.count <= 1, normalized.contains("\n") {
            let singleLineChunks = normalized
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if singleLineChunks.count > 1 {
                return singleLineChunks
            }
        }
        
        var result: [String] = []
        result.reserveCapacity(doubleNewlineChunks.count)
        for chunk in doubleNewlineChunks {
            if chunk.count > 4000, chunk.contains("\n") {
                let subChunks = chunk
                    .components(separatedBy: "\n")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                result.append(contentsOf: subChunks)
            } else {
                result.append(chunk)
            }
        }
        return result
    }
    
    private func updateProgress(minY: CGFloat, contentHeight: CGFloat) {
        guard !isRestoringTextPosition, !paragraphs.isEmpty else { return }
        guard viewportHeight > 0, contentHeight > 0 else { return }
        
        if abs(contentHeight - lastStableContentHeight) > 1 {
            lastStableContentHeight = contentHeight
            return
        }
        
        let scrollableHeight = contentHeight - viewportHeight
        if scrollableHeight <= 1 {
            if paragraphs.count <= 3, liveTextProgress < 1 {
                liveTextProgress = 1
                scheduleProgressSave()
            }
            return
        }
        let scrolled = min(max(-minY, 0), scrollableHeight)
        let progress = min(max(Double(scrolled / scrollableHeight), 0), 1)
        liveTextProgress = progress
        scheduleProgressSave()
    }
    
    private func scheduleProgressSave() {
        let now = Date()
        if now.timeIntervalSince(lastSavedAt) > 5 {
            lastSavedAt = now
            if !book.isDeleted {
                if book.format == .pdf {
                    book.lastProgress = pdfProgress
                } else {
                    book.lastProgress = liveTextProgress
                }
                saveProgress()
            }
        }
        progressSaveTask?.cancel()
        progressSaveTask = Task {
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard !book.isDeleted else { return }
                lastSavedAt = Date()
                if book.format == .pdf {
                    book.lastProgress = pdfProgress
                } else {
                    book.lastProgress = liveTextProgress
                }
                saveProgress()
            }
        }
    }
    
    private func restoreTextPosition(proxy: ScrollViewProxy) {
        guard book.lastProgress > 0, !paragraphs.isEmpty else {
            isRestoringTextPosition = false
            return
        }
        restoreResetTask?.cancel()
        isRestoringTextPosition = true
        liveTextProgress = book.lastProgress
        let index = min(Int(Double(paragraphs.count) * book.lastProgress), paragraphs.count - 1)
        let attempts = index > paragraphs.count / 2 ? 6 : 3
        
        func attemptScroll(remainingAttempts: Int) {
            guard remainingAttempts > 0, isRestoringTextPosition else { return }
            scrollProxy?.scrollTo(index, anchor: .top)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                attemptScroll(remainingAttempts: remainingAttempts - 1)
            }
        }
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            attemptScroll(remainingAttempts: attempts)
        }
        
        restoreResetTask = Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                isRestoringTextPosition = false
            }
        }
    }
    
    private func saveProgress() {
        let context = modelContext
        let progress = book.lastProgress
        let pageIndex = book.lastPageIndex
        let bookID = book.persistentModelID
        Task.detached(priority: .utility) {
            let backgroundContext = ModelContext(context.container)
            guard let book = backgroundContext.model(for: bookID) as? Book else { return }
            book.lastProgress = progress
            book.lastPageIndex = pageIndex
            do {
                try backgroundContext.save()
            } catch {
                print("Не удалось сохранить прогресс чтения: \(error.localizedDescription)")
            }
        }
    }
    
    private func scheduleSearchRecompute(immediate: Bool = false) {
        searchTask?.cancel()
        let query = searchText
        let currentParagraphs = paragraphs
        let isPDF = book.format == .pdf
        
        guard !query.isEmpty, !isPDF else {
            searchMatches = []
            matchesByParagraph = [:]
            currentMatchIndex = 0
            return
        }
        
        searchTask = Task(priority: .userInitiated) {
            if !immediate {
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard !Task.isCancelled else { return }
            }
            var matches: [SearchMatch] = []
            var grouped: [Int: [Int]] = [:]
            for (index, paragraph) in currentParagraphs.enumerated() {
                if Task.isCancelled { return }
                var searchStart = paragraph.startIndex
                while searchStart < paragraph.endIndex {
                    if Task.isCancelled { return }
                    guard let range = paragraph.range(of: query, options: .caseInsensitive, range: searchStart..<paragraph.endIndex) else { break }
                    if range.isEmpty || range.lowerBound == range.upperBound {
                        searchStart = paragraph.index(after: range.upperBound)
                        continue
                    }
                    if range.lowerBound < searchStart {
                        searchStart = paragraph.index(after: searchStart)
                        continue
                    }
                    let matchIdx = matches.count
                    matches.append(SearchMatch(paragraphIndex: index, range: range))
                    grouped[index, default: []].append(matchIdx)
                    searchStart = range.upperBound
                }
            }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard self.searchText == query else { return }
                self.searchMatches = matches
                self.matchesByParagraph = grouped
                self.currentMatchIndex = 0
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    if self.scrollProxy != nil {
                        self.scrollToCurrentMatch()
                    } else {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            self.scrollToCurrentMatch()
                        }
                    }
                }
            }
        }
    }
    
    private func scrollToCurrentMatch() {
        guard searchMatches.indices.contains(currentMatchIndex) else { return }
        let paragraphIndex = searchMatches[currentMatchIndex].paragraphIndex
        withAnimation {
            scrollProxy?.scrollTo(paragraphIndex, anchor: .top)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            withAnimation {
                self.scrollProxy?.scrollTo(paragraphIndex, anchor: .center)
            }
        }
    }
    
    private func highlightedText(for paragraph: String, paragraphIndex: Int) -> AttributedString {
        guard isSearchActive,
              !searchText.isEmpty,
              let matchIndices = matchesByParagraph[paragraphIndex],
              !matchIndices.isEmpty else {
            return AttributedString(paragraph)
        }
        
        var attributed = AttributedString(paragraph)
        for matchIdx in matchIndices {
            guard searchMatches.indices.contains(matchIdx) else { continue }
            let range = searchMatches[matchIdx].range
            if let attrRange = Range(range, in: attributed) {
                attributed[attrRange].backgroundColor = (matchIdx == currentMatchIndex) ? .orange : .yellow.opacity(0.5)
            }
        }
        
        return attributed
    }
    
    private func addBookmark() {
        guard !book.isDeleted else {
            isAddingBookmark = false
            newBookmarkLabel = ""
            return
        }
        let label = newBookmarkLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let progress: Double
        switch book.format {
        case .pdf:
            progress = pdfProgress
        default:
            progress = liveTextProgress
        }
        let tolerance = 0.001
        let isDuplicate = book.bookmarks.contains { abs($0.progress - progress) < tolerance }
        guard !isDuplicate else {
            isAddingBookmark = false
            newBookmarkLabel = ""
            return
        }
        let finalLabel = label.isEmpty ? "Закладка \(book.bookmarks.count + 1)" : label
        let bookmark = Bookmark(label: finalLabel, progress: progress, book: book)
        modelContext.insert(bookmark)
        do {
            try modelContext.save()
        } catch {
            print("Не удалось сохранить закладку: \(error.localizedDescription)")
        }
        isAddingBookmark = false
        newBookmarkLabel = ""
    }
}

struct PDFKitView: NSViewRepresentable {
    let document: PDFDocument
    @Binding var currentPageIndex: Int
    @Binding var progress: Double

    func makeNSView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.document = document

        context.coordinator.attachObservers(to: pdfView)

        if progress > 0 {
            context.coordinator.scheduleRestore(progress)
        }

        return pdfView
    }

    func updateNSView(_ pdfView: PDFView, context: Context) {
        context.coordinator.parent = self

        if pdfView.document !== document {
            pdfView.document = document
            context.coordinator.lastReportedProgress = -1
            context.coordinator.attachObservers(to: pdfView)
            if progress > 0 {
                context.coordinator.scheduleRestore(progress)
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class Coordinator: NSObject {
        var parent: PDFKitView
        weak var pdfView: PDFView?
        var lastReportedProgress: Double = -1

        private var pendingRestoreProgress: Double?
        private var isRestoreScheduled = false
        private var isRestoring = false
        private weak var observedClipView: NSClipView?

        init(_ parent: PDFKitView) {
            self.parent = parent
        }

        func attachObservers(to pdfView: PDFView) {
            self.pdfView = pdfView
            NotificationCenter.default.removeObserver(self)
            observedClipView = nil

            NotificationCenter.default.addObserver(
                self,
                selector: #selector(pageChanged),
                name: Notification.Name.PDFViewPageChanged,
                object: pdfView
            )

            pdfView.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(frameChanged),
                name: NSView.frameDidChangeNotification,
                object: pdfView
            )

            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleJumpRequest(_:)),
                name: .jumpToProgressRequested,
                object: nil
            )

            attachScrollObserver(to: pdfView)
        }

        private func attachScrollObserver(to pdfView: PDFView) {
            guard let clipView = pdfView.documentView?.enclosingScrollView?.contentView else {
                DispatchQueue.main.async { [weak self, weak pdfView] in
                    guard let self, let pdfView else { return }
                    self.attachScrollObserver(to: pdfView)
                }
                return
            }
            guard clipView !== observedClipView else { return }

            NotificationCenter.default.removeObserver(
                self,
                name: NSView.boundsDidChangeNotification,
                object: nil
            )

            observedClipView = clipView
            clipView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(scrollChanged),
                name: NSView.boundsDidChangeNotification,
                object: clipView
            )
        }

        func scheduleRestore(_ progress: Double) {
            pendingRestoreProgress = progress
            attemptPendingRestore()
        }

        private func attemptPendingRestore() {
            guard pendingRestoreProgress != nil, !isRestoreScheduled else { return }
            guard let pdfView = pdfView,
                  pdfView.bounds.width > 0,
                  pdfView.bounds.height > 0 else { return }

            isRestoreScheduled = true
            let expectedDocument = pdfView.document
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isRestoreScheduled = false

                guard let progress = self.pendingRestoreProgress,
                      let pdfView = self.pdfView,
                      pdfView.document === expectedDocument,
                      let document = pdfView.document else { return }

                self.pendingRestoreProgress = nil
                self.attachScrollObserver(to: pdfView)
                self.restoreProgress(progress, in: pdfView, document: document)
            }
        }

        @objc func frameChanged() {
            attemptPendingRestore()
        }

        @objc func pageChanged() {
            if pendingRestoreProgress != nil {
                pendingRestoreProgress = nil
            }
            updateProgress()
        }

        @objc func scrollChanged() {
            if pendingRestoreProgress != nil {
                pendingRestoreProgress = nil
            }
            updateProgress()
        }

        @objc func handleJumpRequest(_ notification: Notification) {
            guard let pdfView = pdfView,
                  let document = pdfView.document,
                  let progress = notification.userInfo?["progress"] as? Double else { return }
            pendingRestoreProgress = nil
            DispatchQueue.main.async { [weak self] in
                guard let self, let pdfView = self.pdfView, let document = pdfView.document else { return }
                self.restoreProgress(progress, in: pdfView, document: document)
            }
        }

        private func updateProgress() {
            guard !isRestoring,
                  pendingRestoreProgress == nil,
                  let pdfView = pdfView,
                  let document = pdfView.document,
                  document.pageCount > 0,
                  let currentPage = pdfView.currentPage,
                  currentPage.document === document else { return }

            let pageIndex = document.index(for: currentPage)
            guard pageIndex >= 0, pageIndex < document.pageCount else { return }
            let pageBounds = currentPage.bounds(for: pdfView.displayBox)
            let pageHeight = pageBounds.height

            var fractionWithinPage: Double = 0
            if pageHeight > 0 {
                let visibleTopInPage = pdfView.convert(
                    CGPoint(x: pdfView.bounds.minX, y: pdfView.bounds.maxY),
                    to: currentPage
                )
                let clampedTop = min(max(visibleTopInPage.y, pageBounds.minY), pageBounds.maxY)
                let distanceFromTop = pageBounds.maxY - clampedTop
                fractionWithinPage = min(max(Double(distanceFromTop / pageHeight), 0), 1)
            }

            var newProgress = min(max((Double(pageIndex) + fractionWithinPage) / Double(document.pageCount), 0), 1)

            let isLastPage = pageIndex == document.pageCount - 1
            if isLastPage, pageHeight > 0 {
                let visibleBottomInPage = pdfView.convert(
                    CGPoint(x: pdfView.bounds.maxX, y: pdfView.bounds.minY),
                    to: currentPage
                )
                let clampedBottom = min(max(visibleBottomInPage.y, pageBounds.minY), pageBounds.maxY)
                if clampedBottom <= pageBounds.minY + 1 {
                    newProgress = 1
                }
            }

            if abs(newProgress - lastReportedProgress) > 0.001 {
                lastReportedProgress = newProgress
                let parent = self.parent
                let capturedPageIndex = pageIndex
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.pdfView?.document === document else { return }
                    parent.currentPageIndex = capturedPageIndex
                    parent.progress = newProgress
                }
            }
        }

        func restoreProgress(_ progress: Double, in pdfView: PDFView, document: PDFDocument) {
            let pageCount = document.pageCount
            guard pageCount > 0 else { return }

            let rawPage = progress * Double(pageCount)
            let pageIndex = min(max(Int(rawPage), 0), pageCount - 1)
            let fractionWithinPage = rawPage - Double(pageIndex)

            guard let page = document.page(at: pageIndex) else { return }

            isRestoring = true

            let pageBounds = page.bounds(for: pdfView.displayBox)
            let y = pageBounds.maxY - CGFloat(fractionWithinPage) * pageBounds.height
            let point = CGPoint(x: pageBounds.minX, y: y)

            let destination = PDFDestination(page: page, at: point)
            pdfView.go(to: destination)

            lastReportedProgress = progress

            let parent = self.parent
            let expectedDocument = document
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                guard let self else { return }
                self.isRestoring = false
                guard self.pdfView?.document === expectedDocument else { return }
                if parent.progress != progress {
                    parent.progress = progress
                }
                if parent.currentPageIndex != pageIndex {
                    parent.currentPageIndex = pageIndex
                }
            }
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }
    }
}

#Preview {
    ContentView()
        .modelContainer(for: [Book.self, Bookmark.self, ReadingSession.self], inMemory: true)
}
