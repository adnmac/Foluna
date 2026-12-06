import FolunaCore
import AppKit
import SwiftUI

/// Réglages › Bibliothèque : dossier de dépôt dont les nouveaux livres sont copiés dans la bibliothèque,
/// et vidage, à la demande, des originaux déjà copiés.
struct DropFolderSection: View {
    @Environment(DropFolderMonitor.self) private var drop
    @State private var confirmsTrash = false

    var body: some View {
        let trashable = drop.trashable
        Section("Dossier de dépôt") {
            Toggle("Importer automatiquement les nouveaux livres", isOn: Binding(
                get: { drop.isEnabled },
                set: { on in
                    if on && drop.folder == nil { chooseFolder() } else { drop.setEnabled(on) }
                }))
            LabeledContent("Dossier") {
                HStack {
                    folderLabel
                    Button("Choisir…", action: chooseFolder)
                    if let folder = drop.folder, drop.isFolderAvailable {
                        Button("Afficher") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                    }
                }
            }
            LabeledContent("Déjà copiés dans la bibliothèque") {
                HStack {
                    Text("\(trashable.count)").foregroundStyle(.secondary)
                    Button("Mettre à la Corbeille…") { confirmsTrash = true }
                        .disabled(trashable.isEmpty)
                        .help("Retirer du dossier de dépôt les fichiers dont la copie est dans la bibliothèque")
                }
            }
            if let message = drop.message {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(Palette.warning)
            }
            Text("Chaque livre qui arrive dans ce dossier (EPUB, MOBI, AZW3, AZW, PDF) est copié dans la bibliothèque ; l'original reste en place. Les fichiers déjà présents au moment du choix ne sont pas importés.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .confirmationDialog(String(localized: "Mettre à la Corbeille \(trashable.count) fichiers déjà copiés ?"),
                            isPresented: $confirmsTrash) {
            Button("Mettre à la Corbeille") { drop.trashImported() }
        } message: {
            Text("Seuls les fichiers dont la copie est dans la bibliothèque quittent le dossier de dépôt. Ils restent récupérables dans la Corbeille de macOS tant que vous ne la videz pas.")
        }
    }

    @ViewBuilder private var folderLabel: some View {
        if let folder = drop.folder {
            if drop.isFolderAvailable {
                Text((folder.path as NSString).abbreviatingWithTildeInPath)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(folder.path)
            } else {
                Label("Introuvable", systemImage: "externaldrive.badge.xmark")
                    .foregroundStyle(Palette.warning)
                    .help("\(folder.path) : disque débranché ou dossier déplacé. La surveillance reprendra quand il sera de retour.")
            }
        } else {
            Text("aucun").foregroundStyle(.secondary)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Choisir")
        panel.message = String(localized: "Dossier de dépôt : les nouveaux livres qui y arrivent sont copiés dans la bibliothèque.")
        panel.directoryURL = drop.folder ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        if panel.runModal() == .OK, let url = panel.url {
            drop.setFolder(url)
        }
    }
}

/// Fenêtre principale : après un import depuis le dossier de dépôt, propose d'en retirer les originaux,
/// maintenant que leur copie est dans la bibliothèque.
struct DropFolderBanner: View {
    @Environment(DropFolderMonitor.self) private var drop
    let names: [String]

    var body: some View {
        HStack(alignment: .top, spacing: Space.md) {
            Image(systemName: "tray.and.arrow.down.fill").font(.title2).foregroundStyle(Palette.info)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("\(names.count) livres du dossier de dépôt ont été copiés dans la bibliothèque")
                    .font(.callout.weight(.semibold))
                Text(names.map { ($0 as NSString).deletingPathExtension }.joined(separator: " · "))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let folder = drop.folder {
                    Text("\(names.count) originaux sont toujours dans « \(folder.lastPathComponent) ».")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            Spacer(minLength: 8)
            Button("Mettre à la Corbeille") { drop.trashImported(only: names) }
                .buttonStyle(.borderedProminent)
                .help("Les originaux vont dans la Corbeille de macOS, d'où ils restent récupérables ; les copies restent dans la bibliothèque")
            Button("Garder") { drop.dismissOffer() }
                .help("Laisser les originaux dans le dossier de dépôt (Réglages › Bibliothèque permet de les retirer plus tard)")
        }
        .banner(Palette.info)
        .overlay(alignment: .bottom) { Divider() }
    }
}
