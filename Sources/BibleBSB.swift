import Foundation

enum BibleTranslation: String, CaseIterable, Codable {
    case net = "NET"
    case bsb = "BSB"

    var shortName: String { rawValue }

    var displayName: String {
        switch self {
        case .net: return "New English Translation"
        case .bsb: return "Berean Standard Bible"
        }
    }
}

/// Reads the bundled, offline Berean Standard Bible text (Resources/bsb.json).
final class BSBStore {
    static let shared = BSBStore()

    private struct Payload: Decodable {
        let books: [String: [String: [String: String]]]
    }

    private struct Ref {
        let book: String
        let chapter: String
        let verse: String
    }

    private let lock = NSLock()
    private var booksCache: [String: [String: [String: String]]]?
    private var allRefsCache: [Ref]?

    private init() {}

    func verses(for query: PassageQuery) throws -> [Verse] {
        let books = try loadBooks()

        switch query.kind {
        case .verseOfTheDay:
            return try verseOfTheDay(from: books)
        case .random:
            return try randomVerse(from: books)
        case .reference:
            guard let ref = query.reference else { throw BibleAPIError.empty }
            return try verses(for: ref, in: books)
        case .custom:
            var result: [Verse] = []
            let parts = query.raw
                .split(separator: ";")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            for part in parts {
                guard let ref = Reference.parse(part) else { continue }
                result.append(contentsOf: try verses(for: ref, in: books))
            }
            if result.isEmpty { throw BibleAPIError.empty }
            return result
        }
    }

    // MARK: - Loading

    private func loadBooks() throws -> [String: [String: [String: String]]] {
        lock.lock()
        defer { lock.unlock() }
        if let booksCache { return booksCache }
        guard let url = resourceURL() else { throw BibleAPIError.localMissing }
        let raw: Data
        do {
            raw = try Data(contentsOf: url)
        } catch {
            throw BibleAPIError.localMissing
        }
        do {
            let payload = try JSONDecoder().decode(Payload.self, from: raw)
            booksCache = payload.books
            return payload.books
        } catch {
            throw BibleAPIError.message("The local BSB text file couldn't be read.")
        }
    }

    private func resourceURL() -> URL? {
        if let url = Bundle.main.url(forResource: "bsb", withExtension: "json") {
            return url
        }
        let candidates = [
            Bundle.main.bundleURL.appendingPathComponent("Resources/bsb.json"),
            Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Resources/bsb.json"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/bsb.json")
        ]
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    // MARK: - Lookups

    private func verses(for ref: Reference, in books: [String: [String: [String: String]]]) throws -> [Verse] {
        guard let chapters = books[ref.book.name],
              let chapter = chapters[String(ref.chapter)] else {
            throw BibleAPIError.empty
        }

        let start = ref.verseStart ?? Int.min
        let end = ref.verseEnd ?? ref.verseStart ?? Int.max

        let numbers = chapter.keys
            .compactMap { Int($0) }
            .filter { $0 >= start && $0 <= end }
            .sorted()

        let result: [Verse] = numbers.compactMap { number in
            guard let text = chapter[String(number)], !text.isEmpty else { return nil }
            return Verse(bookname: ref.book.name,
                         chapter: String(ref.chapter),
                         verse: String(number),
                         text: text)
        }
        if result.isEmpty { throw BibleAPIError.empty }
        return result
    }

    private func verseOfTheDay(from books: [String: [String: [String: String]]]) throws -> [Verse] {
        let refs = try allRefs(from: books)
        guard !refs.isEmpty else { throw BibleAPIError.empty }
        let day = Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 1
        let ref = refs[(day - 1) % refs.count]
        guard let text = books[ref.book]?[ref.chapter]?[ref.verse], !text.isEmpty else {
            throw BibleAPIError.empty
        }
        return [Verse(bookname: ref.book, chapter: ref.chapter, verse: ref.verse, text: text)]
    }

    private func randomVerse(from books: [String: [String: [String: String]]]) throws -> [Verse] {
        let refs = try allRefs(from: books)
        guard let ref = refs.randomElement(),
              let text = books[ref.book]?[ref.chapter]?[ref.verse], !text.isEmpty else {
            throw BibleAPIError.empty
        }
        return [Verse(bookname: ref.book, chapter: ref.chapter, verse: ref.verse, text: text)]
    }

    private func allRefs(from books: [String: [String: [String: String]]]) throws -> [Ref] {
        lock.lock()
        if let allRefsCache {
            lock.unlock()
            return allRefsCache
        }
        lock.unlock()

        var refs: [Ref] = []
        for book in Bible.books {
            guard let chapters = books[book.name] else { continue }
            for chapterNumber in chapters.keys.compactMap({ Int($0) }).sorted() {
                guard let chapter = chapters[String(chapterNumber)] else { continue }
                for verseNumber in chapter.keys.compactMap({ Int($0) }).sorted() {
                    refs.append(Ref(book: book.name,
                                    chapter: String(chapterNumber),
                                    verse: String(verseNumber)))
                }
            }
        }

        lock.lock()
        allRefsCache = refs
        lock.unlock()
        return refs
    }
}
