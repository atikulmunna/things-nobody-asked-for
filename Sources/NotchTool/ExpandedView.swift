import SwiftUI

/// The open pill, wrapped around the hardware notch: page tabs on the left of the notch, the
/// page's actions on the right, and the page below.
///
///     ┌[♪ ⎘ ✦ ⌗]──────[ notch ]──────[actions]┐
///     │                 page                  │
///     └───────────────────────────────────────┘
struct ExpandedView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var nowPlaying: NowPlayingService
    @ObservedObject var clipboard: ClipboardMonitor
    @ObservedObject var agents: AgentMonitor
    @ObservedObject var screenshots: ScreenshotService
    @ObservedObject var usage: ClaudeUsageService
    @ObservedObject var calls: CallMonitor
    let namespace: Namespace.ID

    @Namespace private var tabNamespace

    private var inset: CGFloat { LiquidNotchShape.openRadii.top + 14 }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                TabBar(model: model, agentsWorking: agents.workingCount > 0, onCall: calls.call != nil,
                       namespace: tabNamespace)
                Spacer(minLength: model.baseSize.width + 8)
                actions
                    .transition(.opacity)
                    .id(model.tab)
            }
            .frame(height: model.notchSize.height)
            .padding(.leading, inset - 4)
            .padding(.trailing, inset - 6)
            .padding(.top, 1)

            page
                .id(model.tab)
                .transition(.liquid)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(.horizontal, inset)
                .padding(.top, 4)
                .padding(.bottom, 14)
        }
        .frame(width: model.expandedSize.width, height: model.expandedSize.height)
    }

    @ViewBuilder
    private var page: some View {
        switch model.tab {
        case .media:
            if let call = calls.call {
                CallPage(calls: calls, call: call)
            } else {
                MediaPage(model: model, nowPlaying: nowPlaying, namespace: namespace)
            }
        case .clipboard: ClipboardPage(clipboard: clipboard)
        case .agents: AgentsPage(model: model, agents: agents, usage: usage)
        case .screenshots: ScreenshotsPage(screenshots: screenshots)
        }
    }

    @ViewBuilder
    private var actions: some View {
        switch model.tab {
        case .media where calls.call != nil:
            HStack(spacing: 6) {
                CallButton(symbol: calls.isMicMuted ? "mic.slash.fill" : "mic.fill",
                           foreground: calls.isMicMuted ? .white : .primary,
                           background: calls.isMicMuted ? Color(red: 1, green: 0.32, blue: 0.3) : Color.primary.opacity(0.14),
                           help: calls.isMicMuted ? "Unmute microphone" : "Mute microphone",
                           action: calls.toggleMute)
                CallButton(symbol: "phone.down.fill", foreground: .white,
                           background: Color(red: 1, green: 0.27, blue: 0.25), help: "End call",
                           action: calls.endCall)
            }
        case .media where !nowPlaying.canControl:
            // macOS gives play, skip and seek to its current player only; this one can be silenced.
            HStack(spacing: 5) {
                IconButton(symbol: nowPlaying.isSilenced ? "speaker.wave.2.fill" : "speaker.slash.fill", pointSize: 13, box: 30,
                           filled: true, bounceOnTap: true, action: nowPlaying.toggleSilence)
                    .help(nowPlaying.isSilenced ? "Turn the sound back on" : "Silence \(nowPlaying.sourceName ?? "this app")")
                IconButton(symbol: "arrow.up.forward.app.fill", pointSize: 13.5, box: 30, filled: true,
                           action: nowPlaying.openSourceApp)
                    .help("Open \(nowPlaying.sourceName ?? "the app") to pause it")
            }
        case .media:
            let info = nowPlaying.info
            HStack(spacing: 0) {
                // Play/pause is on the cover; the middle pair jumps 15 seconds.
                IconButton(symbol: "backward.fill", pointSize: 13, box: 30, bounceOnTap: true,
                           action: nowPlaying.previousTrack)
                    .help("Previous")
                IconButton(symbol: "gobackward.15", pointSize: 14.5, box: 30, bounceOnTap: true) { nowPlaying.skip(by: -15) }
                    .help("Back 15 seconds")
                IconButton(symbol: "goforward.15", pointSize: 14.5, box: 30, bounceOnTap: true) { nowPlaying.skip(by: 15) }
                    .help("Ahead 15 seconds")
                IconButton(symbol: "forward.fill", pointSize: 13, box: 30, bounceOnTap: true,
                           action: nowPlaying.nextTrack)
                    .help("Next")
            }
            .disabled(!info.hasContent)
            .opacity(info.hasContent ? 1 : 0.4)
        case .clipboard:
            if !clipboard.items.isEmpty {
                IconButton(symbol: "trash", pointSize: 13, box: 30, filled: true, action: clipboard.clear)
                    .help("Clear clipboard history")
            }
        case .agents:
            AgentHeader(model: model, sessions: Array(agents.sessions(for: model.agentProvider).prefix(5)),
                        working: agents.workingCount(for: model.agentProvider))
        case .screenshots:
            CaptureButtons(screenshots: screenshots)
        }
    }
}

/// Page icons. The selected one sits in a pill that slides between them.
struct TabBar: View {
    @ObservedObject var model: NotchModel
    var agentsWorking: Bool
    var onCall: Bool = false
    let namespace: Namespace.ID

    @State private var hovered: NotchTab?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(NotchTab.allCases) { tab in
                let selected = model.tab == tab
                Button {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) { model.tab = tab }
                } label: {
                    let callTab = tab == .media && onCall
                    Group {
                        if tab == .agents {
                            AgentTabIcon(provider: model.agentProvider, selected: selected)
                        } else {
                            TabIcon(symbol: callTab ? "phone.fill" : tab.symbol, selected: selected)
                        }
                    }
                        .foregroundStyle(callTab ? Color.green : (selected ? Color.primary : Color.secondary))
                        .frame(width: 27, height: 26)
                        .background {
                            // The selected tab sits in a Liquid Glass capsule that slides between them.
                            if selected {
                                Capsule()
                                    .fill(.clear)
                                    .liquidGlass(in: Capsule())
                                    .matchedGeometryEffect(id: "selectedTab", in: namespace)
                            } else if hovered == tab {
                                Capsule().fill(Color.primary.opacity(0.08))
                            }
                        }
                        .overlay(alignment: .topTrailing) {
                            if tab == .agents && agentsWorking {
                                Circle().fill(Color.green).frame(width: 5, height: 5).offset(x: -3, y: 3)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tab == .agents ? model.agentProvider.name : tab.title)
                .onHover { inside in withAnimation(.easeOut(duration: 0.15)) { hovered = inside ? tab : (hovered == tab ? nil : hovered) } }
            }
        }
    }
}

/// The agents tab: the Claude mark, or OpenAI's while the page shows Codex. Like the other tabs'
/// symbols it bounces when selected, and again when a swipe changes the agent.
private struct AgentTabIcon: View {
    let provider: AgentProvider
    let selected: Bool

    @State private var squeezed = false

    var body: some View {
        AgentMark(provider: provider)
            .frame(width: 14.5, height: 14.5)
            .scaleEffect(squeezed ? 0.78 : 1)
            .id(provider)
            .transition(.scale(scale: 0.5).combined(with: .opacity))
            .onChange(of: selected) { _, isSelected in if isSelected { bounce() } }
            .onChange(of: provider) { _, _ in bounce() }
    }

    private func bounce() {
        withAnimation(.spring(response: 0.16, dampingFraction: 0.6)) { squeezed = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.11) {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.42)) { squeezed = false }
        }
    }
}

/// A tab's symbol: filled and with a small bounce when selected.
private struct TabIcon: View {
    let symbol: String
    let selected: Bool

    @State private var bounces = 0

    var body: some View {
        Image(systemName: symbol)
            .symbolVariant(selected ? .fill : .none)
            .symbolRenderingMode(.hierarchical)
            .font(.system(size: 13.5, weight: .semibold))
            .symbolEffect(.bounce.down, value: bounces)
            .onChange(of: selected) { _, isSelected in
                if isSelected { bounces += 1 }
            }
    }
}

/// Capture Text and Capture Area side by side with a hairline between them, each lighting up
/// under the pointer.
struct CaptureButtons: View {
    @ObservedObject var screenshots: ScreenshotService
    @State private var hovered: String?

    var body: some View {
        HStack(spacing: 2) {
            item("text.viewfinder", help: "Copy the text in an area of the screen", action: screenshots.captureText)
            Rectangle().fill(Color.primary.opacity(0.18)).frame(width: 1, height: 14)
            item("rectangle.dashed", help: "Capture an area of the screen", action: screenshots.captureArea)
        }
        .frame(height: 30)
    }

    private func item(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .symbolRenderingMode(.hierarchical)
                .font(.system(size: 13.5, weight: .medium))
                .frame(width: 32, height: 24)
                .background(Capsule().fill(Color.primary.opacity(hovered == symbol ? 0.14 : 0)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { inside in withAnimation(.easeOut(duration: 0.15)) { hovered = inside ? symbol : (hovered == symbol ? nil : hovered) } }
    }
}

/// The session dots and the running badge: a spinning ring and how many sessions are working. The
/// corner beside the notch is narrow (about 120 pt), so with many sessions the dots close up.
struct AgentHeader: View {
    @ObservedObject var model: NotchModel
    let sessions: [AgentSession]
    let working: Int

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(dot: 12, spacing: 5)
            row(dot: 9, spacing: 2)
        }
    }

    private func row(dot: CGFloat, spacing: CGFloat) -> some View {
        HStack(spacing: 8) {
            if sessions.count > 1 {
                SessionSwitcher(model: model, sessions: sessions, cell: dot, spacing: spacing)
            }
            if working > 0 {
                let tint = AgentPhase.done.color
                HStack(spacing: 5) {
                    // Spun by Core Animation, so the loop costs the app nothing per frame.
                    Circle()
                        .stroke(tint.opacity(0.25), lineWidth: 1.6)
                        .frame(width: 10, height: 10)
                        .overlay(SpinningArc(color: tint, size: 10))
                    Text("\(working)")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .lineLimit(1)
                        .foregroundStyle(tint)
                }
                .padding(.leading, 6)
                .padding(.trailing, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(tint.opacity(0.16)))
                .help("\(working) running")
            }
        }
        .fixedSize()
    }
}

/// One dot per session, colored by phase; click to show that session.
struct SessionSwitcher: View {
    @ObservedObject var model: NotchModel
    let sessions: [AgentSession]
    var cell: CGFloat = 12
    var spacing: CGFloat = 5

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(sessions) { session in
                let selected = (model.selectedAgentID ?? sessions.first?.id) == session.id
                Button {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) { model.selectedAgentID = session.id }
                } label: {
                    Circle()
                        .fill(session.phase.color.opacity(selected ? 1 : 0.45))
                        .frame(width: selected ? 8 : 6, height: selected ? 8 : 6)
                        .frame(width: cell, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(session.title)
            }
        }
    }
}

/// Round, filled button for call controls.
struct CallButton: View {
    let symbol: String
    let foreground: Color
    let background: Color
    let help: String
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(foreground)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 27, height: 27)
                .background(Circle().fill(background))
                .brightness(hovering ? 0.08 : 0)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .trackHover($hovering)
        .help(help)
    }
}

/// Placeholder for an empty page.
struct EmptyHint: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
            Text(text)
                .font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
