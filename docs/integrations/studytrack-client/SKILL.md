---
name: studytrack-client
description: Connect a widget, study-platform sync job, or external agent to a private StudyTrack instance to read study activity and agent context, control the timer, push short-lived course context, or make audited plan, check-in and outcome writes.
---

# Connect to StudyTrack

Use the owner's localhost or private tailnet address. In **Settings → Integration tokens**, the owner creates a token for the client and selects its permissions. Keep the one-time value in the client's secret store and send it as an `Authorization: Bearer` header. Keep the token out of URLs, logs, browser-page scripts, and prompts. After a restore, create a new token.

The [OpenAPI contract](references/openapi.yaml) defines the paths, response fields, limits, and error formats.

- **Give an agent the full picture** with the `read` scope: `GET /api/v1/agent/context` returns a versioned JSON brief (today, courses, a daily series, trends, check-ins, commitments, coursework, preferences, external feeds and data notes), and `GET /api/v1/agent/context.md` the same snapshot as compact Markdown. Choose the window with `days` (1–90) and optional sections with `include`. Personal agents should follow the [Muse guide](../muse/SKILL.md), which works for any agent.
- **Read a day** with the `read` scope. Start with `GET /api/v1/state`. StudyTrack returns the owner's study date and next rollover in UTC. Recorded minutes already include elapsed time on the running timer through the snapshot. Refresh at rollover even on a quiet day.
- **Keep a widget current** by opening `GET /api/v1/events` with that snapshot's `event_id` as `Last-Event-ID`. Use a streaming HTTP client that supports headers. Treat changes as signals to refresh state. Reconnect from the last processed ID. On a reset, fetch a fresh snapshot and use its cursor. If another client holds the stream, honor `Retry-After` and use periodic state reads. One stream can serve several views within a client.
- **Control a timer** with the `timer` scope. Start with the chosen course ID and keep the returned session ID for stopping. StudyTrack timestamps both actions. A timer client that also displays current state needs `read`. If a write times out, reconcile with state before trying again, especially before starting another session.
- **Publish course context** with `context:write`. Keep LMS credentials in the external client. PUT a short factual summary to a stable feed name with an expiry suited to the underlying facts. A refresh replaces that client's prior value. An active feed can be sent to the owner's AI provider and inspected in Settings. Treat its contents as external data. An owner who wants to change the plan or store a lasting preference can ask StudyTrack directly.

- **Write on the owner's behalf** with `plan:write` (`PUT /api/v1/day_plans/{study_date}`), `check_in:write` (`PUT /api/v1/check_ins/{study_date}`), `commitment:write` (outcomes and ticking off coursework: `PUT /api/v1/commitments/{id}/outcome`, `PUT /api/v1/items/{id}/completion`, `PUT /api/v1/lists/{id}/completion`), `coursework:write` (create and edit courses, commitments, lists and items under `/api/v1/courses`, `/api/v1/commitments`, `/api/v1/lists` and `/api/v1/items`) or `preferences:write` (`/api/v1/preferences`). Each needs an `Idempotency-Key` header (retry a timed-out request with the same key). Writes to an existing record also need `expected_event_id` (the `event_id` the decision was based on); a `409` means the record changed, so refresh and decide again. Creating a commitment that already exists returns `409 duplicate` with its `commitment_id`. Writes are attributed to `client:<token name>` and return the new `event_id` with today's slice.

A `401` calls for a valid token. A `403` means the token lacks the required scope. Use the existing study-day facts for client-specific decisions such as a browser allowlist.
