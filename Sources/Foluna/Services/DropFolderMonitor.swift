import FolunaCore
import Foundation
import Observation

/// Dossier de dépôt surveillé (Téléchargements…) : chaque nouveau livre qui y arrive est copié dans la
/// bibliothèque (imports de l'app). L'original reste en place ; `trashImported` vide ensuite, à la demande,
/// les fichiers dont la copie est bien dans la bibliothèque.
///
/// Avec `FOLUNA_STORE`, l'état est lu et écrit dans le dossier de test, comme le reste des données.
@MainActor @Observable
final class DropFolderMonitor {
    private(set) var state: DropFolder.State
    /// Dernier refus ou dernière erreur, affiché dans les réglages.
    private(set) var message: String?
    /// Livres importés depuis le lancement.
    private(set) var importedThisSession = 0
    /// Fichiers copiés depuis la dernière proposition de vider le dossier (bandeau de la fenêtre principale).
    private(set) var offered: Set<String> = []

    @ObservationIgnored private let library: LibraryStore
    @ObservationIgnored private let file: URL
    @ObservationIgnored private var watcher: FolderWatcher?
    /// Listing du passage précédent : un fichier n'est importé que s'il n'a pas changé entre deux passages.
    @ObservationIgnored private var previous: [String: DropFolder.Signature] = [:]
    @ObservationIgnored private var recheck: Task<Void, Never>?
    /// Délai avant de relire un fichier encore en cours d'écriture.
    static let settleDelay: Duration = .seconds(3)

    init(library: LibraryStore) {
        self.library = library
        file = library.directories.dropFolder
        state = DropFolder.load(file)
        if let entry = state.entry {
            let (resolved, changed) = entry.resolved()
            state.entry = resolved
            if changed { save() }
        }
        restart()
    }

    var folder: URL? { state.entry.map { URL(fileURLWithPath: $0.path, isDirectory: true) } }
    var isEnabled: Bool { state.isEnabled && state.entry != nil }
    var isFolderAvailable: Bool { folder.map { FileManager.default.fileExists(atPath: $0.path) } ?? false }

    /// Choisit le dossier surveillé. Refusé pour un dossier de livres (déjà lu en place) et pour les données de l'app.
    /// Ce qui s'y trouve déjà n'est pas importé.
    @discardableResult
    func setFolder(_ url: URL) -> String? {
        if let refusal = refusal(for: url) {
            message = refusal
            return refusal
        }
        message = nil
        state = DropFolder.State(entry: LibraryFolders.Entry(url), isEnabled: true)
        state.arm(DropFolder.listing(url))
        save()
        restart()
        return nil
    }

    func setEnabled(_ on: Bool) {
        guard on != state.isEnabled else { return }
        state.isEnabled = on
        // Réactivée : seuls les livres arrivés à partir de maintenant sont importés.
        if on, let folder { state.arm(DropFolder.listing(folder)) }
        save()
        restart()
    }

    /// Originaux déjà copiés dans la bibliothèque, que l'on peut retirer du dossier.
    var trashable: [String] {
        guard let folder else { return [] }
        let paths = Set(library.books.filter(\.isImported).map { Self.canonical($0.path) })
        return DropFolder.trashable(state: state, listing: DropFolder.listing(folder), libraryPaths: paths)
    }

    /// Originaux copiés depuis la dernière proposition, et dont la copie est déjà indexée : le bandeau
    /// propose de les mettre à la Corbeille. Vide tant que rien n'a été importé (le dossier n'est alors pas relu).
    var offer: [String] {
        guard !offered.isEmpty else { return [] }
        return trashable.filter(offered.contains)
    }

    /// « Garder » : plus de proposition pour ces fichiers ; les Réglages permettent toujours de les retirer.
    func dismissOffer() {
        offered = []
    }

    /// Place dans la Corbeille de macOS les originaux déjà copiés (`only` : ceux-là seulement) ;
    /// rien n'est supprimé définitivement.
    func trashImported(only: [String]? = nil, moveToTrash: LibraryTrash.MoveToTrash = LibraryTrash.systemTrash) {
        guard let folder else { return }
        var failures: [String] = []
        let names = only.map { Set($0) }.map { chosen in trashable.filter(chosen.contains) } ?? trashable
        for name in names {
            offered.remove(name)
            do {
                try moveToTrash(folder.appendingPathComponent(name))
                state.imported[name] = nil
            } catch {
                failures.append(name)
            }
        }
        message = failures.first.map { String(localized: "« \($0) » n'a pas pu être placé dans la Corbeille.") }
        save()
    }

    // MARK: - Surveillance

    private func restart() {
        recheck?.cancel()
        previous = [:]
        watcher = nil
        guard isEnabled, let folder else { return }
        watcher = FolderWatcher(paths: [folder.path]) { [weak self] in
            MainActor.assumeIsolated { self?.scan() }
        }
        scan()
    }

    /// Lit le dossier et importe les nouveaux livres stables ; relit plus tard ceux encore en écriture.
    func scan() {
        guard isEnabled, let folder, isFolderAvailable else { return }
        let listing = DropFolder.listing(folder)
        let before = state
        state.prune(listing)
        let names = DropFolder.candidates(listing: listing, previous: previous, state: state)
        if !names.isEmpty {
            // Un fichier dont la copie a échoué n'est pas retenu : il sera retenté au prochain passage.
            let copies = library.importFromDropFolder(names.map { folder.appendingPathComponent($0) })
            for name in names {
                guard let copy = copies[folder.appendingPathComponent(name)], let signature = listing[name] else { continue }
                state.imported[name] = DropFolder.Imported(signature: signature, copy: Self.canonical(copy.path))
                importedThisSession += 1
                offered.insert(name)
            }
        }
        // Fichiers nouveaux ou changés depuis le passage précédent : relus quand ils auront fini d'être écrits.
        let unsettled = !DropFolder.waiting(listing: listing, previous: previous, state: state).isEmpty
        previous = listing
        if state != before { save() }
        if unsettled { scheduleRecheck() }
    }

    private func scheduleRecheck() {
        recheck?.cancel()
        recheck = Task { [weak self] in
            try? await Task.sleep(for: Self.settleDelay)
            guard !Task.isCancelled else { return }
            self?.scan()
        }
    }

    private func refusal(for url: URL) -> String? {
        let path = url.standardizedFileURL.path
        if LibraryFolders.conflict(adding: path, to: [library.directories.base.path]) != nil {
            return String(localized: "Ce dossier fait partie des données de Foluna.")
        }
        if let conflict = LibraryFolders.conflict(adding: path, to: library.folders.map(\.path)) {
            switch conflict {
            case .same, .inside:
                return String(localized: "Ce dossier est déjà lu par la bibliothèque : ses livres y apparaissent sans être copiés.")
            case .contains(let child):
                return String(localized: "Ce dossier contient « \(LibraryFolders.name(of: child)) », un dossier de livres de la bibliothèque.")
            }
        }
        return nil
    }

    private func save() {
        do {
            try DropFolder.save(state, to: file)
        } catch {
            message = String(localized: "Impossible d'enregistrer le dossier de dépôt : \(error.localizedDescription)")
        }
    }

    /// `/tmp` et `/private/tmp` : même chemin, quel que soit celui que rend le parcours.
    static func canonical(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }
}
