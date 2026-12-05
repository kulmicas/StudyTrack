# StudyTrack development

- Product rules live in `docs/DECISIONS.md`, one section per topic. When Mico decides something, edit that section in place rather than appending a dated entry. Status and next steps live in `docs/RESUME.md`.
- Keep the app single-owner. Use the Rails authentication concern to protect new routes and derive the actor from authenticated context.
- Put writes in `app/operations/ops/`. Call commands through `.call(actor:, ...)` from controllers and future adapters. Use `owner` for interactive owner requests, `agent:<model>` for agent tool writes, and `client:<name>` derived from the scoped Bearer token for integration writes. Never take the actor from form or tool arguments.
- Keep validation and persistence in the command and domain models. Read and write inside the same SQLite transaction when checking invariants. Use the command helpers to record an `Event` in the same transaction with entity identity and before/after state. Avoid auditing passwords and AI credentials. Use a compensating command for future undo.
- Use `StudyDay` to derive dates and intervals from the owner’s IANA timezone and rollover hour. Use `DayActivity` to clip sessions to the half-open study-day interval. Sum elapsed time before rounding to whole minutes. Use server time for timer start and stop.
- Keep the primary database and Solid adapter tables under `storage/`. Update the schema with migrations and keep new dependencies in the project bundle.
- Use a separate development instance with disposable study data when testing deployments.
- Deployment is the `Dockerfile` plus `docker-compose.yml`, installed with `script/install` (see `docs/self-hosting.md`). Everything persistent lives in the `/rails/storage` volume. Don't add host-specific (PaaS) config or CI that spends GitHub minutes.
- Run `bin/rails test`, `bin/rubocop`, and `bin/brakeman`. Boot with `bin/dev` after `bin/rails db:prepare`.

- Persist the owner's chat in StudyTrack-owned conversations and turns. Use RubyLLM's plain chat API so StudyTrack controls run claims, bounded history, provider switches, and reconnects. Future summaries can point to a covered-through turn while preserving the transcript. Keep provider-native tool messages scoped to a single run and use Events for committed changes.

## UI

- Rails pages use the `foundation` layout or the authenticated `app` shell that wraps it. Build from the Figma Planner design (`docs/design/figma-planner/`).
- Follow `docs/ui-guidelines.md` and use design tokens.
- Run `script/ui_check` after any UI change. It needs Node and Chromium and installs its pinned dependencies from `script/ui/package-lock.json` on the first run. Then look at the screenshots in `tmp/ui/`.
- To show a page to Mico or a reviewer, run `script/ui_screens [state …]` (`script/ui/screens.mjs`). It saves every state as screenfuls at 1440×900, 1024×768 and 390×844, scrolled top to bottom with an 80 px overlap, in `tmp/ui/screens/<state>-<width>-01.png`, `-02.png` and so on. Never send one tall image or only the first screen. Add new states to `STATES` in `screens.mjs`.

## UI foundation

- **Tailwind v4** comes from `tailwindcss-rails` (standalone binary, no Node). The source is `app/assets/tailwind/application.css` (theme and tokens) and it builds to `app/assets/builds/tailwind.css` (git-ignored). `bin/dev` runs the watcher, and `test:prepare`, `assets:precompile` and `script/ui_check` build it. The `foundation` layout links it.
- **Tokens** are shadcn's semantic variables set to StudyTrack values:
  - Surfaces and text: `bg-background` (cool grey canvas), `bg-card` (white), `text-foreground`, `text-muted-foreground`, `bg-primary` (brand blue), `bg-highlight` (yellow), `text-emphasis` (coral), the dark `bg-sidebar` set, and `text-success-ink`, `text-warning-ink` and `text-destructive-ink` for status text on tints.
  - The course palette: `bg-course-N` for fills, `bg-course-N-soft` for backgrounds and `text-course-N-ink` for text, with N from 1 to 8. Ink on soft meets AA. The classes are safelisted because they are built at runtime.
  - The rest: `shadow-card`, `shadow-raised`, `shadow-pop`, `shadow-key` and `shadow-highlight`; the `bg-gradient-*` set; radii (`rounded-xl` for cards); and `duration-fast`, `duration-base` and `duration-slow`.
  - DM Sans (`font-sans`) and Newsreader (`font-display`, for titles, card headings and big numbers) are self-hosted. The values come from the Figma design in `docs/design/figma-planner/` (see DECISIONS). Icons come from `icon("name")`: Lucide, vendored in `app/assets/images/icons/`.
- **Component kit: RubyUI** (`ruby_ui` 1.6, a port of shadcn/ui to Phlex), chosen over hand-porting shadcn to ERB partials or ViewComponent:
  - **Hotwire-native.** Interactivity is plain Stimulus controllers (`app/javascript/controllers/ruby_ui/`) plus pinned importmap packages (`@floating-ui/dom`, `fuse.js`). It needs no React and no bundler.
  - **Owned code.** Like shadcn, the generator copies each component into `app/components/ruby_ui/`, so we theme and fix it in place. The gem is only a development-time generator. Add a component with `bin/rails g ruby_ui:component Name`.
  - **Maintained and complete.** It is actively released and covers every shadcn primitive we need: dialog, sheet, popover, tooltip, dropdown, command (⌘K) and toast. Porting by hand would mean writing and maintaining the accessibility and positioning logic ourselves.
  - **Easy for agents to compose.** In ERB, write `render RubyUI::Button.new(variant: :outline) { "Save" }`. In Phlex components (`Components::Base` includes the kit), write `Button(variant: :outline) { "Save" }` or `Card { CardHeader { CardTitle { "…" } } }`.
  - `app/components/ruby_ui/` is excluded from rubocop to stay close to upstream. Keep our edits to it small, and only for theming or fixes.
- **Charts: Apache ECharts 6.1.0** is vendored at `vendor/javascript/echarts.js` from jsDelivr and pinned with `preload: false`. Render charts with `chart_tag(option, label:, height:)`. The `chart` Stimulus controller loads ECharts lazily and applies our theme from the CSS tokens: font, course palette, grid and tooltip. It also handles resize, reduced motion and Turbo cache and navigation. Options must be JSON, so use string formatters such as `"{value} h"`, never functions. Pair any important chart with a table or text fallback.
