import SwiftUI

/// Somebody whose commits are on the main branch.
struct Contributor: Identifiable, Equatable, Sendable {
    let person: Person, commits: Int
    var id: String { person.login }
}

/// Who can open a repository, and who has been asked to join.
struct Access: Equatable, Sendable {
    struct Member: Identifiable, Equatable, Sendable {
        let person: Person, role: String
        /// Added to this repository, instead of having access through an organization.
        var isDirect = true
        var id: String { person.login }
    }
    struct Invitation: Identifiable, Equatable, Sendable { let id: Int, person: Person?, role: String, sent: Date?, expired: Bool }
    var members: [Member] = [], invitations: [Invitation] = []

    /// GitHub has older words for some of them.
    static func spoken(_ role: String) -> String { switch role { case "push": "Write"; case "pull": "Read"; default: role.prefix(1).uppercased() + role.dropFirst() } }
    /// Only names that GitHub could have given out, because it becomes part of an address.
    static func login(_ typed: String) -> String? {
        let name = typed.trimmingCharacters(in: .whitespaces).trimmingPrefix("@")
        return name.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9_-]{0,38}/).map { String($0.0) }
    }
}

extension API {
    struct Committer: Decodable, Sendable { let login: String?, avatarUrl: String?, contributions: Int }
    struct Member: Decodable, Sendable { let login: String, avatarUrl: String?, roleName: String? }
    struct Invitation: Decodable, Sendable { let id: Int, invitee: Actor?, permissions: String?, createdAt: Date?, expired: Bool? }
    /// As small as it's shown.
    static func picture(_ address: String?) -> URL? { address.flatMap { URL(string: $0 + ($0.contains("?") ? "&" : "?") + "s=64") } }
}

extension GitHubClient {
    nonisolated func contributors(_ repo: String, count: Int = 0) async throws -> Listing<Contributor> {
        var list = Listing<Contributor>(), page = 1
        repeat {
            let found: [API.Committer] = try await getWhenReady("repos/\(repo)/contributors?per_page=100&page=\(page)") ?? []
            list.add(found.compactMap { one in one.login.map { Contributor(person: Person(login: $0, avatar: API.picture(one.avatarUrl)), commits: one.contributions) } }, total: nil)
            list.hasMore = found.count == 100
            page += 1
        } while list.hasMore && list.count < count
        return list
    }
    /// GitHub tells it only to people who can change the repository, and the invitations only to those who manage it.
    nonisolated func access(_ repo: String, manages: Bool) async throws -> Access {
        async let everyone = members(repo, "all")
        async let direct = manages ? members(repo, "direct") : []
        async let invited: [API.Invitation] = manages ? get("repos/\(repo)/invitations?per_page=100") : []
        let owner = repo.split(separator: "/").first.map(String.init), known = Set(try await direct.map(\.login)), ranks = ["Owner", "Admin", "Maintain", "Write", "Triage", "Read"]
        func rank(_ role: String) -> Int { ranks.firstIndex(of: role) ?? ranks.count }
        return Access(members: try await everyone.map { Access.Member(person: Person(login: $0.login, avatar: API.picture($0.avatarUrl)), role: $0.login == owner ? "Owner" : Access.spoken($0.roleName ?? "read"), isDirect: known.contains($0.login)) }
                        .sorted { (rank($0.role), $0.id.lowercased()) < (rank($1.role), $1.id.lowercased()) },
                      invitations: try await invited.map { Access.Invitation(id: $0.id, person: $0.invitee.map { Person(login: $0.login, avatar: API.picture($0.avatarUrl)) }, role: Access.spoken($0.permissions ?? "read"), sent: $0.createdAt, expired: $0.expired ?? false) })
    }
    private nonisolated func members(_ repo: String, _ kind: String) async throws -> [API.Member] {
        var all: [API.Member] = []
        for page in 1...10 {
            let found: [API.Member] = try await get("repos/\(repo)/collaborators?affiliation=\(kind)&per_page=100&page=\(page)")
            all += found
            if found.count < 100 { break }
        }
        return all
    }
}

private struct PersonLine: View {
    let person: Person?, detail: String?
    var body: some View {
        Avatar(person: person, size: 26)
        Text(person?.login ?? "Someone by email").foregroundStyle(Palette.mist).lineLimit(1)
        if let detail { Text(detail).font(.small).foregroundStyle(Palette.lichen).lineLimit(1) }
        Spacer(minLength: 12)
    }
}

struct ContributorRow: View {
    @Environment(\.openURL) private var openURL
    let contributor: Contributor, most: Int
    var body: some View {
        Row(height: 44) { if let page = contributor.person.page { openURL(page) } } content: {
            PersonLine(person: contributor.person, detail: nil)
            Capsule().fill(Palette.blue).frame(width: max(3, 150 * Double(contributor.commits) / Double(max(most, 1))), height: 3).frame(width: 150, alignment: .leading).accessibilityHidden(true)
            Text("\(contributor.commits.formatted()) commit\(contributor.commits == 1 ? "" : "s")").font(.small).foregroundStyle(Palette.lichen).monospacedDigit().frame(width: 104, alignment: .trailing)
        }
        .help("Show \(contributor.id) on GitHub")
    }
}

/// Who has access. If you manage the repository you can invite somebody and take access away again.
struct AccessList: View {
    @Environment(Store.self) private var store
    @Environment(\.openURL) private var openURL
    let repo: Repo
    @State private var leaving: Access.Member?
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Collaborators").font(.strong13).foregroundStyle(Palette.mist)
                Spacer()
                if repo.canManage { InviteButton(repo: repo) }
            }
            .frame(height: 28).padding(.horizontal, 12)
            if let problem { Text(problem).font(.small).foregroundStyle(Palette.red).padding(.horizontal, 12) }
            Loaded("access/\(repo.id)") { try await store.github().access(repo.id, manages: repo.canManage) } content: { access in
                LazyVStack(spacing: 1) {
                    ForEach(access.members) { member in
                        line(member.person, nil, member.role, remove: repo.canManage && member.isDirect && member.role != "Owner" && member.id != store.account.name ? { leaving = member } : nil, help: "Remove \(member.id)")
                    }
                    ForEach(access.invitations) { invitation in
                        line(invitation.person, invitation.expired ? "Invitation expired" : "Invited\(invitation.sent.map { " \(Format.ago($0))" } ?? "")", invitation.role,
                             remove: { send(.cancelInvitation(repo.id, invitation.id), "Took back the invitation to \(repo.name)") }, help: "Take back the invitation")
                    }
                }
            }
        }
        .confirmationDialog("Remove \(leaving?.id ?? "") from \(repo.name)?", isPresented: Binding { leaving != nil } set: { if !$0 { leaving = nil } }, titleVisibility: .visible, presenting: leaving) { member in
            Button("Remove", role: .destructive) { send(.removeCollaborator(repo.id, member.id), "Removed \(member.id) from \(repo.name)") }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text(repo.isPrivate ? "They can't open the repository anymore, and GitHub deletes their forks of it." : "They can't change the repository anymore.") }
    }

    private func line(_ person: Person?, _ detail: String?, _ role: String, remove: (() -> Void)?, help: String) -> some View {
        HStack(spacing: 2) {
            Row(height: 44) { if let page = person?.page { openURL(page) } } content: {
                PersonLine(person: person, detail: detail)
                Text(role).font(.small).foregroundStyle(Palette.lichen)
            }
            // As wide without a button, so that the roles line up.
            ZStack {
                if let remove {
                    Button(help, systemImage: "xmark", action: remove).labelStyle(.iconOnly).buttonStyle(.plain).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Palette.lichen)
                        .frame(width: 32, height: 32).contentShape(.rect).help(help)
                }
            }
            .frame(width: repo.canManage ? 32 : 0)
        }
    }
    private func send(_ change: Change, _ done: String) {
        problem = nil
        Task {
            problem = await store.apply(change)
            if problem == nil { store.say(done) }
        }
    }
}

struct InviteButton: View {
    @Environment(Store.self) private var store
    let repo: Repo
    @State private var isOpen = false
    var body: some View {
        Button("Invite") { isOpen.toggle() }.buttonStyle(Solid())
            .popover(isPresented: $isOpen, arrowEdge: .bottom) { InviteForm(repo: repo) { isOpen = false }.environment(store) }
    }
}

/// Asks for a name on GitHub and sends an invitation.
struct InviteForm: View {
    @Environment(Store.self) private var store
    let repo: Repo
    let done: () -> Void
    @State private var typed = ""
    @State private var role = "push"
    @State private var busy = false
    @State private var problem: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Name on GitHub", text: $typed).textFieldStyle(.plain).font(.body13).focused($focused).onSubmit(send)
                .padding(.horizontal, 12).frame(height: 32).background(Palette.raised, in: .rect(cornerRadius: 8))
            // In a person's own repository there is only one kind of collaborator.
            if repo.ownerIsOrganization {
                Picker("Role", selection: $role) { ForEach(["pull", "triage", "push", "maintain", "admin"], id: \.self) { Text(Access.spoken($0)).tag($0) } }.font(.body13).fixedSize()
            }
            Text(problem ?? "GitHub sends them an invitation by email. They have access to \(repo.name) once they accept it.").font(.small).foregroundStyle(problem == nil ? Palette.lichen : Palette.red)
                .fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); Button("Send invitation", action: send).buttonStyle(Solid(primary: true)).disabled(busy || Access.login(typed) == nil) }
        }
        .padding(16).frame(width: 300).onAppear { focused = true }
    }
    private func send() {
        guard !busy, let login = Access.login(typed) else { return }
        busy = true; problem = nil
        Task {
            problem = await store.apply(.invite(repo.id, login, role: role))
            if problem == "GitHub said no: Not Found" { problem = "Nobody on GitHub has that name" }
            if problem == nil { done(); store.say("Invited \(login) to \(repo.name)") }
            busy = false
        }
    }
}
