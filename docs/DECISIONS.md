# Decisions

These are the current product decisions, one place per topic. When Mico decides something new, update the relevant section in place.

## What StudyTrack is

- **A study OS for one student.** It plans how many minutes each course gets each study day, tracks real study time, keeps deadlines and other obligations in view, records concrete coursework as done, and holds the owner accountable with a nightly check-in. **It is not a tutor.** It has no lessons, quizzes, drills or learning content.
- **Agent-first.** One StudyTrack-owned agent, running inside the Rails app, does the judgment work: connecting the dots between courses, deadlines, coursework and the owner's day. A lot of this can't be done well with code, as the prototype showed, so prefer inference over rigid computation. **Code owns facts and permissions:** time, dates, totals, completion, revisions, what an ID refers to and the final write.
- **Single owner, self-hosted, BYOK.** One person per instance, with their own AI provider key. There are no tenants, sign-ups or SaaS overhead.
- **The UX decides how you work.** Guided defaults, no power-user settings and no style switchers. If something is off, the owner tells the agent and it adapts.

## Who runs it and how

- **Audience:** someone fairly tech-savvy who can run a few terminal commands, or who can hand a prepared prompt to a coding agent. It doesn't target non-technical users with click-to-deploy hosting.
- **Packaging:** one Docker container plus one volume, installed with `docker compose` from a checkout (`script/install`). The image is built on the owner's machine. Nothing depends on a registry or CI minutes.
- **Access:** private only (Tailscale or localhost). The app listens on `127.0.0.1`, and the owner reaches it over their **Tailscale tailnet** (`tailscale serve` provides HTTPS). Because network access is private to the owner's own devices, StudyTrack has no password, sign-in screen, or public-internet mode. It answers only to localhost, IP addresses, `*.ts.net` names and `STUDYTRACK_HOSTS`, because without a login the owner's own browser is the way in for a malicious website (DNS rebinding). HTTPS follows what the proxy reports, so plain HTTP works on localhost.
- **Everything on the tailnet is trusted, agents included.** The owner's personal agents get real agency: they may use the API, the web pages (including Ask StudyTrack, which can build courses, deadlines and lists), or anything else the owner's devices can reach. Token scopes shape the API, not a security boundary against the owner's own agents. The API covers what the owner does day to day, and stays the preferred path for writes because they're attributed to the client, idempotent and conflict-checked. Never expose StudyTrack publicly: without a login, the tailnet is the boundary.
- No PaaS-specific configuration (Render and Railway were dropped). The guide is `docs/self-hosting.md`. It should later become the website guide, including copy-paste prompts for a coding agent.
- **Ownership protections:** a one-click SQLite backup and restore, a JSON export, a Settings **Factory reset** (requiring `RESET` confirmation and saving a safety snapshot in `/rails/storage` first), and extra confirmation where data could be lost. `SECRET_KEY_BASE` must be kept safe because it encrypts the AI key.

## The agent

- **Setup is agent-led, as agentic as possible while staying convenient.** The owner dumps whatever they have about a course (syllabus text, deadlines, notes), and the agent builds the brief, commitments and coursework lists. It asks only a few focused, optional follow-ups for missing facts or the owner's preferences. There are no CRUD forms. Accepted trade-off: without a working provider, the owner can still track time, tick off work, record outcomes and edit plans, but can't build new structure.
- **First run** verifies the provider and API key, guides the owner through setting up their current courses with the agent (accepting pasted notes, text files, or uploaded PDF syllabi via local server-side text extraction), and lands on Today with a dismissible 5-step feature tour (replayable anytime from Settings). Every step can be skipped and resumed.
- **Standing preferences:** durable owner preferences (such as off-days, course priorities, or pacing limits) live as inspectable `StudyPreference` records editable in Settings and writable/removable by the agent (`upsert_preference`, `remove_preference`) with one-click Undo. Every planning, check-in, Re-plan, and What now? prompt receives them.
- **Autonomy:** the agent applies changes itself. Each change appears under the reply that made it, with Undo, and a reply with several changes also offers Undo all (all or nothing, refused if the owner edited one of its records since). Chat history is the changes log. Only destructive actions, such as archiving a course, dropping a commitment or deleting one, ask for a confirm tap. The agent never alters study sessions or the owner's ratings.
- **The owner's word, resolved to records.** The agent never decides on its own that work was done, but a direct instruction about a described set ("mark everything before today done") is the owner's word: it looks the records up, summarizes what that covers and asks once when it's more than a few or might include unfinished work, then marks them. It checks records before saying what is or isn't overdue. For a cleaner slate it offers honest options: mark finished work, re-date unfinished items, drop abandoned deadlines, delete duplicates.
- **Chat input is never cut silently.** Messages are capped at 16,000 characters; the composer counts near the limit and blocks sending over it with a message, and long messages collapse behind Show all in the thread. A re-sent course updates its existing commitments (same course, title and date is a duplicate the command rejects), and onboarding context lists every commitment on record, resolved ones too.
- **Goals are concrete and checkable.** Items are grounded in real course material, a commitment or something the owner said. The agent never invents fuzzy goals ("understand X", "work on the project") and leaves out vague prep tasks and suggested first steps. When nothing is checkable, the course gets time only. The owner chooses how to spend each course budget.
- **Models:** one provider connection, with models chosen through a live fuzzy-search picker over the provider's own model list (showing context window, per-1M pricing, and reasoning/tool-calling capabilities, falling back to RubyLLM's built-in registry). Three capability slots share the provider key: **Default** (chat and check-ins), **Fast** (optional override for Re-plan today and What now?), and **Course setup** (optional override for onboarding course setup and syllabus import). Any model from the selected provider is accepted and verified with `verify!` before saving. StudyTrack logs provider-reported token counts and estimated USD spend locally for persisted runs (chat, check-ins, Re-plan, onboarding, syllabus import); ephemeral What now? calls remain zero-write and unlogged. Recommend models only after repeated StudyTrack evaluations support it.
- **Chat:** StudyTrack stores conversations and turns itself and calls the provider through RubyLLM's plain chat API, with bounded history. Provider-native tool messages last for a single run. Session notes are context only and never instructions.

## Planning

- **A plan says what a day is for.** For one study day it names the courses that get time, the work chosen for each, the deadline that time serves when there is one, and at most one course that **matters most**. Time is a course's budget, not its goal.
- **One verdict everywhere.** `PlanResult` decides how a day went, and Today, the check-in, Review, the assistant and the API all read it. Nothing else decides whether a plan was kept.
  - A course is **kept** when all of its chosen work is done or its time is spent (give or take a few minutes, never five or more: 59 of 60 is not a miss, but 5 minutes a re-plan added still have to be studied). Finishing early is success, and extra time on one course never covers another.
  - The day is **kept** when the course that matters most was kept. With none marked, every course has to be. Streaks count kept days and skip rest days and unplanned study.
  - A day is judged by the plan **as it stands**, so an honest re-plan is not a failure. The first agreed plan is shown as a fact, never as the measure. Time a re-plan gives after the chosen work is done is judged by time.
  - Work stays with the day that chose it (`DayPlan#item_ids`). Moving unfinished work on never makes the earlier day look finished.
- **What matters most is one course, not a ranking or an order.** The evening answer reaches tomorrow's plan by itself, with its deadline, unless the owner changed the plan since. Today shows it first, the timer offers it first, and What now? and Re-plan protect it.
- **Plans start from what is ahead.** The assistant sees each deadline's days left and how much linked work a day it still needs. That pace comes from the work and the calendar, never from past performance.
- **No schedule.** A plan has no times of day, time blocks, calendar or order through the day, and nothing in the UI may suggest scheduling. An optional schedule mode, ideally fed by calendar APIs, is a later idea. Don't build hooks for it in advance.
- **Sizing is fuzzy and the agent interprets it.** The check-in asks for tomorrow's load, **Light, Medium or Hard**, as a rough intent, not a formula and not a code-enforced ceiling. Re-plan asks roughly how much time is left (about an hour, a couple of hours, most of the day, or not sure). **Anything precise is said in the chat** ("only 90 minutes", "no Chemistry tomorrow"), and a stated amount wins over the rough choice.
- **No planning from past performance.** The agent never sizes or allocates a day from completion rates, grades, recorded minutes or plan reviews. It makes a best-effort plan for that day, and the owner corrects it in chat. Past performance belongs in the retrospective only.
- **The manual plan editor stays** for corrections and for when the assistant is off.

## The daily loop

- **Today** is the home dashboard. It shows the timer, today's focus (course budgets with their selected items), the week's study rhythm, What now?, self-evaluations and upcoming commitments. Items keep their own completion. Today may group related items for readability without creating a second completion state.
- **Timer:** one Start/Stop control with a course dropdown. There are no per-row play buttons, and server time is authoritative. Sessions record elapsed time per course, and session notes are optional and kept out of the timer flow.
- **Check-in:** any time in the evening before the rollover hour, the only related setting. A changed timezone or rollover applies from the next study day, and past days keep the hours they were recorded with. It collects context for planning, not scores:
  - a 1–5 self-grade, kept as the owner's own motivating record and never used as planner input;
  - an optional "how did today go?";
  - what got in the way;
  - tomorrow's load;
  - what matters most;
  - free-text notes for tomorrow.

  The page then turns into a chat. The agent's reply is candid, notices patterns and is never punitive. It plans tomorrow, and the owner fine-tunes in the same conversation.
- **Re-plan today** is a quick shortcut for "my day changed". It takes what changed, roughly how much time is left and an optional note. The agent re-sizes the rest of today, keeping recorded time, finished items and the running timer. The result lands in the chat, where further tweaks happen.
- **What now?** is completely read-only and ephemeral. Nothing is stored, tracked or affected.
- **Review** answers "how am I doing overall?" Its centrepiece is a trend of study hours over time (daily hours, a rolling average and planned time). It offers positive feedback (streaks, recoveries, new highs) next to honest facts (neglected courses, slipping hours), with a headline chosen by deterministic rules. It is display only and doesn't repeat Today's widgets. It never feeds the planner.

## Coursework model

- Course (name, colour, brief) → Lists → Items. An item's `done_on` is its only completion fact, and `planned_on` is a soft date: when unfinished work will be done next.
- Commitments are dated obligations (hand-ins, exams, eligibility) with an outcome: met, missed or dropped. An overdue commitment without an outcome has an unknown outcome, and the owner records it. Dropping keeps the history of real work the owner stopped pursuing; deleting (owner-confirmed, refused while coursework is linked) is only for duplicates and mistakes.
- Past deadlines without an outcome never hide upcoming ones, on Today or in the assistant's context. When a limit leaves records out, the assistant is told how many.
- Today's Coming up shows commitments resolved today as an acknowledgment, except past deadlines entered today with their outcome (an import or migration), which are history.
- Allocations and the day's `DayPlan` are the plan, and Sessions come from the timer. There is no goals table, no picks table, no track kinds and no automatic carry-over.
- Lists render as plain rows (label, what counts as done, source, date). Grids, stages or counters come back only if real use shows they help.

## Visual design

- **The source is Mico's Figma "StudyTrack Planner" design** (`docs/design/figma-planner/`). Port it, don't embed it. Match its layout, hierarchy, colour and rhythm, and deviate only where it breaks our rules: text below 11 px, targets below 24 px, contrast below AA, or fake data.
- Theme: DM Sans with Newsreader for display, a cool grey canvas, white cards, a dark aubergine sidebar, a blue primary, a yellow highlight and a coral emphasis. **No cream or beige.** Courses use the `CoursePalette` colours, the timer button is neutral ink and styles use tokens only.
- No duplicated facts and no filler copy. Prefer instantly readable visualisations.
- Self-grade tiles show numbers only. The word ("Good") appears on hover or focus and in the check-in bubble.
- Desktop first (1440×900), with the phone as its own layout.

## Integrations and extensions

- **Out-of-process, never in-process plugins.** Native widgets (e.g. macOS, Omarchy), browser blockers, study-platform syncers, and external agent workflows live outside StudyTrack and talk to one small, versioned HTTP contract (`/api/v1/`). No plugin runtime or hooks inside Rails.
- **StudyTrack owns study facts; clients own client rules.** The API exposes factual state (day state and rollover boundary, per-course planned and recorded minutes, running timer with `started_at`, and an SSE event stream backed by `Event`) plus audited write endpoints over `Ops::*`. Client policies (such as site-blocking conditions or per-course allowlists) belong strictly in the client.
- **Scoped Bearer tokens and audited actors.** Even over Tailscale or localhost, `/api/v1/*` requires revocable Bearer tokens created in Settings (`read`, `timer`, `context:write`, and the write scopes `items:write` (tick off coursework only, for widgets), `plan:write`, `check_in:write`, `commitment:write`, `coursework:write`, `preferences:write`) to block cross-site requests from untrusted browser tabs and attribute external writes to a `client:<name>` actor in `Event`. Tokens record when they were last used. No scope covers instance-level actions: token management, AI and instance settings, backups, restore or reset.
- **Personal agents read one brief and write through the same commands.** `GET /api/v1/agent/context` (JSON, versioned) and `.md` (Markdown from the same document) give an external agent today, courses, a daily series, trends, check-ins, commitments, coursework, preferences, fenced external feeds and data-quality notes, all capped and without session notes. **The API is the owner's hands for a personal agent:** anything the owner does day to day with courses, commitments (create, edit, outcomes including drops and gates, delete for duplicates), coursework lists and items (create, merge by label, tick off in bulk, archive), plans, check-ins, timers and preferences. Writes reuse `Ops::*` with the same rules as the owner's own changes, require an `Idempotency-Key` (stored responses, 24 h), and require `expected_event_id` when they change an existing record (409 when it changed after the cursor). They return the new cursor with today's slice. A commitment with the same course, date and title is a `409 duplicate` naming the existing one, so a re-forwarded syllabus updates instead of doubling. An integration may record the owner's check-in answers, relayed by their agent, attributed to the client. StudyTrack's own assistant still asks the owner to confirm drops, deletes and archives; an integration acts for the owner directly.
- **"Works great with your Muse" is a preset, not a protocol.** Settings offers a one-click Muse token (`read` + `context:write` always, every other scope ticked by default) and a setup prompt; the API stays agent-neutral. Copy never implies a partnership or endorsement.
- **External platforms stay push-based and untrusted.** StudyTrack never holds third-party LMS credentials, calendar feeds or scrapers, and has no platform-specific (Moodle or similar) sync in core: deadlines arrive by pasting into the agent or through the API. External scripts or agents push bounded, expiring context feeds that are inspectable by the owner and fenced as read-only untrusted data in agent prompts, never instructions.
- **OpenAPI 3.1 + Agent Skills (`SKILL.md`), not MCP in core.** Pair a machine-readable OpenAPI 3.1 spec (endpoints, schemas, auth, SSE events) with an Agent Skill (`SKILL.md`) covering workflows, auth setup, and StudyTrack's product rules. Both complement each other cleanly and avoid maintaining a separate MCP server inside Rails.

## Working on StudyTrack

- **Design ownership:** creativity-heavy UI and branding go to Claude or GPT. Weaker models' UI work needs adversarial review and a bug sweep.
- **Live LLM tests** use only cheap models through OpenRouter (`~/.config/studytrack/openrouter.key`, outside the repo; never commit, print or log it). The default is DeepSeek V4.1 Flash 1214 (`deepseek/deepseek-v4.1-flash-1214`). CI and the test suite use the fake provider.
- **Later, optional and independent of the core:** external connectors (Moodle, Sisu, Anki), native widgets/blockers, and a schedule mode. Integration clients use the v1 contract and skill in `docs/integrations/studytrack-client/`.
