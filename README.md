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

[Self-hosting and backups](docs/self-hosting.md) · [MIT license](LICENSE) · [Third-party notices](vendor/licenses/README.md)
