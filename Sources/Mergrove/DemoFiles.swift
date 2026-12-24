import Foundation

extension DemoPages {
    /// The pull requests whose changes are written out.
    static let changes: [String: [(path: String, patch: String)]] = [
        "northwind/storefront#1288": [
            ("src/cart/totals.ts", """
                @@ -1 +1 @@
                 import { money, type Money } from "../money"
                 import type { Cart, Discount } from "./types"
                 
                -// Every page worked this out for itself.
                -export function total(cart: Cart, discount?: Discount) {
                -  let sum = 0
                -  for (const item of cart.items) sum += item.price * item.count
                -  return discount ? sum - sum * discount.rate : sum
                +const FREE_SHIPPING = money(50)
                +
                +/** What the cart costs, line by line, the way the form shows it. */
                +export function totals(cart: Cart, discount?: Discount): Totals {
                +  const items = cart.items.reduce((sum, item) => sum.plus(item.price.times(item.count)), money(0))
                +  const saved = discount ? items.times(discount.rate).rounded() : money(0)
                +  const shipping = items.minus(saved).isAtLeast(FREE_SHIPPING) ? money(0) : cart.shipping
                +  return { items, saved, shipping, total: items.minus(saved).plus(shipping) }
                 }
                """),
            ("src/checkout/AddressField.tsx", """
                @@ -0 +1 @@
                +import { useId, useState } from "react"
                +import { checkAddress, type Address } from "../address"
                +
                +type Props = { value: Address; onChange: (address: Address) => void }
                +
                +/** Checks what you type once you pause, and never while you're still at it. */
                +export function AddressField({ value, onChange }: Props) {
                +  const id = useId()
                +  const [problem, setProblem] = useState<string>()
                +
                +  useAfterPause(400, value, async () => setProblem(await checkAddress(value)))
                +
                +  return (
                +    <div className="field">
                +      <label htmlFor={id}>Street and number</label>
                +      <input
                +        id={id}
                +        value={value.street}
                +        autoComplete="street-address"
                +        aria-invalid={problem !== undefined}
                +        aria-describedby={problem ? `${id}-problem` : undefined}
                +        onChange={(e) => onChange({ ...value, street: e.target.value })}
                +      />
                +      {problem && <p id={`${id}-problem`} className="problem">{problem}</p>}
                +    </div>
                +  )
                +}
                """),
            ("src/checkout/CheckoutForm.tsx", """
                @@ -8 +8 @@ import { submit } from "./submit"
                 export function CheckoutForm({ cart }: { cart: Cart }) {
                   const [form, setForm] = useState(emptyForm)
                -  const [step, setStep] = useState<"address" | "shipping" | "payment">("address")
                -  const sum = total(cart, form.discount)
                +  const { items, saved, shipping, total } = totals(cart, form.discount)
                 
                -  if (step === "address") return <AddressPage form={form} next={() => setStep("shipping")} />
                -  if (step === "shipping") return <ShippingPage form={form} next={() => setStep("payment")} />
                -  return <PaymentPage form={form} total={sum} />
                +  return (
                +    <form onSubmit={(e) => { e.preventDefault(); submit(form) }}>
                +      <AddressField value={form.address} onChange={(address) => setForm({ ...form, address })} />
                +      <ShippingField options={cart.options} value={form.shipping} onChange={(shipping) => setForm({ ...form, shipping })} />
                +      <DiscountField onChange={(discount) => setForm({ ...form, discount })} />
                +      <Summary items={items} saved={saved} shipping={shipping} />
                +      <button className="pay">Pay {total.format()}</button>
                +    </form>
                +  )
                 }
                """),
            ("src/checkout/checkout.css", """
                @@ -14 +14 @@
                 .field input {
                   font: inherit;
                -  border: 1px solid #ccc;
                +  border: 1px solid var(--line);
                   border-radius: 8px;
                 }
                -.step { display: none; }
                -.step.active { display: block; }
                +.field input[aria-invalid="true"] { border-color: var(--problem); }
                +.pay { width: 100%; padding-block: 14px; font-weight: 600; }
                """),
            ("src/checkout/submit.ts", """
                @@ -38 +38 @@ import { loadCart } from "../cart/store"
                 /** Sends the order once, however often you click. */
                 export async function submit(form: Form) {
                   const cart = await loadCart()
                -  if (!cart) return
                -  const answer = await fetch("/api/orders", { method: "POST", body: JSON.stringify({ cart, form }) })
                -  if (answer.ok) location.href = "/thanks"
                +  if (!cart.items.length) return showEmptyCart()
                +
                +  const answer = await post("/api/orders", { cart: cart.id, form }, { once: form.id })
                +  if (!answer.ok) return showProblem(answer.problem, { focus: answer.field })
                +  navigate(`/thanks/${answer.order}`)
                 }
                """),
            ("tests/checkout.spec.ts", """
                @@ -9 +9 @@ import { expect, test } from "@playwright/test"
                +test("pays with the keyboard only", async ({ page }) => {
                +  await page.goto("/checkout")
                +  await page.keyboard.type("Strandgaten 12")
                +  await page.keyboard.press("Tab")
                +  await expect(page.getByRole("button", { name: "Pay €42.50" })).toBeVisible()
                +})
                +
                 test("keeps the address when going back", async ({ page }) => {
                -  test.skip(true, "Loses it, see #1240")
                +  await page.goto("/checkout")
                +  await page.getByLabel("Street and number").fill("Strandgaten 12")
                +  await page.goBack()
                +  await page.goForward()
                +  await expect(page.getByLabel("Street and number")).toHaveValue("Strandgaten 12")
                 })
                """),
        ],
        "northwind/atlas-api#431": [
            ("internal/tiles/cache.go", """
                @@ -9 +9 @@ package tiles
                -// Cache keeps the tiles asked for last.
                +// Cache keeps the tiles asked for last, with one lock per region.
                 type Cache struct {
                -	mu    sync.Mutex
                -	tiles map[Key]Tile
                +	regions sync.Map // Region to *region
                +	size    int
                 }
                 
                -func (c *Cache) Get(k Key) (Tile, bool) {
                -	c.mu.Lock()
                -	defer c.mu.Unlock()
                -	t, ok := c.tiles[k]
                -	return t, ok
                +type region struct {
                +	mu    sync.RWMutex
                +	tiles map[Key]Tile
                +	order *list.List
                +}
                +
                +func (c *Cache) Get(k Key) (Tile, bool) {
                +	r := c.region(k)
                +	r.mu.RLock()
                +	defer r.mu.RUnlock()
                +	t, ok := r.tiles[k]
                +	return t, ok
                 }
                """),
            ("internal/tiles/cache_test.go", """
                @@ -22 +22 @@ func TestGet(t *testing.T) {
                 }
                +
                +func BenchmarkBusyRegion(b *testing.B) {
                +	c := NewCache(4096)
                +	b.RunParallel(func(pb *testing.PB) {
                +		for pb.Next() {
                +			c.Get(Key{Zoom: 11, X: rand.IntN(64), Y: 594})
                +		}
                +	})
                +}
                """),
            ("internal/config/config.go", """
                @@ -31 +31 @@ type Config struct {
                 	Port     int    `yaml:"port"`
                -	CacheMB  int    `yaml:"cache_mb"`
                +	// Tiles kept per region. 4096 is about 60 MB in the busiest one.
                +	RegionTiles int `yaml:"region_tiles"`
                 }
                """),
        ],
        "northwind/ledger#97": [
            ("Sources/Ledger/Money.swift", """
                @@ -3 +3 @@ import Foundation
                 /// An amount in one currency.
                 struct Money: Hashable, Sendable {
                     let amount: Decimal, currency: Currency
                 
                -    static func * (money: Money, factor: Decimal) -> Money {
                -        Money(amount: (money.amount * factor).rounded(money.currency.digits), currency: money.currency)
                -    }
                -    static func / (money: Money, parts: Int) -> Money { money * (1 / Decimal(parts)) }
                +    /// Exact. Round once, when an amount is shown or sent.
                +    static func * (money: Money, factor: Decimal) -> Money { Money(amount: money.amount * factor, currency: money.currency) }
                +    static func / (money: Money, parts: Int) -> Money { Money(amount: money.amount / Decimal(parts), currency: money.currency) }
                +
                +    func rounded() -> Money { Money(amount: amount.rounded(currency.digits), currency: currency) }
                 }
                """),
            ("Sources/Ledger/Refund.swift", """
                @@ -16 +16 @@ struct Refund {
                     /// What is left to pay back.
                     func rest(of paid: Money) -> Money {
                -        (paid - amount.rounded()).rounded()
                +        paid - amount
                     }
                """),
            ("Tests/IntegrationTests/RefundTests.swift", """
                @@ -41 +41 @@ @Suite struct RefundTests {
                +    @Test("Refunding every item one by one leaves nothing")
                +    func oneByOne() async throws {
                +        var invoice = try await Invoice.sample(items: 3, at: "19.99")
                +        for _ in 0..<3 { try await invoice.refund(items: 1) }
                +        #expect(invoice.rest == .zero)
                +    }
                 }
                """),
        ],
        "robin-halvard/tidepool#18": [
            ("Sources/Tidepool/Pressure.swift", """
                @@ -1 +1 @@
                 import Foundation
                 
                 struct Pressure {
                -    let pascal: Double
                -    var text: String { "\\(Int(pascal)) Pa" }
                +    let hectopascal: Double
                +    /// Over the last three hours.
                +    var change = 0.0
                +
                +    init(pascal: Double) { hectopascal = pascal / 100 }
                +    var text: String { "\\(hectopascal.formatted(.number.precision(.fractionLength(0)))) hPa" }
                +    var isFalling: Bool { change < -1 }
                 }
                """),
            ("Sources/Tidepool/WeatherView.swift", """
                @@ -24 +24 @@ struct WeatherView: View {
                         Text(weather.temperature.formatted()).font(.title)
                -        Text(weather.pressure.text)
                +        Label(weather.pressure.text, systemImage: weather.pressure.isFalling ? "arrow.down.right" : "arrow.right")
                +            .foregroundStyle(.secondary)
                """),
        ],
    ]
}

/// Readmes and code to look around in.
enum DemoFiles {
    static let readmes = [
        "northwind/atlas-api": """
            # atlas-api

            Routes and map tiles for everything at Northwind that has a map in it.

            ```mermaid
            flowchart LR
              shop[Storefront] --> api[Atlas]
              couriers[Courier app] --> api
              api --> cache[(Tile cache)]
              api --> maps[Map server]
              cache -. missing .-> maps
            ```

            ## Try it

            ```sh
            go run ./cmd/atlas --config local.yaml
            curl 'localhost:8080/v2/route?from=59.91,10.75&to=60.39,5.32&by=bike'
            ```

            ## What you can ask for

            | Path | Answer | Limit per minute |
            |---|---|---:|
            | `/v2/route` | The best three routes, with the time each takes | 600 |
            | `/v2/tiles/{z}/{x}/{y}` | A map tile | 6,000 |
            | `/v2/elevation` | Height above the sea along a line | 120 |
            | `/v2/health` | Whether everything is up | none |

            ## Before you open a pull request

            - [x] `make test` passes
            - [x] New settings are in `config.example.yaml`
            - [ ] Somebody on the maps team has tried it with real tiles
            """,
        "northwind/storefront": """
            # storefront

            The shop at northwind: products, cart, checkout and orders.

            ## Run it

            ```sh
            pnpm install
            pnpm db:sample      # 200 products and a few orders
            pnpm dev            # http://localhost:3000
            ```

            ## Where things are

            | Folder | What's in it |
            |---|---|
            | `src/cart` | What's in the cart and what it costs |
            | `src/checkout` | The form between the cart and the thank-you page |
            | `src/search` | Search, on top of `search-index` |
            | `tests` | Browser tests, run before every deploy |

            ## Rules we agreed on

            1. Prices are `Money`, never a number.
            2. Every page works with the keyboard alone.
            3. A pull request that makes the shop slower says so.
            """,
        "northwind/ledger": """
            # ledger

            Double-entry bookkeeping. Every entry adds up to zero, and nothing is ever deleted.

            ```swift
            try await ledger.book("Invoice 2026-1187") {
                debit(.receivables, 59.97)
                credit(.sales, 47.98)
                credit(.tax, 11.99)
            }
            ```

            ## Promises

            - Amounts are exact and rounded once, when they're shown or sent.
            - A closed month stays closed.
            - Every change has a name and a time.
            """,
        "robin-halvard/tidepool": """
            # tidepool

            The next high tide, the wind and the weather, in a widget the size of a coaster.

            - Works for 24 hours without a connection
            - Knows 2,400 harbours, thanks to [tide-tables](https://github.com/openshore-data/tide-tables)
            - Uses less than one percent of your battery in a day

            ## Build it

            ```sh
            swift build -c release
            ./install.sh
            ```

            ## Questions people ask

            **Can it wake me up at high tide?** No. The seagulls do that.
            """,
        "robin-halvard/gpx-tidy": """
            # gpx-tidy

            Cleans up a GPS track before you share it: no jumps, no pauses, and a tenth of the size.

            ```sh
            uv tool install gpx-tidy
            gpx-tidy sunday.gpx --hide-home 200m
            ```

            | | Before | After |
            |---|---:|---:|
            | Points | 14,208 | 1,190 |
            | Size | 2.1 MB | 160 KB |
            | Longest jump | 4.2 km | 31 m |
            """,
        "robin-halvard/harbor-cam": """
            # harbor-cam

            One picture a minute of the same bit of sea, and a short film of the day every evening.

            ## What you need

            - A Raspberry Pi 4 or newer with a camera
            - A window with something to look at

            ```sh
            cargo install --path .
            harbor-cam --every 60s --film-at 21:00
            ```
            """,
    ]

    static let sources: [String: [String: String?]] = [
        "northwind/storefront": [
            ".github/workflows/deploy.yml": "name: Deploy\non:\n  push:\n    branches: [main]\n  pull_request:\n\njobs:\n  types:\n    runs-on: ubuntu-latest\n    steps:\n      - uses: actions/checkout@v5\n      - run: pnpm install --frozen-lockfile\n      - run: pnpm tsc --noEmit\n",
            "package.json": "{\n  \"name\": \"storefront\",\n  \"private\": true,\n  \"scripts\": {\n    \"dev\": \"next dev\",\n    \"test\": \"vitest run\",\n    \"db:sample\": \"tsx scripts/sample.ts\"\n  },\n  \"dependencies\": {\n    \"next\": \"^16.1.0\",\n    \"react\": \"^19.2.0\"\n  }\n}\n",
            "src/money.ts": """
                import Big from "big.js"

                /** An exact amount in euros. Rounded only when somebody sees it. */
                export class Money {
                  private constructor(private readonly amount: Big) {}

                  static of(amount: Big | number | string) {
                    return new Money(new Big(amount))
                  }

                  plus(other: Money) { return new Money(this.amount.plus(other.amount)) }
                  minus(other: Money) { return new Money(this.amount.minus(other.amount)) }
                  times(factor: number) { return new Money(this.amount.times(factor)) }
                  isAtLeast(other: Money) { return this.amount.gte(other.amount) }

                  /** "€42.50", or "42,50 €" where people write it that way. */
                  format(locale = "en-IE") {
                    return new Intl.NumberFormat(locale, { style: "currency", currency: "EUR" })
                      .format(Number(this.amount.toFixed(2)))
                  }
                }

                export const money = Money.of
                """,
            "src/cart/store.ts": """
                import { db } from "../db"
                import type { Cart } from "./types"

                /** The cart of this visit. Makes an empty one if there is none yet. */
                export async function loadCart(visit = currentVisit()): Promise<Cart> {
                  const found = await db.cart.findFirst({ where: { visit }, include: { items: true } })
                  return found ?? db.cart.create({ data: { visit }, include: { items: true } })
                }

                /** Signing in brings the carts together. The larger number of each thing wins. */
                export function combine(mine: Cart, visit: Cart): Cart {
                  const items = new Map(mine.items.map((item) => [item.product, item]))
                  for (const item of visit.items) {
                    const known = items.get(item.product)
                    if (!known || known.count < item.count) items.set(item.product, item)
                  }
                  return { ...mine, items: [...items.values()] }
                }
                """,
            "src/cart/types.ts": nil, "src/cart/totals.ts": nil, "src/checkout/CheckoutForm.tsx": nil, "src/checkout/submit.ts": nil, "src/checkout/checkout.css": nil,
            "src/search/SearchField.tsx": nil, "src/search/query.ts": nil, "tests/checkout.spec.ts": nil, "tests/search.spec.ts": nil, "public/logo.svg": nil, "tsconfig.json": nil, "pnpm-lock.yaml": nil,
        ],
        "northwind/atlas-api": [
            "go.mod": "module northwind.dev/atlas\n\ngo 1.26\n\nrequire (\n\tgithub.com/jackc/pgx/v5 v5.8.0\n\tgolang.org/x/sync v0.19.0\n)\n",
            "Dockerfile": "FROM golang:1.26 AS build\nWORKDIR /src\nCOPY . .\nRUN CGO_ENABLED=0 go build -o /atlas ./cmd/atlas\n\nFROM gcr.io/distroless/static\nCOPY --from=build /atlas /atlas\nENTRYPOINT [\"/atlas\"]\n",
            "cmd/atlas/main.go": """
                package main

                import (
                	"context"
                	"log/slog"
                	"net/http"
                	"os/signal"
                	"syscall"
                	"time"

                	"northwind.dev/atlas/internal/config"
                	"northwind.dev/atlas/internal/server"
                )

                func main() {
                	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM, syscall.SIGINT)
                	defer stop()

                	cfg := config.MustLoad()
                	srv := &http.Server{Addr: cfg.Addr(), Handler: server.New(cfg), ReadTimeout: 5 * time.Second}

                	go func() {
                		slog.Info("listening", "addr", srv.Addr)
                		if err := srv.ListenAndServe(); err != http.ErrServerClosed {
                			slog.Error("stopped", "err", err)
                		}
                	}()

                	// Answers that are on their way get ten seconds.
                	<-ctx.Done()
                	last, cancel := context.WithTimeout(context.Background(), 10*time.Second)
                	defer cancel()
                	_ = srv.Shutdown(last)
                }
                """,
            "internal/tiles/cache.go": nil, "internal/tiles/tile.go": nil, "internal/routes/bike.go": nil, "internal/routes/ferry.go": nil, "internal/config/config.go": nil, "internal/server/server.go": nil,
            "config.example.yaml": "port: 8080\nregion_tiles: 4096\nlimits:\n  route: 600\n  tiles: 6000\n  elevation: 120\n", "Makefile": nil, "go.sum": nil,
        ],
        "northwind/ledger": [
            "Package.swift": "// swift-tools-version: 6.2\nimport PackageDescription\n\nlet package = Package(\n    name: \"Ledger\",\n    platforms: [.macOS(.v26)],\n    targets: [\n        .target(name: \"Ledger\"),\n        .testTarget(name: \"LedgerTests\", dependencies: [\"Ledger\"]),\n    ]\n)\n",
            "Sources/Ledger/Entry.swift": """
                import Foundation

                /// Something that happened, as lines that add up to zero.
                struct Entry: Identifiable, Sendable {
                    struct Line: Sendable { let account: Account, amount: Money }
                    let id: UUID, date: Date, text: String
                    let bookedBy: Person
                    let lines: [Line]

                    init(_ text: String, on date: Date, by person: Person, lines: [Line]) throws {
                        let rest = lines.map(\\.amount).sum()
                        guard rest == .zero else { throw LedgerError.doesNotBalance(by: rest) }
                        self.id = UUID(); self.date = date; self.text = text
                        self.bookedBy = person; self.lines = lines
                    }
                }
                """,
            "Sources/Ledger/Money.swift": nil, "Sources/Ledger/Refund.swift": nil, "Sources/Ledger/Ledger.swift": nil, "Tests/LedgerTests/MoneyTests.swift": nil, "Tests/IntegrationTests/RefundTests.swift": nil,
        ],
        "robin-halvard/tidepool": [
            "Package.swift": nil, "install.sh": "#!/bin/zsh\nset -e\nswift build -c release\ncp -R .build/release/Tidepool.app /Applications/\nopen /Applications/Tidepool.app\n",
            "Sources/Tidepool/Tide.swift": """
                import Foundation

                /// High and low water at one harbour.
                struct Tide: Codable {
                    enum Kind: String, Codable { case high, low }
                    let kind: Kind, time: Date, height: Double

                    /// The next one after now, which is what you want to know on the beach.
                    static func next(_ kind: Kind, in tides: [Tide], after now: Date = .now) -> Tide? {
                        tides.filter { $0.kind == kind && $0.time > now }.min { $0.time < $1.time }
                    }
                }

                extension Tide {
                    /// Between two tides the water moves like a cosine: slowly, fast, slowly.
                    static func height(at now: Date, from last: Tide, to next: Tide) -> Double {
                        let share = now.timeIntervalSince(last.time) / next.time.timeIntervalSince(last.time)
                        return last.height + (next.height - last.height) * (1 - cos(.pi * share)) / 2
                    }
                }
                """,
            "Sources/Tidepool/Pressure.swift": nil, "Sources/Tidepool/WeatherView.swift": nil, "Sources/Tidepool/App.swift": nil, "Tests/TidepoolTests/TideTests.swift": nil,
        ],
    ]
}
