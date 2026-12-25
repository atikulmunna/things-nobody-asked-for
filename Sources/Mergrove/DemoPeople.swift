import Foundation

struct DemoRelease {
    let repo: String, id: Int, name: String, tag: String
    var kind = ReleaseSummary.Kind.usual
    let age: Double
    var author = DemoFeed.you, files: [(name: String, size: Int, count: Int)] = []
    let text: String
}

/// Who works on the sample's projects, what they are written in, and what has been released.
enum DemoPeople {
    private static func number(_ repo: String) -> Int { repo.utf8.reduce(7) { ($0 &* 31 &+ Int($1)) & 0xFFFF } }

    /// You and those who opened something there, with as many commits as your part leaves for them.
    static func contributors(_ repo: String, _ now: Date) -> [Contributor] {
        let work = DemoFeed.part(repo, now).work, yours = work?.commits ?? 1, isYours = repo.hasPrefix(DemoFeed.you + "/")
        var left = isYours ? yours / 5 : (work?.everyone ?? yours) - yours, people = [Contributor(person: DemoFeed.person(DemoFeed.you), commits: yours)], known: Set = [DemoFeed.you]
        var mates = DemoFeed.threads.filter { $0.repo == repo }.map(\.author).filter { known.insert($0).inserted }
        if mates.isEmpty, !isYours { mates = ["mira-lindqvist", "tomasz-wrona"] }
        for (i, name) in mates.enumerated() where left > 0 {
            let commits = i == mates.count - 1 ? left : (left * 3 + 4) / 5
            people.append(Contributor(person: DemoFeed.person(name), commits: commits)); left -= commits
        }
        return people.sorted { ($0.commits, $1.id) > ($1.commits, $0.id) }
    }
    /// Everybody's weeks, which add up to the commits on the list.
    static func team(_ repo: String, _ now: Date) -> Team {
        Team(contributors(repo, now).map { one in
            let weeks = one.id == DemoFeed.you ? DemoFeed.part(repo, now).work?.weeks ?? [] : DemoFeed.weeks(one.commits, number(repo + one.id), now)
            return Team.Member(person: one.person, weeks: weeks.filter { $0.commits > 0 })
        })
    }
    static func access(_ repo: String, _ now: Date) -> Access {
        let owner = String(repo.split(separator: "/")[0]), mates = contributors(repo, now).map(\.id).filter { $0 != DemoFeed.you && $0 != owner }
        func member(_ name: String, _ role: String) -> Access.Member { Access.Member(person: DemoFeed.person(name), role: role) }
        if owner == DemoFeed.you {
            let asked = repo == "robin-halvard/tidepool" ? [Access.Invitation(id: 1, person: DemoFeed.person("noor-elamine"), role: "Write", sent: now - 190_000, expired: false)] : []
            return Access(members: [member(owner, "Owner")] + mates.filter { $0 != "noor-elamine" }.prefix(1).map { member($0, "Write") }, invitations: asked)
        }
        let first = DemoFeed.repos(now).first { $0.id == repo }?.ownerIsOrganization == true ? mates.prefix(1).map { member($0, "Admin") } : [member(owner, "Owner")]
        return Access(members: first + ([DemoFeed.you] + mates.filter { name in !first.contains { $0.id == name } }).sorted().map { member($0, "Write") })
    }
    static func about(_ repo: String, _ now: Date) -> About {
        let all = releases.filter { $0.repo == repo }, language = DemoFeed.repos(now).first { $0.id == repo }?.language ?? ""
        return About(releases: all.count, latest: (all.first { $0.kind == .latest } ?? all.first).map { summary($0, now) }, languages: languages(language, number(repo)),
                     contributors: contributors(repo, now), members: access(repo, now).members)
    }
    private static func languages(_ main: String, _ seed: Int) -> [LanguageBar.Part] {
        let others = switch main {
        case "Go": [("TypeScript", 90), ("Shell", 48), ("Dockerfile", 21), ("Makefile", 12)]
        case "TypeScript": [("CSS", 140), ("HTML", 36), ("JavaScript", 22)]
        case "Swift": [("Shell", 31), ("Metal", 18)]
        case "Kotlin": [("Swift", 210), ("Java", 60)]
        case "Python": [("Jupyter", 120), ("Shell", 15)]
        case "Rust": [("Python", 64), ("Shell", 20), ("C", 9)]
        case "HTML": [("CSS", 310), ("JavaScript", 80)]
        case "C++": [("CMake", 40), ("C", 85), ("Python", 24)]
        case "Markdown", "": [(String, Int)]()
        default: [("Shell", 25)]
        }
        guard !main.isEmpty, main != "Markdown" else { return [] }
        let sizes = others.map { (name: $0.0, size: $0.1 + seed % 9) }.sorted { $0.size > $1.size }
        return LanguageBar.parts([(name: main, size: 1000 - sizes.reduce(0) { $0 + $1.size })] + sizes, of: 1000)
    }

    static func summary(_ release: DemoRelease, _ now: Date) -> ReleaseSummary {
        ReleaseSummary(id: release.id, name: release.name, tag: release.tag, kind: release.kind, date: now - release.age, author: release.author, files: release.files.count)
    }
    static func page(_ repo: String, _ id: Int, _ now: Date) -> API.Release? {
        releases.first { $0.repo == repo && $0.id == id }.map { release in
            API.Release(name: release.name, tagName: release.tag, body: release.text, publishedAt: release.kind == .draft ? nil : now - release.age, author: nil,
                        assets: release.files.enumerated().map { API.Release.Asset(id: release.id * 100 + $0, name: $1.name, size: $1.size, downloadCount: $1.count) })
        }
    }
    /// Newest first.
    static let releases = [
        DemoRelease(repo: "northwind/atlas-api", id: 35, name: "Atlas 3.5", tag: "v3.5.0", kind: .draft, age: 5_000, text: "- Regions keep their own tiles (#431)\n- Ferries have timetables"),
        DemoRelease(repo: "northwind/atlas-api", id: 34, name: "Atlas 3.4", tag: "v3.4.0", kind: .latest, age: 90_000, author: "mira-lindqvist",
                    files: [("atlas-linux-amd64.tar.gz", 18_420_000, 1204), ("atlas-linux-arm64.tar.gz", 17_260_000, 388), ("atlas-macos-arm64.tar.gz", 17_910_000, 97)], text: """
            Faster maps, and routes that know about stairs.

            ## New

            - **Stairs and ramps**: walking routes can avoid stairs. Send `"avoid": ["stairs"]`.
            - **Sharper tiles** for screens with a high resolution, with `@2x` at the end of the address.
            - A health check at `/v2/health` for your load balancer.

            ## Fixed

            - Routes across the date line went the long way around (#389)
            - Tiles at the North Pole were empty (#392)

            ## Before you update

            Requests without a key now get a 401 instead of a 403.

            | | 3.3 | 3.4 |
            |---|---:|---:|
            | A tile | 58 ms | 41 ms |
            | A route through town | 130 ms | 95 ms |
            """),
        DemoRelease(repo: "northwind/atlas-api", id: 33, name: "Atlas 3.4 beta", tag: "v3.4.0-beta.1", kind: .early, age: 900_000, author: "mira-lindqvist",
                    files: [("atlas-linux-amd64.tar.gz", 18_390_000, 61)], text: "Stairs and ramps, for everyone who wants to try them early."),
        DemoRelease(repo: "northwind/atlas-api", id: 31, name: "Atlas 3.3", tag: "v3.3.0", age: 5_400_000, author: "tomasz-wrona",
                    files: [("atlas-linux-amd64.tar.gz", 18_050_000, 3911), ("atlas-linux-arm64.tar.gz", 16_940_000, 860)], text: "- Bicycle routes prefer quiet streets\n- Half the memory for big regions"),
        DemoRelease(repo: "robin-halvard/tidepool", id: 12, name: "Tidepool 2.1", tag: "v2.1", kind: .latest, age: 420_000, files: [("Tidepool-2.1.dmg", 6_320_000, 842)],
                    text: "- The next high tide at a glance\n- Wind in knots, if you like"),
        DemoRelease(repo: "robin-halvard/tidepool", id: 9, name: "Tidepool 2.0", tag: "v2.0", age: 6_900_000, files: [("Tidepool-2.0.dmg", 6_110_000, 5127)], text: "A new look, and 400 more harbours."),
        DemoRelease(repo: "robin-halvard/tiny-synth", id: 4, name: "1.3", tag: "1.3", kind: .latest, age: 4_800_000, files: [("tiny-synth.zip", 212_000, 9034)], text: "Square waves, by popular demand."),
        DemoRelease(repo: "robin-halvard/knots", id: 7, name: "Knots 1.4", tag: "v1.4", kind: .latest, age: 1_300_000, files: [("knots-1.4.apk", 9_870_000, 1460)], text: "Two new bends and a stopper."),
        DemoRelease(repo: "openshore-data/tide-tables", id: 26, name: "2027 tables", tag: "2027.0", kind: .latest, age: 700_000, author: "lena-stormberg", files: [("tides-2027.csv.gz", 48_200_000, 677)],
                    text: "All 2,400 harbours for the coming year."),
    ]
}
