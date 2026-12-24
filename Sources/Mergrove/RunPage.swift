import SwiftUI

/// A run's jobs and steps on the left, the chosen job's log on the right.
struct RunPage: View {
    @Environment(Store.self) private var store
    let repo: String, id: Int
    @State private var picked: Int?
    @State private var restarting = false
    @State private var problem: String?

    var body: some View {
        Loaded("run/\(repo)/\(id)", every: { $0.phase.isActive ? 5 : nil }) { try await store.github().run(repo, id) } content: { run in
            let job = run.jobs.first { $0.id == picked } ?? run.jobs.first { $0.phase == .failed } ?? run.jobs.first { $0.phase == .running } ?? run.jobs.first
            VStack(alignment: .leading, spacing: 0) {
                header(run, job).padding(.horizontal, 30).padding(.top, 16).padding(.bottom, 16)
                Line()
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 1) { ForEach(run.jobs) { self.job($0, chosen: $0.id == job?.id) } }
                                .padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 30)
                        }
                        // Always in sight, however many steps there are.
                        if !run.artifacts.isEmpty { Line(); ArtifactList(repo: repo, files: run.artifacts) }
                    }
                    .frame(width: 330)
                    Line(vertical: true)
                    Group { if let job { log(job) } else { Empty(text: "This run has no jobs yet") } }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
        }
    }

    private func header(_ run: Run, _ job: Job?) -> some View {
        HStack(spacing: 16) {
            Ring(run.arcs, size: 44)
            VStack(alignment: .leading, spacing: 5) {
                Text(run.title ?? run.workflow).font(.pageTitle).foregroundStyle(Palette.mist).lineLimit(2).textSelection(.enabled)
                TimelineView(.periodic(from: .now, by: run.phase == .running ? 1 : 60)) { time in
                    let words = sentence(run, time.date)
                    Text(words).font(.body13).monospacedDigit().foregroundStyle(run.phase == .failed ? Palette.red : Palette.lichen)
                        .contentTransition(.numericText()).animation(.smooth, value: words)
                }
                Text("\(run.workflow), run \(String(run.number)) on \(run.branch)").font(.small).foregroundStyle(Palette.lichen).lineLimit(1)
                if let problem { Text(problem).font(.small).foregroundStyle(Palette.red) }
            }
            Spacer(minLength: 12)
            if let job, job.hasLog { ZoomButtons() }
            if run.phase == .failed, store.repos[repo]?.canWrite == true {
                Button("Run failed jobs again") {
                    restarting = true; problem = nil
                    Task { problem = await store.rerun(repo, id); try? await Task.sleep(for: .seconds(problem == nil ? 6 : 0)); restarting = false }
                }
                .buttonStyle(Solid(primary: true)).disabled(restarting).fixedSize()
            }
        }
        .onAppear { store.loadCounts() }
    }
    private func sentence(_ run: Run, _ now: Date) -> String {
        switch run.phase {
        case .running: [Format.remaining(run, at: now), run.count].compactMap(\.self).joined(separator: ", ")
        case .waiting: "Queued"
        case .failed: "Failed at \(run.culprit ?? "an unknown step"), \(Format.ago(run.finished ?? run.started, from: now))"
        default: "\(run.phase.spoken) in \(Format.duration(run.elapsed(at: now))), \(Format.ago(run.finished ?? run.started, from: now))"
        }
    }

    private func job(_ job: Job, chosen: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Row(selected: chosen, height: 36) { withAnimation(.snappy(duration: 0.24)) { picked = job.id } } content: {
                Ring([Arc(phase: job.phase, progress: job.phase == .skipped ? 0 : job.progress)], size: 16)
                Text(job.name).foregroundStyle(job.phase == .skipped ? Palette.lichen : Palette.mist).lineLimit(1)
                Spacer(minLength: 8)
                time(job.phase, job.started, job.finished)
            }
            if chosen, !job.steps.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(job.steps.filter { $0.phase != .skipped }) { step in
                        HStack(spacing: 9) {
                            Circle().fill(step.phase == .failed ? Palette.red : step.phase.isActive ? (step.phase == .running ? Palette.blue : Palette.track) : Palette.lichen.opacity(0.6))
                                .frame(width: 5, height: 5).accessibilityLabel(step.phase.spoken)
                            Text(step.name).foregroundStyle(step.phase == .failed ? Palette.red : step.phase == .running ? Palette.mist : Palette.lichen).lineLimit(1)
                            Spacer(minLength: 8)
                            time(step.phase, step.started, step.finished)
                        }
                        .font(.small)
                    }
                }
                .padding(.leading, 18).padding(.trailing, 12).padding(.vertical, 10)
            }
        }
    }

    @ViewBuilder private func time(_ phase: Phase, _ started: Date?, _ finished: Date?) -> some View {
        Group {
            if phase == .running, let started { Text(started, style: .timer) }
            else if phase != .skipped, let started, let finished, finished > started { Text(Format.duration(finished.timeIntervalSince(started))) }
        }
        .font(.small).foregroundStyle(Palette.lichen).monospacedDigit()
    }

    @ViewBuilder private func log(_ job: Job) -> some View {
        if job.phase.isActive { Empty(text: "GitHub shares a job's log once the job has finished") }
        else if job.phase == .skipped { Empty(text: "This job was skipped") }
        else {
            Loaded("log/\(repo)/\(job.id)") { try await store.github().logLines(repo, job: job.id) } content: { TextPane(lines: $0, findError: job.phase == .failed) }
        }
    }
}

struct ReleasePage: View {
    @Environment(Store.self) private var store
    let repo: String, id: Int
    var body: some View {
        Loaded("release/\(repo)/\(id)") { try await store.github().release(repo, id) } content: { release in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text(release.name.flatMap { $0.isEmpty ? nil : $0 } ?? release.tagName).font(.pageTitle).foregroundStyle(Palette.mist)
                    Text("\(repo.repoName) \(release.tagName)\(release.publishedAt.map { ", released \(Format.ago($0))" } ?? "")").font(.small).foregroundStyle(Palette.lichen)
                    Line().padding(.vertical, 10)
                    MarkdownView(source: release.body ?? "", repo: repo)
                }
                .padding(30).frame(maxWidth: 900, alignment: .leading).frame(maxWidth: .infinity)
            }
        }
    }
}
