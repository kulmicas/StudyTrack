# UI guidelines

Every UI change must pass this checklist and `script/ui_check`.

## Composition

- [ ] Compose pages from the Figma Planner design. Use RubyUI and Tailwind tokens in the foundation layout or the authenticated app shell. See AGENTS.md for the UI foundation.
- [ ] Use the semantic tokens in `app/assets/tailwind/application.css` for colors, shadows, radii and motion. Use `CoursePalette` for course colors.

## Layout: no overlap, no overflow
- [ ] Use flex or grid with `gap` for layout. Don't use absolute positioning for content, negative margins, or fixed heights on text containers.
- [ ] Every flex/grid child that holds text gets `min-width: 0`. Long names either wrap (prose) or truncate with an ellipsis (single-line titles in rows). Test with "History of Architecture and Urban Form in Northern Europe".
- [ ] Use the Tailwind spacing scale. Use one spacing step between related items and a bigger one between groups.
- [ ] Design mobile first. Check for horizontal scrolling at 375 and 1280 px. Let rows reflow at narrow widths.
- [ ] Keep content reachable around fixed or sticky app controls. Mount fixed overlays outside ancestors with `backdrop-filter`, `transform` or `filter`, which may constrain their positioning.

## Type
- [ ] Use DM Sans for body text and controls, with Newsreader for titles, card headings and large numbers.
- [ ] Numbers that change (timers, minutes) use `tabular-nums`.
- [ ] Use one `h1` per page and keep heading levels in order.

## Interaction and accessibility
- [ ] Tap targets are ≥44×44px on touch and ≥24px on desktop.
- [ ] Every control has a visible focus state. Use the foundation focus ring or an equivalent visible indicator.
- [ ] Text contrast is ≥4.5:1 (≥3:1 for large text and icons).
- [ ] Icon-only buttons need an `aria-label`. Decorative icons are `aria-hidden` (the default of `icon`). Use form labels, not placeholders, as labels.
- [ ] Use `button_to`/`<button>` for actions and links for navigation. Keep existing test hooks (`role="timer"`, `role="alert"`, `.allocations`, `.sessions`).
- [ ] Use the foundation duration tokens for motion and respect `prefers-reduced-motion`.

## Icons
- [ ] Use Lucide only, via `icon("name")`. To add one, copy the SVG from `lucide-static` into `app/assets/images/icons/`. Don't use emoji as icons, mix icon sets, or use filled-vs-outline variants. Sizes are 16 / 18 / 24.

## States and copy
- [ ] Every list has an empty state with an icon, a one-line title, a one-sentence hint and at most one action.
- [ ] Show errors in an alert or next to the relevant field. Keep success feedback short.
- [ ] Copy is warm, short and specific, in sentence case and second person: "No sessions yet today." Skip exclamation marks, blame, "Oops" and jargon. The agent's voice is plain: "Moved 30 min of Econ to Saturday."
- [ ] Show destructive agent requests with confirmation controls under the reply that requested them. Show committed chat changes under the reply with Undo.

## Anti-patterns (instant rejection)
Gradient blobs, glassmorphism everywhere, random shadows, mixed radii, emoji icons, centered body text in lists, more than one primary button per view, grey text on tinted backgrounds below contrast, and cards inside cards inside cards.

## Verify
1. Run `script/ui_check` (or `script/ui_check today` to select pages). It uses a throwaway seeded database and checks the setup wizard, sign-in, Today, Ask StudyTrack, check-in, plan and session editing, courses, Settings and Review at 375×812 and 1280×800. It fails on HTTP errors, JS errors, horizontal scroll, overlapping interactive elements, content drawn under a fixed or sticky bar (top bars checked at scroll 0, the tab bar at page end), overflowing or clipped text, small tap targets, and serious or critical axe-core violations.
2. **Look at the screenshots** in the run's output directory. Use `script/ui_screens` for review galleries at 1440×900, 1024×768 and 390×844.

The default port `3999` uses `storage/ui_check.sqlite3`, `tmp/pids/ui_check.pid`, `log/ui_check-server.log` and `tmp/ui/`. For concurrent runs, set a distinct port for each, for example `UI_CHECK_PORT=3981 script/ui_check today`. Port `3981` uses `storage/ui-3981-ui_check.sqlite3`, `tmp/pids/ui_check-3981.pid`, `log/ui_check-server-3981.log` and `tmp/ui/3981/`. Each run resets its own fixtures and screenshot PNGs.
