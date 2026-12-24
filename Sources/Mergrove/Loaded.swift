import SwiftUI

extension EnvironmentValues {
    /// Whether another page lies on top of this one.
    @Entry var isCovered = false
}

/// Asks a question and shows the answer. A known answer appears at once and refreshes behind the scenes.
/// When GitHub can't be reached it keeps trying, and it rests while another page is on top.
struct Loaded<Value: Sendable, Content: View>: View {
    @Environment(Store.self) private var store
    @Environment(\.isCovered) private var covered
    let key: String
    /// Seconds until asking again, for things that change while you watch. Nil asks once.
    var every: ((Value) -> Double?)?
    let load: () async throws -> Value
    @ViewBuilder let content: (Value) -> Content
    @State private var value: Value?
    @State private var shown: String?
    /// What the last answer was to, so coming back to a page that can't have changed asks nothing.
    @State private var answered: String?
    @State private var problem: String?
    @State private var canRetry = false
    @State private var tries = 0
    @State private var me = UUID()

    init(_ key: String, every: ((Value) -> Double?)? = nil, load: @escaping () async throws -> Value, @ViewBuilder content: @escaping (Value) -> Content) {
        self.key = key; self.every = every; self.load = load; self.content = content
    }

    var body: some View {
        Group {
            if let value, shown == key { content(value) }
            else if let problem {
                VStack(spacing: 14) {
                    Text(problem).font(.body13).foregroundStyle(Palette.lichen).multilineTextAlignment(.center)
                    if canRetry { Button("Try again") { tries += 1 }.buttonStyle(Solid()) }
                }
                .padding(.top, 40).padding(.horizontal, 24).frame(maxWidth: .infinity)
            }
            else { ProgressView().controlSize(.small).padding(.top, 40).frame(maxWidth: .infinity) }
        }
        .task(id: "\(key) \(store.ready) \(store.edits) \(covered) \(tries)") { await ask() }
        .onDisappear { store.answered(.page(me)) }
    }

    private func ask() async {
        problem = nil
        store.answered(.page(me))
        if let known = store.kept[key] as? Value { value = known; shown = key }
        guard store.ready, !covered else { return }
        let question = "\(key) \(store.edits)"
        if answered == question, shown == key, let value, every?(value) == nil { return }
        var failures = 0
        while !Task.isCancelled {
            let wait: Double
            do {
                let answer = try await load()
                if store.kept.count > 80 { store.kept.removeAll() }
                store.kept[key] = answer
                withAnimation(.smooth(duration: 0.25)) { value = answer; shown = key }
                answered = question; failures = 0
                store.answered(.page(me))
                guard let next = every?(answer) else { return }
                wait = next
            } catch _ where Task.isCancelled { return }
            catch is CancellationError { return }
            catch {
                let known = error as? GitHubError
                failures += 1
                if shown != key {
                    problem = known?.message ?? "GitHub's answer couldn't be read"
                    canRetry = known?.mayPass ?? true
                } else if let known { store.failed(.page(me), known) }
                guard let pause = known?.pause(after: failures) else { return }
                wait = pause
            }
            do { try await Task.sleep(for: .seconds(wait * store.pace)) } catch { return }
        }
    }
}

struct Empty: View {
    let text: String
    var body: some View { Text(text).font(.body13).foregroundStyle(Palette.lichen).padding(.top, 40).frame(maxWidth: .infinity) }
}
