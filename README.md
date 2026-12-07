<h1><img src="app/assets/images/studytrack-logo.png" alt="StudyTrack" width="320"></h1>

StudyTrack is a self-hosted study planner for one student. Import a syllabus to organize coursework and deadlines, track study time with a timer, and plan tomorrow’s work during an evening check-in. The built-in assistant uses your own AI provider key.

![Today dashboard with an active timer, daily coursework, and study time by course](docs/today.png)

## Install

With Git and Docker Compose installed, run:

```sh
git clone https://github.com/kulmicas/StudyTrack.git
cd StudyTrack
script/install
```

Open [localhost:3000](http://localhost:3000) to finish setup. To use StudyTrack from your phone or another computer, run `script/install --tailscale` from the same directory.

## Evening check-in

![Evening check-in showing a student’s reflection and tomorrow’s proposed course budgets](docs/check-in.png)

## Review

![Review showing planned and recorded study time, days on plan, and course balance](docs/review.png)

## Works great with your Muse

Connect StudyTrack to your personal Muse over your private tailnet. Your Muse can see how studying is actually going, spot drift, help re-plan, and keep context across days. It can also act for you: add the deadlines and readings you forward it, tick things off and keep your plan current, with revocable access you control.

In **Settings → Connect your Muse**, create a token and copy the setup prompt. Your Muse reads a compact brief from `/api/v1/agent/context.md`. Its token can start timers, change plans, record check-ins or mark outcomes only if you allow each one. StudyTrack isn't affiliated with or endorsed by the makers of Muse, and the same API works with any agent that can send HTTP requests ([Muse guide](docs/integrations/muse/SKILL.md) · [API guide](docs/integrations/studytrack-client/SKILL.md)).

[Self-hosting and backups](docs/self-hosting.md) · [MIT license](LICENSE) · [Third-party notices](vendor/licenses/README.md)
