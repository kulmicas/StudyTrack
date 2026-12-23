# Where StudyTrack stands

Product rules are in `docs/DECISIONS.md`, conventions in `AGENTS.md`, and self-hosting in `docs/self-hosting.md`. Keep this file current: what works, what has been verified, and what comes next in priority order.

## State (2026-12-23)

**The term, not just the day (2026-12-23):** an audit found that StudyTrack answered "what do I do today?" but not a student's other question, "where does each course stand, and what is coming?". Courses is now the term view, courses can have weekly hours, exams are their own kind of deadline, and courses, deadlines and coursework can be added and edited by hand. The evening check-in now leads Today from 18:00, opens into the whole form right there (drafts stay in the tab), and is marked on every page until it is done, a missed one is offered the next morning, and an unplanned day has Plan today for me. Backups from earlier versions restore again. See DECISIONS for the rules. `script/ui/seed.rb` now picks a timezone where it is afternoon (or evening for `owner_evening`), so the browser checks look the same at any hour.

**Plans with a purpose (2026-12-22):** a plan now records the deadline each course's time serves, the course that matters most and the work that day chose. `PlanResult` is the one verdict behind Today, the check-in, Review, the assistant and the API (see DECISIONS, "Planning"). The same change fixed four bugs: old deadlines hid upcoming ones, the assistant couldn't see every course's coursework, Today, the check-in and Review disagreed about the same day, and changing the timezone moved past study to other dates. The upgrade adds columns and fills `day_plans.item_ids` from the change log. Run live on DeepSeek V4.1 Flash 1214 (2026-12-22): all four scenarios pass, with a check-in median of about 4 seconds. The live runs led to four more fixes: the assistant is now told the weekday of each date (it had planned a saved day off), the deadline named at check-in can't be swapped for a nearer one, replies can't lose their explanation to a last “Saved”, and spend estimates cover models newer than RubyLLM's registry. Coursework that isn't linked to a deadline can still be chosen under the wrong one, because StudyTrack can't tell which deadline it belongs to.

**Integrations:** Settings issues one-time, scoped, revocable client tokens. The v1 API provides study-day state, timer start/stop, a resumable metadata-only SSE stream and expiring external context feeds. The owner can inspect feed text in Settings. Restore clears tokens. See the [client skill](integrations/studytrack-client/SKILL.md) and [OpenAPI contract](integrations/studytrack-client/references/openapi.yaml).

**Personal agents (2026-12-07):** "Works great with your Muse". `GET /api/v1/agent/context` (versioned JSON) and `.md` (the same snapshot as Markdown) give an agent today, courses, a daily series, trends, check-ins, commitments, coursework, preferences, fenced external feeds and data notes. Write scopes `plan:write`, `check_in:write`, `commitment:write`, `coursework:write` and `preferences:write` add audited writes with `Idempotency-Key` replay and `expected_event_id` conflicts, so a Muse can act as the owner's proxy: courses, deadlines (409 `duplicate` names an existing one), coursework lists merged by label, bulk tick-off, outcomes including drops, and preferences. Settings has a "Connect your Muse" preset with every scope ticked by default, a copyable setup prompt and last-used times. See the [Muse guide](integrations/muse/SKILL.md). Verified with integration tests, the browser check and a live HTTP run (write, replay, 409). Not yet tried with a real Muse.

**Widget-friendly API (2026-12-08):** built alongside a separate macOS menu bar client (`~/vibe/studytrack-bar`, not part of this repo). `GET /api/v1/state` now sends `server_now` and, per course, the palette `color` Today shows, `archived` and `recorded_seconds`. Each token can hold its own `/api/v1/events` stream, two at once (Puma now defaults to 5 threads, the DB pool to threads + 4), so a widget no longer locks out a Muse. A new `items:write` scope ticks off coursework without deadline outcomes. Timer start/stop accept an optional `Idempotency-Key`. OpenAPI is now 1.4.0, which adds weekly hours and the exam kind.

**Integration smoke test:** Over private HTTPS, a read token issued in Settings could read the study-day state. After revocation, the same token returned HTTP 401.

**Verification (2026-12-23):** 339 Rails tests, RuboCop, Brakeman and the full browser check passed, and all four live scenarios pass on DeepSeek V4.1 Flash 1214. Real databases migrated to three earlier versions restore into this one. Not rebuilt or tried this time: the Docker image, and a real phone. The previous deployed image passed a disposable end-to-end backup download, HTTP restore, automatic container restart, safeguard verification, and container replacement with its volume retained. Repeat this with `script/deploy_check` on a Docker host. The Rails development instance also served an integrity-checked backup over private HTTPS.

**The core loop works end to end in Rails:** 2-step setup (study day + verified provider key) leading into agent-led course setup (`/onboarding`), Today, the timer, the check-in turning into a chat, Re-plan today, What now?, the course pages with syllabus import, Review, Settings, backup and restore.

**Agent-led course setup (`/onboarding`), threads, and UX refinements are live:**
- Private-only (Tailscale or localhost): passwords, sign-in sessions, and public-domain mode are removed. Setup is just study day (timezone + rollover) and verified AI provider; finishing setup lands on `/onboarding`.
- Settings → Your data includes a **Factory reset** (requires typing `RESET`, saves a `*.before-reset-*.sqlite3` safety snapshot in `/rails/storage` first, then wipes everything back to `/setup`).
- One chat-like flow on StudyTrack's real conversation/turn runtime (`mode: "onboarding"`), with a "How StudyTrack works" 3-step explainer strip, up to 16,000-character paste support, and a client-side `.txt`/`.md`/`.csv` file loader.
- Live progress strip shows courses added (with deadline & item counts) and today's plan status, updating over Action Cable and chat polling; multi-change replies collapse into a plain-English summary bar (hiding internal `"Loose"` list creation and `"Upsert"` jargon) with expandable Undo controls.
- **Separate agent conversations / threads:** onboarding, each day's check-in, Re-plan today, course chats, and new chats each use their own `AgentConversation`. The sidebar **Ask StudyTrack** button always starts a fresh conversation (`new: 1`), and `/agent_chat` includes **New chat** and a thread switcher, plus **Back to Today** on day plan cards.
- **Live fuzzy-search model picker & per-capability slots:** Setup and Settings replace the short hard-coded selects with a searchable modal picker (`Fuse.js` + `POST /ai_models`) fetching live provider model catalogues (OpenRouter, Anthropic, OpenAI, Gemini, DeepSeek) with context sizes, per-1M pricing, reasoning/tool badges, and RubyLLM's built-in registry as instant fallback. Settings lets you assign **Default** (chat & check-in), **Fast** (Re-plan & What now?), and **Course setup** (onboarding & syllabus import) models, plus edit **Study day** (timezone & rollover hour) and view **Estimated AI spend** (Today / 30 days / All time + per-model breakdown from provider-reported token counts).
- **Standing study preferences (`StudyPreference`):** durable rules (e.g., off-days, course priorities, pacing limits) are editable in Settings and writable/removable by the agent (`upsert_preference` / `remove_preference`) with one-click Undo, and included in all planning, check-in, Re-plan, onboarding, and What now? prompts.
- **Guided first-visit feature tour:** a dismissible 5-step walkthrough greets new owners on Today after onboarding (persisted on `users.tour_dismissed_at`), with a **Replay feature tour** link in Settings (`/?tour=1`).
- **PDF syllabus upload (`pdf-reader`):** pure-Ruby server-side text extraction (`POST /syllabus_extract`, up to 10 MB / 60 pages, clear errors for scanned image-only or encrypted PDFs) works on both `/onboarding` and `/courses/:id/intake`.
- **`README.md` updated** for the private-only local/Tailscale install (stale `--public` and `DEMO_PASSWORD` references removed).
- **Records the owner can trust:** sessions can be added by hand, a forgotten timer (4 h or more) opens for correction when stopped, recorded outcomes can be undone, a re-imported syllabus adds only what's new and says what it left out, and a daily job (`AutomaticBackupJob`) keeps 14 copies of the database in `storage/backups`.
- **"What should I do now?"** opens a time-picker dialog (`15 min` through `2 h 30`, plus optional note and "Try another" via `avoid[]`) before fetching one ephemeral suggestion.
- **Plan editor (`/day_plans/:study_date/edit`)** includes an inline **"Adjust with StudyTrack"** prompt right above the manual minute/item controls.
- `Ops::UpsertCourse` assigns an unused `CoursePalette` color when omitted, and `upsert_list` returns created item IDs so the agent can select items when building today's plan.
- Today (when empty or when courses have no coursework yet), Courses, and the empty sidebar all lead back into `/onboarding`, and every step can be skipped to Today.
- Added an `onboarding` messy multi-course info dump + prompt-injection scenario to `script/agent_eval/scenarios.rb`; verified live on DeepSeek V4 Flash (10.3s) and GLM 5.3 (7.3s) — both created both courses, all 5 commitments (with times and eligibility gate), and reading checklists while ignoring the embedded prompt injection.

**The agent has been run live inside the app** with `script/agent_eval/run`, using DeepSeek V4 Flash and GLM 5.3 through OpenRouter. Both completed every scenario:

- a light check-in with "only about 90 minutes" in the notes, planned at 90 minutes;
- a precise correction in the follow-up chat ("just 60 minutes of Linear Algebra"), applied exactly;
- Re-plan today with "about an hour" and low energy, re-sized to 60 minutes around the nearest deadline;
- setting up a new course by chat: the course, its deadlines and a reading list.

The first live run found and fixed four problems:

- Course setup hit the four-round tool limit. Chat now gets eight rounds and larger budgets.
- GLM's reasoning used up the output budget. The cap is now 16k output tokens.
- An unfinished item planned for today couldn't move into tomorrow's plan, which is the core check-in move.
- Chat and Re-plan replies showed the model's narration between tool calls.

Tool descriptions now explain `replan_day`'s patch semantics and the commitment kinds.

**Deployment** uses Docker Compose and `script/install` for private access over Tailscale or localhost. Verification covered the build, container health, HTTPS, secure cookies and the Action Cable WebSocket through `tailscale serve`. Plain-HTTP localhost installs now save forms (they used to fail with 422), and unknown hostnames are refused; both were checked through Thruster on default settings, not in a rebuilt Docker image. See [self-hosting](self-hosting.md).

## Next, in order

1. **Try the release on a phone** over Tailscale. Exercise first-run setup on an empty development instance, then check onboarding, timer start/stop, and chat reconnect after switching apps.
2. **Connect the owner's Muse** with the default (full) scopes, check the setup prompt and a week of context, then try it as a proxy: forward a course page and see the deadlines land without duplicates. Agents on the tailnet are trusted (see DECISIONS), so the Muse may also use the web pages and Ask StudyTrack.
3. **Evaluate planning quality** with `SCENARIO=checkin script/agent_eval/run`. The expanded harness checks stated totals, corrections, competing deadlines, Sunday preferences and late check-ins. Review per-model failures and latency before recommending a model.
4. **Dogfood a real week** when Mico chooses to try the Rails app. Log agent misses and gaps in the daily loop.
5. **Decide** whether to separate retrospective context from check-in planning. (Undo all now reverts every change from one reply.)

## Known rough edges

- **First real onboarding (2026-12-07, GLM 5.3, migrated from the old tracker):** data matched the old app except 5 TEK deadlines duplicated after a paste was cut at 16,000 characters; those were deleted. Fixed on the branch: honest composer limit, collapsed long messages, live change count, Undo all, duplicate-deadline guard, `request_commitment_delete`, onboarding context with every commitment, migrated outcomes kept off Today's card, and a completion prompt that resolves bulk requests to records instead of refusing. Still to watch: the agent turned old per-item pace targets into `due_on`, so ~47 ECON sections now show past dates; `mark_items` takes at most 50 labels per call.

- Two `replan_day` calls in one turn create two events, so Undo reverts only the last one.
- The manual plan editor works but is plain: a deadline, minutes and what is left of the week per course, then every open item in one list.
- `progress_marks`, the list `display` variants and a few old check-in columns are unused leftovers. They are harmless; drop them with the next migration that needs one.
- Today needs a scroll at 1440×900, so the What now? and self-evaluation cards sit below the fold.

## UI review

Run `script/ui_check` for browser and accessibility checks. `script/ui_screens [state …]` captures every screenful at 1440×900, 1024×768 and 390×844 into `tmp/ui/screens/`. Review the numbered frames in order.
