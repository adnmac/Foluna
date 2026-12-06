import CryptoKit
import Foundation

/// Livre indexé. Les champs `title`, `authors`, `userTags` peuvent être modifiés dans l'app
/// sans jamais toucher au fichier source.
public struct Book: Codable, Identifiable, Hashable, Sendable {
    public var id: String { path }
    public var path: String
    public var format: BookFormat
    public var fingerprint: String
    public var fileSize: Int64
    public var modifiedAt: Date
    public var addedAt: Date

    public var title: String
    public var authors: [String]
    public var language: String?
    public var publisher: String?
    public var summary: String?
    public var publishedDate: String?
    public var isbn: String?
    public var series: String?
    public var seriesIndex: Double?
    public var genre: String?
    /// Sujets lus dans le fichier (dc:subject…) : cherchables, absents de la barre latérale.
    public var tags: [String]
    /// Étiquettes posées par l'utilisateur (S-106). Facultatif : les index plus anciens n'en ont pas.
    public var userTags: [String]?

    public var labels: [String] { userTags ?? [] }
    public var hasCover: Bool
    public var isDRMProtected: Bool
    public var isImported: Bool

    /// Identifiant stable utilisé comme ASIN lors de la conversion AZW3.
    public var asin: String
    public var lastSentAt: Date?
    public var sentFilename: String?
    /// En attente d'envoi vers la prochaine Kindle branchée, quelle qu'elle soit (aucune liseuse choisie).
    public var pendingSendAt: Date?
    /// En attente d'envoi vers une liseuse précise (identifiant → date de la demande).
    public var pendingFor: [String: Date]?
    /// Derniers envois, par liseuse.
    public var sentTo: [String: Date]?

    public var isPendingSend: Bool { pendingSendAt != nil || !(pendingFor ?? [:]).isEmpty }

    /// Date de la demande d'envoi valable pour cette liseuse (nil : pour n'importe laquelle).
    public func pendingDate(for reader: String?) -> Date? {
        guard let reader else { return ([pendingSendAt] + (pendingFor.map { Array($0.values) } ?? [])).compactMap { $0 }.min() }
        return pendingFor?[reader] ?? pendingSendAt
    }
    /// Dans la corbeille de Foluna : masqué partout, restaurable ; ses fichiers ne bougent pas
    /// avant que la corbeille soit vidée.
    public var trashedAt: Date?
    /// Étagères (identifiants de liseuses) où figure ce livre. Facultatif : les index plus anciens n'en ont pas.
    public var shelves: Set<String>?

    public var shelfIDs: Set<String> { shelves ?? [] }
    /// Ajouté aux favoris (S-107) le… ; nil : pas favori. Facultatif : les index plus anciens n'en ont pas.
    public var favoritedAt: Date?

    public var isFavorite: Bool { favoritedAt != nil }
    /// PDF : ce que la Kindle reçoit (nil : tel quel). Facultatif : les index plus anciens n'en ont pas.
    public var pdfMode: PDFKindleMode?
    /// Version de l'extraction : un livre indexé par une version antérieure est relu.
    public var metadataVersion: Int?

    /// Dernière notice trouvée en ligne (BnF / Open Library) et date de la vérification.
    public var catalogRecord: CatalogRecord?
    public var catalogCheckedAt: Date?
    /// Propositions écartées par l'utilisateur pour cette notice.
    public var catalogDismissed: Set<CatalogField>?
    /// Proposition de série lue dans le titre, écartée par l'utilisateur.
    public var seriesHintDismissed: Bool?

    /// Série et numéro lisibles dans le titre, s'ils diffèrent de ceux enregistrés.
    public var seriesHint: SeriesNames.TitleHint? {
        guard seriesHintDismissed != true,
              let h = SeriesNames.hint(title: title, currentSeries: series) else { return nil }
        let sameSeries = h.series.map { series.map(SeriesNames.key) == SeriesNames.key($0) } ?? true
        return sameSeries && seriesIndex == h.index ? nil : h
    }

    /// Propositions du catalogue encore en attente de décision.
    public var catalogSuggestions: [CatalogDifference] {
        guard let r = catalogRecord else { return [] }
        let dismissed = catalogDismissed ?? []
        return CatalogComparison.differences(edits, r).filter { !dismissed.contains($0.field) }
    }

    public static let currentMetadataVersion = 4

    /// Toujours un fichier : `isDirectory: false` évite d'interroger le disque (une liste de 100 000 livres
    /// passait plus d'une seconde à le faire).
    public var url: URL { URL(fileURLWithPath: path, isDirectory: false) }
    /// Un EPUB sous DRM ne peut pas être converti ; les formats Kindle sous DRM sont copiés tels quels.
    public var canSendToKindle: Bool { !isDRMProtected || format.isKindleNative }
    /// La fenêtre de lecture ouvre tous les formats, sauf un livre sous DRM.
    public var canRead: Bool { !isDRMProtected }
    public var authorLine: String { authors.isEmpty ? String(localized: "Auteur inconnu") : authors.joined(separator: ", ") }

    /// Informations corrigeables, appliquées aux copies envoyées sur la Kindle.
    public var edits: MetadataEdits {
        get {
            MetadataEdits(title: title, authors: authors, publisher: publisher, language: language,
                          summary: summary, publishedDate: publishedDate, isbn: isbn,
                          series: series, seriesIndex: seriesIndex, genre: genre)
        }
        set {
            let e = newValue
            title = e.title
            authors = e.authors
            publisher = e.publisher
            language = e.language
            summary = e.summary
            publishedDate = e.publishedDate
            isbn = e.isbn
            series = e.series
            seriesIndex = e.seriesIndex
            genre = e.genre
        }
    }

    /// La Kindle reçoit un AZW3 produit par Foluna (EPUB, PDF en texte redimensionnable).
    public var becomesAZW3: Bool { format == .epub || (format == .pdf && pdfMode == .reflowable) }
    /// Une conversion précède l'envoi (AZW3 produit ou PDF rogné).
    public var needsConversion: Bool { becomesAZW3 || (format == .pdf && pdfMode == .cropped) }

    /// Nom proposé pour la copie sur la Kindle.
    public var kindleFilename: String {
        let ext = becomesAZW3 ? "azw3" : format.rawValue
        let author = authors.first.map { " - \($0)" } ?? ""
        return "\(title)\(author)".safeFilename + ".\(ext)"
    }
}

/// Fichier trouvé sur disque, avant extraction des métadonnées.
public struct ScannedFile: Sendable {
    public let url: URL
    public let size: Int64
    public let modifiedAt: Date
    /// Arrivée du fichier dans son dossier (copie, téléchargement, import) : sert de date d'ajout.
    public var addedAt = Date()
}

public enum FolderScanner {
    /// Parcours récursif, sans suivre les paquets ni les fichiers cachés.
    public static func scan(_ roots: [URL]) -> [ScannedFile] {
        var out: [ScannedFile] = []
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey,
                                      .addedToDirectoryDateKey, .creationDateKey]
        for root in roots {
            guard let e = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in e {
                guard BookFormat(url: url) != nil,
                      let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
                out.append(ScannedFile(url: url.standardizedFileURL, size: Int64(v.fileSize ?? 0),
                                       modifiedAt: v.contentModificationDate ?? .distantPast,
                                       addedAt: v.addedToDirectoryDate ?? v.creationDate ?? Date()))
            }
        }
        return out
    }

    /// Empreinte rapide : taille + SHA-256 des 64 premiers Ko.
    public static func fingerprint(_ url: URL, size: Int64) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "\(size)" }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 65_536)) ?? Data()
        let digest = SHA256.hash(data: head).prefix(12).map { String(format: "%02x", $0) }.joined()
        return "\(digest)-\(size)"
    }

    public static func makeBook(_ file: ScannedFile, imported: Bool, coverStore: CoverStore) -> Book {
        let format = BookFormat(url: file.url)!
        let fingerprint = fingerprint(file.url, size: file.size)
        let meta = (try? MetadataExtractor.extract(from: file.url))
            ?? BookMetadata(title: file.url.deletingPathExtension().lastPathComponent)
        var hasCover = false
        if let cover = meta.coverData {
            hasCover = coverStore.store(cover, key: fingerprint)
        }
        return Book(path: file.url.path, format: format, fingerprint: fingerprint, fileSize: file.size,
                    modifiedAt: file.modifiedAt, addedAt: file.addedAt, title: meta.title, authors: meta.authors,
                    language: meta.language, publisher: meta.publisher, summary: meta.summary,
                    publishedDate: meta.publishedDate, isbn: meta.isbn, series: meta.series, seriesIndex: meta.seriesIndex, tags: meta.subjects,
                    hasCover: hasCover, isDRMProtected: meta.isDRMProtected, isImported: imported,
                    asin: EPUBToAZW3.makeASIN(), metadataVersion: Book.currentMetadataVersion)
    }
}

/// Dossiers de travail de l'app (jamais dans le dossier de livres de l'utilisateur).
public struct AppDirectories: Sendable {
    public let base: URL

    /// Dossier de données de test (`FOLUNA_STORE`) : self-test et captures n'écrivent jamais dans les vraies données.
    public static var testStore: URL? {
        ProcessInfo.processInfo.environment["FOLUNA_STORE"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// Dossier de données réel de l'app. Il garde le nom d'origine de l'app (Alexandrie) :
    /// l'index y référence les livres importés par leur chemin complet.
    public static var realBase: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Alexandrie", isDirectory: true)  // nom d'origine : ne pas changer
    }

    public init(base: URL? = nil) {
        self.base = base ?? Self.testStore ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Alexandrie", isDirectory: true)  // nom d'origine : ne pas changer
        for d in [covers, conversions, imports] {
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
    }

    public var index: URL { base.appendingPathComponent("library.json") }
    public var readers: URL { base.appendingPathComponent("readers.json") }
    /// Livres préparés pour la fenêtre de lecture, un dossier par empreinte (voir `ReaderBook`).
    public var reading: URL { base.appendingPathComponent("Lecture", isDirectory: true) }
    /// Positions de lecture (voir `ReadingLog`).
    public var readingLog: URL { base.appendingPathComponent("reading.json") }
    /// Dossiers de livres (voir `LibraryFolders`).
    public var folders: URL { base.appendingPathComponent("folders.json") }
    /// Dossier de dépôt surveillé (voir `DropFolder`).
    public var dropFolder: URL { base.appendingPathComponent("drop-folder.json") }
    /// Notes et surlignages importés des Kindle (voir `KindleClippings`).
    public var clippings: URL { base.appendingPathComponent("clippings.json") }
    /// Recherches et leurs thèmes (voir `ResearchList`).
    public var researches: URL { base.appendingPathComponent("researches.json") }
    /// Texte des livres pour la recherche dans le contenu (voir `BookText`), un fichier par empreinte.
    public var texts: URL { base.appendingPathComponent("Texte", isDirectory: true) }
    /// Index SearchKit de ce texte (voir `ContentIndex`) et la liste des livres déjà indexés.
    public var contentIndex: URL { base.appendingPathComponent("Recherche/contenu.index") }
    public var contentIndexState: URL { base.appendingPathComponent("Recherche/indexes.json") }
    /// Catalogues OPDS et livres qui en ont été téléchargés (voir `OPDSCatalogList`).
    public var opds: URL { base.appendingPathComponent("opds.json") }
    /// Références et notes envoyées à Zotero (voir `ZoteroLinks`).
    public var zotero: URL { base.appendingPathComponent("zotero.json") }
    /// Copies datées de l'index (voir `IndexBackups`).
    public var backups: URL { base.appendingPathComponent("Sauvegardes", isDirectory: true) }
    public var covers: URL { base.appendingPathComponent("Covers", isDirectory: true) }
    public var conversions: URL { base.appendingPathComponent("Conversions", isDirectory: true) }
    /// Livres ajoutés par glisser-déposer : copiés ici, pas dans le dossier source.
    public var imports: URL { base.appendingPathComponent("Imports", isDirectory: true) }
}

public struct CoverStore: Sendable {
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    public func url(for key: String) -> URL { directory.appendingPathComponent("\(key).jpg") }

    /// Stocke une couverture réduite (600 px) ; renvoie false si l'image est illisible.
    @discardableResult
    public func store(_ data: Data, key: String) -> Bool {
        let target = url(for: key)
        if FileManager.default.fileExists(atPath: target.path) { return true }
        guard let jpeg = ImageTools.jpeg(data, maxPixelSize: 600) else { return false }
        return (try? jpeg.write(to: target, options: .atomic)) != nil
    }

    /// Miniature au format attendu par la Kindle (system/thumbnails).
    public func kindleThumbnail(key: String) -> Data? {
        guard let data = try? Data(contentsOf: url(for: key)) else { return nil }
        return ImageTools.jpeg(data, maxPixelSize: 500, quality: 0.9)
    }
}

/// Persistance de l'index en JSON.
public enum LibraryIndex {
    /// Index absent : bibliothèque vide. Index illisible : erreur, pour ne jamais l'écraser par une liste vide.
    public static func load(_ url: URL) throws -> [Book] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([Book].self, from: Data(contentsOf: url))
    }

    public static func save(_ books: [Book], to url: URL) throws {
        try encode(books).write(to: url, options: .atomic)
    }

    /// JSON de l'index. Au-delà de quelques milliers de livres, encodé en morceaux sur plusieurs fils puis
    /// recollé : un tableau JSON compact est `[a,b,…]`, donc les morceaux sans leurs crochets, joints par des
    /// virgules, donnent exactement les mêmes octets qu'un encodage d'un seul tenant (0,7 s à 100 000 livres,
    /// qui bloquaient la fermeture de l'app).
    public static func encode(_ books: [Book]) throws -> Data {
        let chunkSize = 2000
        guard books.count > chunkSize * 2 else { return try makeEncoder().encode(books) }
        let chunks = stride(from: 0, to: books.count, by: chunkSize).map { Array(books[$0..<min($0 + chunkSize, books.count)]) }
        let parts = Parts(count: chunks.count)
        DispatchQueue.concurrentPerform(iterations: chunks.count) { i in
            parts.set(i, Result { try makeEncoder().encode(chunks[i]) })
        }
        var out = Data([UInt8(ascii: "[")])
        out.reserveCapacity(books.count * 700)
        for (i, part) in parts.all.enumerated() {
            let data = try part.get()
            if i > 0 { out.append(UInt8(ascii: ",")) }
            out.append(data.dropFirst().dropLast())  // sans « [ » ni « ] »
        }
        out.append(UInt8(ascii: "]"))
        return out
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return encoder
    }

    /// Résultats des morceaux, chacun écrit par un seul fil, sous verrou.
    private final class Parts: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [Result<Data, Error>]
        init(count: Int) { items = Array(repeating: .success(Data()), count: count) }
        func set(_ i: Int, _ value: Result<Data, Error>) { lock.withLock { items[i] = value } }
        var all: [Result<Data, Error>] { lock.withLock { items } }
    }

    /// Met de côté un index illisible (library.corrupt-AAAAMMJJ-HHMMSS.json) et renvoie son nouvel emplacement.
    @discardableResult
    public static func quarantine(_ url: URL, now: Date = Date()) throws -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let target = url.deletingLastPathComponent()
            .appendingPathComponent("\(url.deletingPathExtension().lastPathComponent).corrupt-\(f.string(from: now)).json")
        try FileManager.default.moveItem(at: url, to: target)
        return target
    }
}
