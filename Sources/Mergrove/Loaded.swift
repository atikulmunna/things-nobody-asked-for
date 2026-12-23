import SwiftUI

/// Asks a question and shows the answer. A known answer appears at once and refreshes behind the scenes.
struct Loaded<Value: Sendable, Content: View>: View {
    @Environment(Store.self) private var store
    let key: String
    /// Seconds until asking again, for things that change while you watch. Nil asks once.
    var every: ((Value) -> Double?)?
    let load: () async throws -> Value
    @ViewBuilder let content: (Value) -> Content
    @State private var value: Value?
    @State private var shown: String?
    @State private var problem: String?

    init(_ key: String, every: ((Value) -> Double?)? = nil, load: @escaping () async throws -> Value, @ViewBuilder content: @escaping (Value) -> Content) {
        self.key = key; self.every = every; self.load = load; self.content = content
    }

    var body: some View {
        Group {
            if let value, shown == key { content(value) }
            else if let problem { Text(problem).font(.body13).foregroundStyle(Palette.lichen).padding(.top, 40).frame(maxWidth: .infinity) }
            else { ProgressView().controlSize(.small).padding(.top, 40).frame(maxWidth: .infinity) }
        }
        .task(id: "\(key) \(store.ready) \(store.edits)") {
            problem = nil
            if let known = store.kept[key] as? Value { value = known; shown = key }
            guard store.ready else { return }
            while !Task.isCancelled {
                do {
                    let answer = try await load()
                    if store.kept.count > 80 { store.kept.removeAll() }
                    store.kept[key] = answer
                    withAnimation(.smooth(duration: 0.25)) { value = answer; shown = key }
                    guard let wait = every?(answer) else { return }
                    try await Task.sleep(for: .seconds(wait))
                } catch is CancellationError { return }
                catch {
                    if shown != key { problem = (error as? GitHubError)?.message ?? "GitHub's answer couldn't be read" }
                    return
                }
            }
        }
    }
}

struct Empty: View {
    let text: String
    var body: some View { Text(text).font(.body13).foregroundStyle(Palette.lichen).padding(.top, 40).frame(maxWidth: .infinity) }
}
