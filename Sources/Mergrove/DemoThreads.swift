import Foundation

extension DemoFeed {
    private typealias Talk = [(who: String, text: String)]
    private static let robin = you, mira = "mira-lindqvist", tomasz = "tomasz-wrona", ines = "ines-roquette", kofi = "kofi-asantey", lena = "lena-stormberg", noor = "noor-elamine"

    private static func pull(_ number: Int, _ title: String, _ state: ThreadState = .open, by author: String, _ age: Double, _ checks: Phase, _ added: Int, _ removed: Int,
                             _ review: ReviewState, tags: [String] = [], _ text: String, talk: Talk = []) -> DemoThread {
        DemoThread(repo: "", number: number, title: title, isPullRequest: true, state: state, author: author, age: age, tags: tags, text: text, talk: talk, checks: checks, added: added, removed: removed, review: review)
    }
    private static func issue(_ number: Int, _ title: String, _ state: ThreadState = .open, by author: String, _ age: Double, tags: [String] = [], _ text: String, talk: Talk = []) -> DemoThread {
        DemoThread(repo: "", number: number, title: title, isPullRequest: false, state: state, author: author, age: age, tags: tags, text: text, talk: talk)
    }

    /// Every issue and pull request there is, newest first within a repository.
    static let threads: [DemoThread] = all.flatMap { repo, threads in
        threads.map { t in
            // Where the changes are written out, they say how big it is.
            let files = DemoPages.changes["\(repo)#\(t.number)"].map(DemoPages.files)
            return DemoThread(repo: repo, number: t.number, title: t.title, isPullRequest: t.isPullRequest, state: t.state, author: t.author, age: t.age, tags: t.tags, text: t.text, talk: t.talk, checks: t.checks,
                              added: files?.reduce(0) { $0 + $1.additions } ?? t.added, removed: files?.reduce(0) { $0 + $1.deletions } ?? t.removed, review: t.review)
        }.sorted { $0.age < $1.age }
    }

    private static let all: [(String, [DemoThread])] = [
        ("northwind/storefront", storefront), ("northwind/atlas-api", atlas), ("northwind/ledger", ledger), ("robin-halvard/tidepool", tidepool),
        ("robin-halvard/harbor-cam", harborCam), ("robin-halvard/gpx-tidy", gpxTidy), ("robin-halvard/field-notes", fieldNotes), ("robin-halvard/kite-forecast", kiteForecast),
        ("robin-halvard/knots", knots), ("robin-halvard/birdsong", birdsong), ("robin-halvard/inkwell", inkwell), ("northwind/mobile", mobile), ("northwind/search-index", searchIndex), ("northwind/runbooks", runbooks),
        ("northwind/design-tokens", designTokens), ("northwind/infra", infra), ("openshore-data/tide-tables", tideTables), ("openshore-data/harbor-map", harborMap), ("lena-stormberg/stargazer", stargazer),
    ]

    private static let storefront: [DemoThread] = [
        pull(1291, "Show delivery dates before paying", by: tomasz, 1.2, .running, 86, 14, .needed, tags: ["checkout"], "Adds the earliest delivery date under each shipping option, so nobody has to go back to find it."),
        pull(1288, "Move checkout to the new form", by: mira, 2.5, .passed, 0, 0, .needed, tags: ["checkout", "accessibility"], """
            Replaces the three old checkout pages with one form.

            - [x] Addresses are checked while you type, see `AddressField`
            - [x] An empty cart shows the empty cart page instead of an error
            - [x] The Pay button says what you pay
            - [ ] Remove the old pages once this has been live for a week

            In last week's test with 12 people, everyone found the discount field.
            """, talk: [(ines, "Much calmer than before. I went through it with the keyboard only and never got stuck."),
                        (kofi, "Do we still need `legacyTotals` after this? It looks like only the old pages used it."),
                        (mira, "Only the refund page does. I'll remove it together with that one, in #1293.")]),
        pull(1286, "Load product photos when they come into view", by: ines, 7, .passed, 48, 21, .approved, tags: ["speed"], "The product list asked for 40 photos at once. Now it loads what you can see, and the page is ready 1.3 seconds sooner on a slow phone.",
             talk: [(tomasz, "Nice and small. The first row should load right away though, or it flashes."), (ines, "Good catch, the first four do now.")]),
        pull(1284, "Say which field is wrong", by: kofi, 22, .passed, 133, 41, .changesRequested, tags: ["accessibility"], "Every message names its field and says how to fix it, instead of \"invalid input\" at the top.",
             talk: [(ines, "The messages are great. Can the focus move to the first wrong field as well?")]),
        pull(1277, "Sort filters by how often they're used", .draft, by: lena, 52, .failed, 97, 38, .none, "Size and color first, the rest behind \"More\". The numbers come from last month."),
        pull(1273, "Prices in Danish kroner", by: robin, 75, .passed, 64, 9, .approved, tags: ["checkout"], "Prices, shipping and refunds in DKK, with the comma where Danes expect it.", talk: [(mira, "Checked the refund mails too, all good.")]),
        pull(1262, "Update React to 19.3", by: noor, 140, .failed, 212, 187, .needed, tags: ["dependencies"], "One test still fails because of the date picker. An update for it is on its way."),
        pull(1255, "Try view transitions between pages", .draft, by: tomasz, 210, .passed, 31, 4, .none, "Just to see how it feels. Turn it on with `?transitions=1`."),
        pull(1281, "Keep the cart when signing in", .merged, by: mira, 30, .passed, 132, 40, .approved, tags: ["checkout"], "Signing in replaced your cart with the one from your last visit. Now the two are combined.",
             talk: [(robin, "What happens when the same thing is in both?"), (mira, "The larger number wins, so nothing you put in is ever lost.")]),
        pull(1276, "Describe how to run the shop locally", .merged, by: robin, 96, .passed, 58, 3, .approved, tags: ["docs"], "The way to get from a fresh laptop to a working shop, in five commands."),
        pull(1270, "Drop the old cart cookie", .merged, by: ines, 150, .passed, 6, 71, .approved, "Nobody has needed it since the summer."),
        pull(1264, "Serve fonts from our own server", .merged, by: tomasz, 190, .passed, 24, 19, .approved, tags: ["speed"], "One connection less, and nobody else learns who visits the shop."),
        pull(1279, "Checkout on a single page", .closed, by: tomasz, 88, .failed, 560, 210, .none, "An experiment. #1288 does the same with much less code."),
        issue(1290, "Discount field hides behind the keyboard on small phones", by: lena, 9, tags: ["bug", "checkout"], "On a phone with a 4.7 inch screen the keyboard covers the field, and the page doesn't scroll.\n\nSteps:\n\n1. Open the cart\n2. Tap **Add a discount**\n3. The field is gone",
              talk: [(mira, "@robin-halvard you fixed something like this in the address form, do you remember how?")]),
        issue(1283, "Screen readers read the price twice", by: kofi, 26, tags: ["bug", "accessibility"], "The struck out price and the new one are read one after the other, without saying which is which."),
        issue(1274, "Searching for \"t-shirt\" without the hyphen finds nothing", by: ines, 60, tags: ["bug"], "\"tshirt\" and \"t shirt\" are the third and fourth most common searches.", talk: [(noor, "Fixed in the search index, it goes live on Thursday.")]),
        issue(1266, "Remember the last delivery address", by: mira, 120, tags: ["idea"], "Two out of three orders go to the same address as the last one."),
        issue(1251, "The empty cart is a dead end", by: lena, 230, tags: ["idea"], "Show what you looked at last, or at least a way back to the shop."),
        issue(1240, "Checkout loses the address when you go back", by: tomasz, 300, tags: ["bug", "checkout"], "Going back from the payment step empties the address."),
        issue(1212, "Gift wrapping", by: ines, 700, tags: ["idea"], "Asked for 41 times since October."),
    ]

    private static let atlas: [DemoThread] = [
        pull(434, "Answer 304 when a tile hasn't changed", by: kofi, 1.5, .running, 57, 8, .needed, tags: ["speed"], "Sends an `ETag` with every tile. In a day's log, 61% of the answers would have been empty."),
        pull(431, "Cache tile lookups per region", by: robin, 5.5, .running, 0, 0, .approved, tags: ["tiles", "speed"], "One lock for the whole cache made every region wait for the busiest one. Each region now has a cache of its own.\n\n| | Before | After |\n|---|---:|---:|\n| Typical | 41 ms | 12 ms |\n| Slowest 1% | 380 ms | 74 ms |",
             talk: [(kofi, "Lovely numbers. Did you try it with a cold cache?"), (robin, "Yes, that takes 44 ms, about the same as before.")]),
        pull(428, "Drop the v1 routes", by: noor, 30, .passed, 12, 940, .needed, "The last app that used them was updated in November."),
        pull(425, "Read limits from the config file", by: ines, 50, .passed, 71, 33, .approved, "Changing a limit no longer needs a release."),
        pull(419, "Send routes while they're being found", .draft, by: lena, 130, .failed, 304, 92, .none, "The first route shows up after 200 ms, better ones follow."),
        pull(432, "Round coordinates to six places", .merged, by: tomasz, 26, .passed, 18, 11, .approved, "Six places are eleven centimetres, and the answers are a third smaller."),
        pull(424, "Log slow queries with their region", .merged, by: robin, 70, .passed, 39, 6, .approved, "Anything over 250 ms."),
        pull(421, "Ask the map server a second time", .merged, by: kofi, 110, .passed, 44, 12, .approved, "One lost answer in a thousand no longer means an empty square on the map."),
        pull(416, "Share one connection pool", .merged, by: noor, 160, .passed, 65, 120, .approved, "Four pools with ten connections each did less than one with twenty."),
        pull(410, "Try HTTP/3", .closed, by: lena, 260, .failed, 140, 22, .none, "No difference for our users yet. Let's look again next year."),
        issue(402, "Tiles flicker when zooming quickly", by: mira, 48, tags: ["bug", "tiles"], """
            Zooming in and out a few times leaves empty squares for a moment, mostly around Oslo and Bergen.

            It started with 3.4. The log shows the same tile being asked for twice:

            ```
            14:02:11.482 GET /v2/tiles/11/1084/594 200 38ms
            14:02:11.491 GET /v2/tiles/11/1084/594 200 41ms
            ```
            """, talk: [(kofi, "I can see it too. Both requests miss the cache, because the first one hasn't put its answer there yet."),
                        (lena, "Then the second should wait for the first, instead of asking again."),
                        (kofi, "@robin-halvard could this go into #431? You're in that code already.")]),
        issue(433, "Ferry routes ignore the timetable", by: tomasz, 14, tags: ["bug", "routing"], "At night it still suggests the ferry to Nesodden, and tells you to wait six hours."),
        issue(426, "Too many requests during the Monday import", by: noor, 55, tags: ["bug"], "The import asks for 90,000 routes at once and gets a 429 for most of them."),
        issue(420, "Document the elevation endpoint", by: ines, 125, tags: ["docs"], "Three teams asked how it works this month."),
        issue(414, "Cyclists are sent over the motorway bridge", by: lena, 170, tags: ["bug", "routing"], "There is a path right below it."),
        issue(408, "Read PMTiles", by: kofi, 280, tags: ["idea", "tiles"], "One file instead of eleven million small ones."),
        issue(399, "Memory grows until the weekly restart", by: noor, 420, tags: ["bug"], "About 40 MB a day."),
    ]

    private static let ledger: [DemoThread] = [
        pull(101, "Import bank statements as CAMT.053", by: mira, 4, .passed, 388, 27, .needed, tags: ["import"], "All three of our banks offer it, so the old formats can go after this."),
        pull(99, "Lock a month once it's closed", by: tomasz, 20, .passed, 145, 18, .approved, "Nothing can be booked into a closed month. Reopening one is written down with a name and a reason."),
        pull(97, "Round currency at the edge only", by: robin, 26, .failed, 0, 0, .changesRequested, tags: ["rounding"], "Amounts were rounded after every step, and the small differences added up. They're now kept exact and rounded once, when they're shown or sent.\n\nFixes #88.",
             talk: [(tomasz, "This is the right place for it. One thing is missing: a partial refund has to round the *rest*, not the refund.")]),
        pull(92, "Add up balances in the database", .draft, by: noor, 140, .passed, 76, 210, .none, tags: ["speed"], "The yearly report goes from 48 seconds to 2."),
        pull(98, "Show who booked an entry", .merged, by: mira, 24, .passed, 52, 7, .approved, "A name and a time next to every entry."),
        pull(94, "Refuse entries that don't balance", .merged, by: tomasz, 90, .passed, 83, 12, .approved, "The database checks it as well now, not only the app."),
        pull(90, "Move to Swift 6.2", .merged, by: robin, 170, .passed, 119, 134, .approved, tags: ["dependencies"], "No warnings left."),
        issue(88, "Totals differ by one cent on refunds", by: tomasz, 2.2, tags: ["bug", "rounding"], "Refunding 1 of 3 items at 19.99 each leaves the invoice one cent short:\n\n```swift\nlet paid = Money(\"59.97\"), back = paid / 3\nprint(paid - back - back - back)   // 0.01\n```",
              talk: [(mira, "Found 14 of these in November. They're all off by one cent, never more."), (tomasz, "Then it's rounding for sure. @robin-halvard, does #97 cover this?")]),
        issue(100, "Export for the accountant in January", by: mira, 11, tags: ["import"], "She needs everything from 2026 by January 15."),
        issue(95, "Credit notes show a negative tax rate", by: ines, 82, tags: ["bug"], "It says -25%. The amount is right."),
        issue(91, "Undo for an entry you just booked", by: lena, 150, tags: ["idea"], "Within a minute or so, before anybody else has seen it."),
        issue(84, "The report for 2024 takes a minute", by: noor, 330, tags: ["speed"], "All the others take five seconds."),
    ]

    private static let tidepool: [DemoThread] = [
        pull(21, "Show the next high tide", by: lena, 9, .passed, 74, 12, .needed, "Under the temperature, with an arrow that says whether the water is rising.", talk: [(lena, "Not sure about the arrow. Try it for a day?")]),
        pull(20, "Bigger numbers on the small widget", by: robin, 28, .passed, 22, 15, .approved, "Readable from across the room.", talk: [(lena, "I no longer need my glasses.")]),
        pull(18, "Read pressure in hPa", .draft, by: robin, 53, .passed, 0, 0, .none, "The sensor answers in Pascal. Also shows whether the pressure is falling."),
        pull(17, "Refresh the widget after waking", .merged, by: robin, 100, .passed, 9, 2, .none, "It showed last night's weather until the next full hour."),
        pull(15, "Work without a connection for a day", .merged, by: mira, 190, .passed, 118, 30, .approved, "Tides are known long in advance, so keep the next 24 hours."),
        issue(19, "The widget shows yesterday after midnight", by: noor, 36, tags: ["bug"], "It catches up at one o'clock.", talk: [(robin, "It thinks in UTC. I'll have a look this weekend."), (noor, "No hurry, I should be asleep by then anyway.")]),
        issue(16, "Wind in knots", by: lena, 200, tags: ["idea"], "Or a choice between m/s and knots."),
        issue(13, "Fahrenheit", by: kofi, 310, tags: ["idea"], "My parents live in Ohio."),
        issue(9, "Bergen is missing", by: mira, 480, tags: ["bug"], "It rains there so often that you'd notice."),
    ]

    private static let harborCam: [DemoThread] = [
        pull(33, "Skip pictures when it's foggy", by: robin, 13, .passed, 61, 5, .none, "Compares how much detail there is with the picture before. A foggy morning takes 4 MB instead of 300."),
        pull(31, "Keep one picture a minute at night", .merged, by: robin, 60, .passed, 27, 9, .none, "The card was full every ten days."),
        pull(29, "Set the clock before the first picture", .merged, by: kofi, 220, .passed, 34, 3, .approved, "Without a connection the Pi thinks it's 1970."),
        issue(32, "Seagull sits on the camera", by: robin, 40, tags: ["bug"], "Every morning from about six to seven.", talk: [(kofi, "Spikes? Or a second camera for the seagull."), (mira, "Second camera, please.")]),
        issue(27, "Make the video at night, when nobody watches", by: lena, 290, tags: ["idea"], "It takes all four cores for twenty minutes."),
    ]
    private static let gpxTidy: [DemoThread] = [
        pull(46, "Keep the height when simplifying a track", by: noor, 3, .passed, 42, 17, .needed, tags: ["bug"], "Points that lie on a line were removed even when they were on top of a hill.", talk: [(noor, "The test uses my walk from Sunday, 23 km and 900 m up.")]),
        pull(44, "Read tracks without timestamps", .merged, by: robin, 45, .passed, 19, 4, .none, "Some old watches leave them out."),
        issue(45, "Leave out the first and last 200 metres", by: mira, 30, tags: ["idea"], "So a shared track doesn't show where you live."),
        issue(41, "Reads FIT files as empty", by: tomasz, 210, tags: ["bug"], "The file is fine in other programs."),
    ]
    private static let fieldNotes: [DemoThread] = [
        pull(12, "Add a feed", by: mira, 34, .passed, 38, 0, .needed, "So I notice when there's a new post."),
        pull(11, "New post on tide tables", .merged, by: robin, 3.2, .passed, 96, 0, .none, "How the moon, a harbour and a very old formula tell you when to swim."),
        issue(8, "Pictures turn on their side", by: lena, 260, tags: ["bug"], "Only the ones from the old phone."),
    ]
    private static let kiteForecast: [DemoThread] = [
        pull(27, "Mark the hours before sunset", by: robin, 31, .passed, 29, 8, .none, "Wind is no use in the dark."),
        pull(25, "Use the wind at ten metres", .merged, by: robin, 24, .passed, 12, 12, .none, "That's where the kite is."),
        issue(26, "Warn about thunderstorms", by: kofi, 65, tags: ["idea"], "Rather a lot of metal line up there."),
    ]
    private static let knots: [DemoThread] = [
        issue(22, "The bowline is drawn left-handed", by: tomasz, 90, tags: ["bug"], "It holds, but nobody ties it that way."),
        issue(20, "Rope that glows in the dark", by: lena, 350, tags: ["idea"], "For practising in the tent."),
    ]
    private static let birdsong: [DemoThread] = [
        pull(19, "Tell the willow tit from the marsh tit", .merged, by: robin, 175, .passed, 73, 18, .none, "They look the same and only their songs differ, so this is the one it should get right."),
        issue(20, "Thinks my kettle is a robin", by: noor, 140, tags: ["bug"], "Every morning, 94% sure."),
        issue(17, "Work without a connection", by: tomasz, 400, tags: ["idea"], "There's no signal where the good birds are."),
    ]
    private static let inkwell: [DemoThread] = [
        pull(14, "Lock with Touch ID", by: robin, 110, .passed, 88, 6, .none, "Asks once when it opens and after ten minutes away."),
        issue(13, "Show what I wrote a year ago today", by: robin, 180, tags: ["idea"], "Only if there is something."),
    ]
    private static let mobile: [DemoThread] = [
        pull(610, "Scan a parcel with the camera", .merged, by: kofi, 5, .passed, 246, 31, .approved, "Works in the dark with the torch on."),
        pull(612, "Take a signature with a finger", by: ines, 8, .running, 173, 22, .needed, "Saved as lines, not as a picture, so it stays sharp."),
        pull(607, "Keep the route when the phone restarts", by: noor, 47, .passed, 58, 13, .approved, "Twelve couriers lost theirs last month."),
        issue(611, "Can't tap Deliver with gloves on", by: lena, 12, tags: ["bug"], "It's December."),
        issue(604, "Tell the next customer you're ten minutes away", by: mira, 130, tags: ["idea"], "Half of them come to the door too late."),
    ]
    private static let searchIndex: [DemoThread] = [
        pull(208, "Match words with and without a hyphen", .merged, by: noor, 6, .passed, 66, 9, .approved, "t-shirt, tshirt and t shirt now find the same things."),
        pull(209, "Forgive one wrong letter", by: tomasz, 17, .running, 154, 28, .needed, "From five letters on, so \"red\" doesn't find \"bed\"."),
        issue(205, "Building the index needs 9 GB", by: noor, 75, tags: ["speed"], "The machine has eight."),
    ]
    private static let runbooks: [DemoThread] = [
        pull(77, "How to bring back a deleted order", by: ines, 21, .passed, 46, 0, .needed, tags: ["docs"], "Written down while I did it, so every step has been tried once."),
        issue(76, "Who to call when the bank is down?", by: tomasz, 44, tags: ["docs"], "The number on the page belongs to a bakery."),
        issue(71, "Practise a restore before Easter", by: noor, 240, "The last time was in March."),
    ]
    private static let designTokens: [DemoThread] = [
        pull(54, "Name colors by what they're for", by: lena, 37, .passed, 128, 128, .needed, "`text-quiet` instead of `gray-500`."),
        issue(53, "The green is hard to read on white", by: kofi, 95, tags: ["accessibility"], "Its contrast is 2.9 to 1, and it should be 4.5."),
    ]
    private static let infra: [DemoThread] = [
        pull(190, "Turn off test servers at night", by: noor, 58, .passed, 33, 2, .approved, "They sleep when we do. Saves about 400 euros a month."),
        issue(188, "Certificates end on February 3", by: tomasz, 105, "Renewing them worked by itself last time, but let's watch it."),
    ]
    private static let tideTables: [DemoThread] = [
        pull(321, "Update 212 harbours", .merged, by: kofi, 4, .passed, 2_120, 2_120, .approved, "New measurements from the Norwegian and Danish coast."),
        pull(320, "Check every table against last year", by: ines, 19, .passed, 91, 14, .needed, "Finds typing errors before the ferries do."),
        issue(318, "Low tide in Esbjerg is an hour early", by: robin, 62, tags: ["bug"], "Compared it with the harbour's own table for a week.", talk: [(kofi, "Summer time was added twice. Fixed in the next update.")]),
        issue(312, "Predictions for 2028", by: lena, 200, "People plan their holidays early."),
    ]
    private static let harborMap: [DemoThread] = [
        pull(85, "Show depth lines", .merged, by: mira, 84, .passed, 207, 31, .approved, "Every two metres, and every metre where it gets shallow."),
        issue(86, "Which harbours have showers?", by: robin, 70, tags: ["idea"], "Asking after four days at sea."),
    ]
    private static let stargazer: [DemoThread] = [
        pull(40, "Tell planets from stars", by: lena, 160, .passed, 113, 20, .none, "Planets don't twinkle, so these don't either."),
        issue(39, "Turn the screen red at night", by: robin, 220, tags: ["idea"], "So your eyes stay used to the dark."),
    ]
}
