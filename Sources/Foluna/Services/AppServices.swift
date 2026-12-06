import FolunaCore
import Foundation

/// Services de l'app, partagés par la fenêtre et les actions Raccourcis (qui n'ont pas de vue).
@MainActor
final class AppServices {
    static let shared = AppServices()

    let library: LibraryStore
    let kindle: KindleMonitor
    let updates = UpdateMonitor()
    /// Sauvegarde dans un dossier choisi (iCloud Drive…), avec la restauration appliquée à ce lancement.
    let backups: BackupMonitor
    /// Dossier de dépôt : ses nouveaux livres sont copiés dans la bibliothèque.
    lazy var dropFolder = DropFolderMonitor(library: library)
    lazy var reading = ReadingStore(directories: library.directories)
    lazy var researches = ResearchStore(directories: library.directories, kindle: kindle)
    lazy var contentIndexer = ContentIndexer(directories: library.directories)
    /// Catalogues OPDS ; en mode capture, un catalogue d'exemple sans réseau (`SeedData.opdsClient`).
    lazy var opds = OPDSStore(directories: library.directories, library: library,
                              client: Snapshot.directory != nil ? SeedData.opdsClient : OPDSClient())

    /// Notes et surlignages vers Zotero (API locale) ; en mode capture, un faux Zotero en mémoire.
    lazy var zotero = ZoteroStore(directories: library.directories, library: library, kindle: kindle,
                                  researches: { [unowned self] in self.researches },
                                  client: Snapshot.directory != nil ? SeedData.zoteroClient : ZoteroLocalClient())

    private init() {
        // Restauration demandée avant la relance : appliquée avant que la bibliothèque et les notes soient lues.
        let directories = AppDirectories()
        let restored = PendingRestore.apply(directories)
        library = LibraryStore()
        kindle = KindleMonitor()
        backups = BackupMonitor(directories: directories, library: library, restoreResult: restored)
    }
}
