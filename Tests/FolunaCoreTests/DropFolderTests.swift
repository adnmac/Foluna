import Foundation
import Testing
@testable import FolunaCore

@Suite struct DropFolderTests {
    typealias Sig = DropFolder.Signature

    @Test func armingIgnoresWhatIsAlreadyThere() {
        var state = DropFolder.State()
        let listing = ["vieux.epub": Sig(size: 10, modified: 1)]
        state.arm(listing)
        #expect(DropFolder.candidates(listing: listing, previous: listing, state: state).isEmpty)
    }

    @Test func onlyStableNewFilesAreImported() {
        var state = DropFolder.State()
        state.arm([:])
        let first = ["nouveau.epub": Sig(size: 10, modified: 1)]
        // Vu une première fois : on attend de le revoir identique.
        #expect(DropFolder.candidates(listing: first, previous: [:], state: state).isEmpty)
        #expect(DropFolder.waiting(listing: first, previous: [:], state: state) == ["nouveau.epub"])
        // Encore en écriture : la taille a changé.
        let growing = ["nouveau.epub": Sig(size: 20, modified: 2)]
        #expect(DropFolder.candidates(listing: growing, previous: first, state: state).isEmpty)
        // Stable : importé.
        #expect(DropFolder.candidates(listing: growing, previous: growing, state: state) == ["nouveau.epub"])
        #expect(DropFolder.waiting(listing: growing, previous: growing, state: state).isEmpty)
        // Fichier vide (téléchargement pas commencé) : jamais importé.
        let empty = ["vide.pdf": Sig(size: 0, modified: 1)]
        #expect(DropFolder.candidates(listing: empty, previous: empty, state: state).isEmpty)
    }

    @Test func importedFilesAreNotImportedTwice() {
        let sig = Sig(size: 10, modified: 1)
        let state = DropFolder.State(imported: ["a.epub": .init(signature: sig, copy: "/x/Imports/a.epub")])
        #expect(DropFolder.candidates(listing: ["a.epub": sig], previous: ["a.epub": sig], state: state).isEmpty)
    }

    @Test func pruneForgetsFilesThatLeft() {
        let sig = Sig(size: 10, modified: 1)
        var state = DropFolder.State(seen: ["a.epub": sig], imported: ["b.epub": .init(signature: sig, copy: "/c")])
        state.prune(["b.epub": sig])
        #expect(state.seen.isEmpty)
        #expect(state.imported.keys.sorted() == ["b.epub"])
    }

    @Test func trashableNeedsACopyInTheLibrary() {
        let sig = Sig(size: 10, modified: 1)
        let state = DropFolder.State(imported: [
            "ok.epub": .init(signature: sig, copy: "/I/ok.epub"),
            "absent.epub": .init(signature: sig, copy: "/I/absent.epub"),
            "modifie.epub": .init(signature: sig, copy: "/I/modifie.epub"),
            "tronque.epub": .init(signature: sig, copy: "/I/tronque.epub"),
        ])
        let listing = ["ok.epub": sig, "absent.epub": sig, "modifie.epub": Sig(size: 11, modified: 2), "tronque.epub": sig]
        let library: Set<String> = ["/I/ok.epub", "/I/modifie.epub", "/I/tronque.epub"]
        let sizes = ["/I/ok.epub": Int64(10), "/I/modifie.epub": 10, "/I/tronque.epub": 4]
        #expect(DropFolder.trashable(state: state, listing: listing, libraryPaths: library,
                                     copySize: { sizes[$0] }) == ["ok.epub"])
    }

    @Test func listingSkipsHiddenFilesFoldersAndPartialDownloads() throws {
        let dir = tempDirectory()
        let fm = FileManager.default
        for name in ["livre.epub", "doc.PDF", ".cache.epub", "film.mp4", "livre2.epub.download", "x.crdownload"] {
            try Data("abc".utf8).write(to: dir.appendingPathComponent(name))
        }
        try fm.createDirectory(at: dir.appendingPathComponent("dossier.epub"), withIntermediateDirectories: true)
        #expect(DropFolder.listing(dir).keys.sorted() == ["doc.PDF", "livre.epub"])
        #expect(DropFolder.listing(dir)["livre.epub"]?.size == 3)
    }

    @Test func stateRoundTrips() throws {
        let file = tempDirectory().appendingPathComponent("drop-folder.json")
        let state = DropFolder.State(entry: .init(path: "/Users/moi/Downloads", bookmark: nil), isEnabled: true,
                                     seen: ["a.epub": Sig(size: 1, modified: 2)])
        try DropFolder.save(state, to: file)
        #expect(DropFolder.load(file) == state)
        #expect(DropFolder.load(file.appendingPathExtension("absent")) == DropFolder.State())
    }
}
