import AppKit
import SwiftUI

/// A file a run left behind, such as a report or a build. GitHub keeps it for a while, usually as a zip. Files of releases stay.
struct Artifact: Identifiable, Equatable, Sendable {
    let id: Int, name: String, size: Int, expired: Bool
    /// How often it was downloaded, which GitHub counts only for releases.
    var downloads: Int?
    var isReleased: Bool { downloads != nil }
    /// GitHub numbers the files of runs and those of releases separately.
    var key: Int { isReleased ? -id : id }
}

/// Files on their way from GitHub to this Mac. They keep going while you look at other pages.
@MainActor @Observable
final class Downloads {
    enum State: Equatable { case asking, loading(Double), saved(URL), failed(String) }
    private(set) var states: [Int: State] = [:]
    @ObservationIgnored private var tasks: [Int: Task<Void, Never>] = [:]
    /// Asks where the file should go. Because you point at the place yourself, the app needs no access to any folder.
    @ObservationIgnored var choosePlace: (_ name: String) async -> URL? = Downloads.panel

    func start(_ file: Artifact, from repo: String, _ client: GitHubClient) {
        guard tasks[file.key] == nil else { return }
        states[file.key] = .asking
        tasks[file.key] = Task {
            defer { tasks[file.key] = nil }
            do {
                let name = try await client.link(to: file, in: repo).name ?? "\(file.name).zip"
                guard let place = await choosePlace(name), !Task.isCancelled else { states[file.key] = nil; return }
                states[file.key] = .loading(0)
                // A link lives only for a few minutes, and choosing a place can take longer, so this asks for a new one.
                let link = try await client.link(to: file, in: repo).link
                try await client.download(link, to: place) { share in Task { @MainActor in self.moved(file.key, share) } }
                states[file.key] = .saved(place)
            }
            catch is CancellationError { states[file.key] = nil }
            catch { states[file.key] = .failed((error as? GitHubError)?.message ?? "The file couldn't be saved there") }
        }
    }
    /// Saves something that is here already. False when you change your mind.
    func save(_ data: Data, as name: String) async throws -> Bool {
        guard let place = await choosePlace(name) else { return false }
        try await Task.detached {
            let file = FileManager.default.temporaryDirectory.appending(path: "mergrove-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: file) }
            try data.write(to: file)
            try GitHubClient.keep(file, at: place)
        }.value
        return true
    }
    func stop(_ id: Int) { tasks[id]?.cancel() }
    func stopAll() { for task in tasks.values { task.cancel() }; states = [:] }

    private func moved(_ id: Int, _ share: Double) {
        if case .loading(let known) = states[id], share - known >= 0.01 { states[id] = .loading(min(share, 1)) }
    }
    private static func panel(_ name: String) async -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.isExtensionHidden = false
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard let window = NSApplication.shared.keyWindow ?? NSApplication.shared.mainWindow else { return panel.runModal() == .OK ? panel.url : nil }
        return await panel.beginSheetModal(for: window) == .OK ? panel.url : nil
    }
}

/// The files of a run, under its jobs. A click saves one, and another shows it in Finder.
struct ArtifactList: View {
    let repo: String, files: [Artifact]
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Artifacts").font(.strong13).foregroundStyle(Palette.mist).padding(.leading, 12)
            if files.count > 4 { ScrollView { rows }.frame(height: 210) } else { rows }
        }
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 12).frame(maxWidth: .infinity, alignment: .leading)
    }
    private var rows: some View { VStack(spacing: 1) { ForEach(files) { ArtifactRow(repo: repo, file: $0) } } }
}

struct ArtifactRow: View {
    @Environment(Store.self) private var store
    let repo: String, file: Artifact

    var body: some View {
        let state = store.downloads.states[file.key]
        Row(height: 46) { act(state) } content: {
            Image(systemName: file.isReleased ? "shippingbox" : "doc.zipper").font(.system(size: 14)).foregroundStyle(Palette.lichen).frame(width: 18).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name).font(.body13).foregroundStyle(file.expired ? Palette.lichen : Palette.mist).lineLimit(1).truncationMode(.middle)
                Text(detail(state)).font(.small).monospacedDigit().foregroundStyle(color(state)).lineLimit(1)
            }
            Spacer(minLength: 8)
            switch state {
            case .asking: ProgressView().controlSize(.mini)
            case .loading(let share): Ring([Arc(phase: .running, progress: max(share, 0.03))], size: 16)
            case .saved: Image(systemName: "checkmark").font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.green)
            case nil, .failed: if !file.expired { Image(systemName: "arrow.down.to.line").font(.system(size: 12)).foregroundStyle(Palette.lichen) }
            }
        }
        .disabled(file.expired).help(help(state)).accessibilityHint(help(state))
    }

    private func act(_ state: Downloads.State?) {
        switch state {
        case .asking: break
        case .loading: store.downloads.stop(file.key)
        case .saved(let place) where FileManager.default.fileExists(atPath: place.path): NSWorkspace.shared.activateFileViewerSelecting([place])
        case nil, .failed, .saved: store.download(file, from: repo)
        }
    }
    private func detail(_ state: Downloads.State?) -> String {
        let size = Int64(file.size).formatted(.byteCount(style: .file))
        return switch state {
        case .loading(let share): "\(Int(share * 100))% of \(size)"
        case .saved: "Show in Finder"
        case .failed(let reason): reason
        case nil, .asking: file.expired ? "GitHub has deleted this" : size + (file.downloads.map { ", \($0.formatted()) download\($0 == 1 ? "" : "s")" } ?? "")
        }
    }
    private func color(_ state: Downloads.State?) -> Color {
        switch state { case .saved: Palette.green; case .failed: Palette.red; default: Palette.lichen }
    }
    private func help(_ state: Downloads.State?) -> String {
        switch state { case .loading: "Stop"; case .saved: "Show in Finder"; default: file.expired ? "" : "Save on this Mac" }
    }
}
