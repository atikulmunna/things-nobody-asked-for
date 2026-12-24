import Foundation

/// What the steps of the sample's workflows print, as GitHub sends it.
enum DemoLogs {
    static func step(_ name: String, _ language: String, repo: String, failed: Bool) -> String {
        func run(_ command: String, _ lines: String) -> String { "##[group]Run \(command)\nshell: /bin/bash -e {0}\n##[endgroup]\n\(lines)" }
        if name == "Check out code" {
            return run("actions/checkout@v5", "Syncing repository: \(repo)\nFetching the repository\n[command]/usr/bin/git fetch --depth=1 origin +refs/heads/main\nHEAD is now at 4be19c0 Merge pull request")
        }
        if failed, let text = failures["\(language) \(name)"] { return text }
        switch (language, name) {
        case ("Swift", "Compile"): return run("swift build --build-tests", "Building for debugging...\n[1/9] Write sources\n[4/9] Emitting module Ledger\n[7/9] Compiling Ledger Money.swift\n[8/9] Compiling LedgerTests RefundTests.swift\nBuild complete! (38.62s)")
        case ("Swift", "Unit tests"): return run("swift test --skip IntegrationTests", """
            ◇ Test run started.
            ✔ Suite MoneyTests passed after 0.004 seconds.
            ✔ Suite EntryTests passed after 0.011 seconds.
            ✔ Suite TaxTests passed after 0.006 seconds.
            ✔ Test run with 212 tests in 19 suites passed after 0.918 seconds.
            """)
        case ("Go", "Unit tests"): return run("go test -race ./...", """
            ok      northwind.dev/atlas/internal/tiles      1.284s
            ok      northwind.dev/atlas/internal/routes     3.907s
            ok      northwind.dev/atlas/internal/limits     0.412s
            ok      northwind.dev/atlas/cmd/atlas           0.733s
            """)
        case ("Go", "Integration tests"): return run("go test -tags=integration ./test/...", "Waiting for the map server ... ready after 2.1s\nok      northwind.dev/atlas/test/routes 11.52s\nok      northwind.dev/atlas/test/tiles  8.04s")
        case ("TypeScript", "Unit tests"): return run("pnpm test", """
             ✓ src/cart/totals.test.ts (14 tests) 31ms
             ✓ src/checkout/submit.test.ts (22 tests) 118ms
             ✓ src/checkout/AddressField.test.tsx (17 tests) 402ms
             ✓ src/money.test.ts (41 tests) 19ms

             Test Files  38 passed (38)
                  Tests  361 passed (361)
               Duration  6.48s
            """)
        case (_, "Browser tests"): return run("pnpm playwright test", "Running 48 tests using 4 workers\n  ✓  checkout.spec.ts:12 › pays with the keyboard only (4.1s)\n  ✓  checkout.spec.ts:38 › keeps the address when going back (3.6s)\n  ✓  search.spec.ts:9 › finds a t-shirt (1.2s)\n\n  48 passed (57.3s)")
        case (_, "Type check"): return run("pnpm tsc --noEmit", "No errors found")
        case (_, "Start the shop"): return run("pnpm start &", "  ▲ Ready on http://localhost:3000 in 2.4s")
        case (_, "Install packages"):
            return language == "Go" ? run("go mod download", "go: downloading golang.org/x/sync v0.19.0\ngo: downloading github.com/jackc/pgx/v5 v5.8.0")
                : run("pnpm install --frozen-lockfile", "Lockfile is up to date, resolution step is skipped\nPackages: +912\nDone in 18.7s")
        case (_, "Lint"): return run("make lint", "Checked 184 files, nothing to fix")
        case (_, "Compile"): return run("make release", "Compiling 184 files\nLinking\nFinished in 13.2s")
        case (_, "Unit tests"): return run("make test", "128 passed, 0 failed, 2 skipped in 14.71s")
        case (_, "Integration tests"): return run("make test-integration", "17 passed, 0 failed in 20.18s")
        case (_, "Start a database"): return run("docker compose up -d --wait database", " Container database  Started\n Container database  Healthy")
        case (_, "Migrate up and down"): return run("make migrate-check", "Applied 41 migrations\nReverted 41 migrations\nThe schema is the same as before")
        case (_, "Build pages"): return run("make site", "Built 214 pages in 36.4s\nOptimized 91 pictures")
        case (_, "Publish"): return run("make publish", "Uploaded 23 changed files\nLive now")
        case (_, "Upload build"): return run("actions/upload-artifact@v5", "With the provided path, there will be 1 file uploaded\nArtifact build has been successfully uploaded")
        default: return run("make", "Done")
        }
    }

    private static let failures = [
        "Swift Integration tests": """
            ##[group]Run swift test --filter IntegrationTests
            shell: /bin/bash -e {0}
            env:
              DATABASE_URL: postgres://ledger@localhost/ledger_test
            ##[endgroup]
            ◇ Test run started.
            ◇ Suite RefundTests started.
            ✔ Test "A full refund empties the invoice" passed after 0.214 seconds.
            ✔ Test "Two refunds can't exceed what was paid" passed after 0.187 seconds.
            ##[error]✘ Test "Refunding every item one by one leaves nothing" recorded an issue at RefundTests.swift:48:9: Expectation failed: (invoice.rest → 0.01) == (Money.zero → 0.00)
            ↳ 3 items at 19.99, refunded one after the other
            ##[error]✘ Suite RefundTests failed after 0.655 seconds with 1 issue.
            ✔ Suite BankImportTests passed after 1.302 seconds.
            ✔ Suite MonthEndTests passed after 2.041 seconds.
            ✔ Suite ReportTests passed after 4.418 seconds.
            ##[error]✘ Test run with 37 tests in 4 suites failed after 8.416 seconds with 1 issue.
            """,
        "TypeScript Browser tests": """
            ##[group]Run pnpm playwright test
            shell: /bin/bash -e {0}
            ##[endgroup]
            Running 48 tests using 4 workers
              ✓  checkout.spec.ts:12 › pays with the keyboard only (4.1s)
            ##[error]  ✘  filters.spec.ts:27 › finds a filter by its name (30.0s)
                Timed out waiting for getByRole('button', { name: 'More' })
              ✓  search.spec.ts:9 › finds a t-shirt (1.2s)

              1 failed, 47 passed (1.4m)
            """,
        "Go Integration tests": """
            ##[group]Run go test -tags=integration ./test/...
            shell: /bin/bash -e {0}
            ##[endgroup]
            Waiting for the map server ... ready after 2.3s
            ok      northwind.dev/atlas/test/tiles  8.11s
            --- FAIL: TestRouteAcrossTheFjord (5.00s)
            ##[error]    routes_test.go:88: no answer after 5s, want a first route after 200ms
            FAIL    northwind.dev/atlas/test/routes 14.27s
            """,
    ]
}
