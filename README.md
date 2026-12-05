<h1><img src="app/assets/images/studytrack-logo.png" alt="StudyTrack" width="320"></h1>

StudyTrack is a self-hosted study planner for one student. Import a syllabus to organize coursework and deadlines, track study time with a timer, and plan tomorrow’s work during an evening check-in. The built-in assistant uses your own AI provider key.

[![Today with a running study timer, coursework by course, and a weekly study chart](docs/screenshots/today-1440-01.png)](docs/screenshots/README.md#today)

[Today](docs/screenshots/README.md#today) · [Evening check-in](docs/screenshots/README.md#evening-check-in) · [Review](docs/screenshots/README.md#review)

## Install

With Git and Docker Compose installed, run:

```sh
git clone https://github.com/kulmicas/StudyTrack.git
cd StudyTrack
script/install
```

Open [localhost:3000](http://localhost:3000) to finish setup. To use StudyTrack from your phone or another computer, run `script/install --tailscale` from the same directory.

[Self-hosting and backups](docs/self-hosting.md) · [MIT license](LICENSE) · [Third-party notices](vendor/licenses/README.md)
