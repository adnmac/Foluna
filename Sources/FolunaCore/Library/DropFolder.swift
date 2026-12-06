import Foundation

/// Dossier de dépôt (Téléchargements…) : chaque nouveau livre qui y arrive est copié dans les imports
/// de l'app ; l'original reste en place jusqu'à ce que l'utilisateur demande de vider le dossier.
/// Logique sans interface : le suivi (FSEvents) et la copie sont dans l'app.
public enum DropFolder {
    /// Taille et date de modification d'un fichier : un fichier dont elles changent est encore en cours d'écriture,
    /// ou a été remplacé depuis son import.
    public struct Signature: Codable, Equatable, Sendable {
        public var size: Int64
        public var modified: Double

        public init(size: Int64, modified: Double) {
            self.size = size
            self.modified = modified
        }
    }

    /// Fichier du dossier déjà copié dans la bibliothèque.
    public struct Imported: Codable, Equatable, Sendable {
        /// Signature de l'original au moment de la copie.
        public var signature: Signature
        /// Chemin de la copie dans les imports de l'app.
        public var copy: String

        public init(signature: Signature, copy: String) {
            self.signature = signature
            self.copy = copy
        }
    }

    public struct State: Codable, Equatable, Sendable {
        /// Dossier surveillé (avec son signet), nil tant qu'aucun n'est choisi.
        public var entry: LibraryFolders.Entry?
        public var isEnabled = false
        /// Fichiers vus sans être importés : présents à l'activation, ou déjà traités.
        public var seen: [String: Signature] = [:]
        /// Fichiers copiés dans la bibliothèque, par nom dans le dossier.
        public var imported: [String: Imported] = [:]

        public init(entry: LibraryFolders.Entry? = nil, isEnabled: Bool = false,
                    seen: [String: Signature] = [:], imported: [String: Imported] = [:]) {
            self.entry = entry
            self.isEnabled = isEnabled
            self.seen = seen
            self.imported = imported
        }

        /// Surveillance (re)lancée : ce qui est déjà dans le dossier n'est pas importé.
        public mutating func arm(_ listing: [String: Signature]) {
            seen = listing
            imported = imported.filter { listing[$0.key] == $0.value.signature }
        }

        /// Oublie les fichiers qui ont quitté le dossier : un fichier du même nom qui reviendrait est nouveau.
        public mutating func prune(_ listing: [String: Signature]) {
            seen = seen.filter { listing[$0.key] != nil }
            imported = imported.filter { listing[$0.key] != nil }
        }
    }

    /// Livres au premier niveau du dossier (ni fichiers cachés, ni sous-dossiers, ni téléchargements en cours).
    public static func listing(_ directory: URL) -> [String: Signature] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [:] }
        var result: [String: Signature] = [:]
        for url in urls where BookFormat(url: url) != nil {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            result[url.lastPathComponent] = Signature(
                size: Int64(values.fileSize ?? 0),
                modified: values.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0)
        }
        return result
    }

    /// Fichiers à importer : nouveaux, non vides, et inchangés depuis le passage précédent (sinon encore en écriture).
    public static func candidates(listing: [String: Signature], previous: [String: Signature], state: State) -> [String] {
        listing.compactMap { name, signature in
            guard state.seen[name] == nil, state.imported[name] == nil,
                  signature.size > 0, previous[name] == signature else { return nil }
            return name
        }.sorted()
    }

    /// Fichiers nouveaux pas encore stables : à relire un peu plus tard.
    public static func waiting(listing: [String: Signature], previous: [String: Signature], state: State) -> [String] {
        listing.compactMap { name, signature in
            guard state.seen[name] == nil, state.imported[name] == nil, previous[name] != signature else { return nil }
            return name
        }.sorted()
    }

    /// Originaux qu'on peut retirer du dossier : inchangés depuis la copie, et la copie est bien dans la bibliothèque
    /// (présente sur le disque, même taille, dans l'index).
    public static func trashable(state: State, listing: [String: Signature], libraryPaths: Set<String>,
                                 copySize: (String) -> Int64? = fileSize) -> [String] {
        state.imported.compactMap { name, imported in
            guard listing[name] == imported.signature,
                  libraryPaths.contains(imported.copy),
                  copySize(imported.copy) == imported.signature.size else { return nil }
            return name
        }.sorted()
    }

    public static func fileSize(_ path: String) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value
    }

    // MARK: - Enregistrement (drop-folder.json)

    public static func load(_ url: URL) -> State {
        guard let data = try? Data(contentsOf: url), let state = try? JSONDecoder().decode(State.self, from: data) else {
            return State()
        }
        return state
    }

    public static func save(_ state: State, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(state).write(to: url, options: .atomic)
    }
}
