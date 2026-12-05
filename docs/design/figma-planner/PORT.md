# Porting the Figma Planner design (2026-11-30)

The source is `App.tsx` + `index.css`, and the target look is `screens/*.png`. `index.css` is 2,270 lines of rules that override each other. Trust the **screenshots** and `computed-styles.txt`, which hold the effective values, over reading the CSS top to bottom.

The theme is already in `app/assets/tailwind/application.css`. Use only tokens: `bg-sidebar`, `text-sidebar-muted`, `text-sidebar-label`, `bg-sidebar-raised`, `bg-sidebar-accent`, `bg-highlight`, `border-highlight-border`, `bg-highlight-key`, `text-emphasis`, `bg-emphasis-soft`, `border-emphasis-border`, `font-display`, `shadow-key`, `shadow-highlight`, `bg-course-N[-soft|-ink]` and the shadcn set. Use semantic tokens for new styles.

## Guardrails (where we deviate from the export)
- Text is at least **11 px**. Meta and eyebrows: 11 px. Body and controls: 12–14 px. Scale up anything the export sets at 8–10 px and keep the proportions.
- Targets are at least 24 px (the past-due answer buttons are 22 px in the export).
- No fake data. "Alex Morgan" → the owner's name from settings (or nothing). "Spring term" is dropped unless real. "Week 7" only if derivable.
- Real routes and commands only: forms post to existing endpoints. Actor and validation stay server-side as AGENTS.md describes.
- `script/ui_check` must pass, and the screenshots must be compared side by side with `screens/`.

## Map: design → app
| Design | App |
|---|---|
| Sidebar nav Today / Review / Settings | `root`, `progress_path`, `settings_path` |
| Sidebar courses + meta ("PS4 · 3 days") | `Course.active` + next upcoming commitment (`commitments.upcoming.by_cutoff`) → `course_path` |
| Ask StudyTrack (⌘K) + Re-plan today | `agent_chat_path` (open as a RubyUI Sheet on the right, or link) |
| Evening check-in | the check-in flow already on Today (`check_in_agent_chat_path`, `CheckIn`) |
| Date nav ‹ › | previous/next study day if Today supports `?date=`, else render the arrows disabled |
| Ring timer + course select + Pause | `timers_path` POST (start) / `timer_path` DELETE (stop), `StudySession.running`; ring = today's minutes per course from `DayActivity`, centre = running elapsed or total |
| Today's focus (course → items, checkbox) | `@planned_items` grouped by course; checkbox → `item_completion_path` PATCH; "time only" = allocation without items |
| Your study rhythm (stacked week bars) | last 7 study days' minutes per course (`DayActivity` per date); CSS bars like the export are fine |
| Need a nudge? / Choose for me | `what_now_path` POST |
| Self-evaluations (7 key tiles + avg) | `CheckIn` grades (1–5) for the last 7 days; rest day / not yet states |
| Coming up + past-due "Did you hand in…?" | `@commitments`; outcome buttons → `commitment_outcome_path` PATCH |

Things on today's legacy page that the design doesn't show (tomorrow's plan, done outside the plan, allocation editing, check-in form state, the agent's reply after check-in) must stay **reachable**. Put them in a Sheet or Dialog, or in a calm secondary section below the fold. Don't delete them.
