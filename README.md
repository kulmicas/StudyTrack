# StudyTrack

StudyTrack is a private, self-hosted study planner for one student, built around an AI agent. Paste a syllabus, Moodle page, or rough notes and it builds your courses, deadlines, and checkable coursework. Each evening’s check-in plans tomorrow as per-course time budgets plus concrete work (never a rigid calendar or time-blocker), and you adjust in chat. Track study time with the in-browser timer.

**What it isn’t:** not a tutor, not a quiz app, not a calendar, and not a SaaS. It runs privately on your own machine or VPS over Tailscale (no passwords, no public internet exposure) with your own AI API key (OpenRouter, Anthropic, OpenAI, Gemini, or DeepSeek). Without a working provider you can still track time, tick off work, and edit plans by hand.

## Try it locally

Clone or download this repository, then run this command from its root.

```sh
script/install
```

The first Docker build takes a few minutes. Once running, open `http://localhost:3000`.

## Self-host privately (phone + laptop over Tailscale)

StudyTrack is one Docker container with one SQLite volume. Reach it privately with HTTPS from your phone and laptop over your own [Tailscale](https://tailscale.com) tailnet. From the repository root, run:

```sh
script/install --tailscale
```

The full guide is in [docs/self-hosting.md](docs/self-hosting.md) — including requirements, updates, backups and restore, troubleshooting, and a copy-paste prompt you can hand to a coding agent.

## Connect an external app

Create a scoped token in Settings to read the current study day, follow activity changes, control the timer, or send expiring course context. Widget and connector authors can use the [client skill](docs/integrations/studytrack-client/SKILL.md) and its [OpenAPI contract](docs/integrations/studytrack-client/references/openapi.yaml).

## Develop

Install Ruby 3.4.13 and Bundler 4.1.1, then run:

```sh
gem install bundler -v 4.1.1
bundle config set --local path vendor/bundle
bundle install
bin/rails db:prepare
bin/dev
```

Open `http://localhost:3000` and complete setup. SQLite lives under `storage/`. Set a stable `SECRET_KEY_BASE` if you keep real AI settings in development. On a fresh database, `DEMO=1 bin/rails db:seed` loads demo data.

Before handing off a change, run:

```sh
bin/rails test
bin/rubocop
bin/brakeman
script/ui_check      # after UI changes; needs Node and Chromium
```

Start with [AGENTS.md](AGENTS.md) for conventions, [docs/DECISIONS.md](docs/DECISIONS.md) for what the product is and isn’t, and [docs/RESUME.md](docs/RESUME.md) for where things stand.

StudyTrack uses the [MIT license](LICENSE). Bundled dependencies have their own [licenses and notices](vendor/licenses/README.md).
