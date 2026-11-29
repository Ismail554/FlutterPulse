# FlutterPulse 🎯

A native macOS menu bar app for Flutter developers — live system monitoring, resource optimization, and project management, purpose-built for Apple Silicon Macs with limited RAM.

![macOS](https://img.shields.io/badge/macOS-14.0+-blue?logo=apple)
![Swift](https://img.shields.io/badge/Swift-6.3-orange?logo=swift)
![Architecture](https://img.shields.io/badge/arch-Apple%20Silicon-green)
![License](https://img.shields.io/badge/license-MIT-lightgrey)

## ✨ Features

### 📊 Live System Monitoring
- **Real-time RAM & CPU tracking** — Mach VM stats with memory pressure alerts
- **Disk usage monitoring** — track available space
- **Process inspector** — sort by memory/CPU, filter dev-related processes
- **Thermal state monitoring** — detect throttling before it impacts builds
- **Sparkline charts** — visual history of memory and CPU trends

### 🚀 Smart Optimizer & Daily-Driver Flutter Routines
- **Start Dev Session (8 GB Optimal)** — clears stale `flutter_tester` / Gradle daemons / Dart analyzer, enforces 2 GB Gradle cap, and fetches latest Git state
- **End-of-Day Wrap-Up** — shuts down all iOS Simulators, Android Emulators, Gradle Daemons, and Xcode GUI cleanly
- **One-click RAM recovery** — kill Xcode, simulators, Gradle daemons, Dart analyzers
- **iOS Simulator & Android AVD management** — live running-state detection, boot/shutdown, single-emulator guard
- **Flutter Daily-Driver Runner & `pubspec.yaml` Inspector** — auto-discovers Flutter/Dart/Pod across Homebrew, FVM & custom paths; run `pub get`, `analyze`, `test`, `dart fix --apply`, `dart format .`, `pub outdated`, `build_runner`, `clean`, `pod install`, plus 1-click `+Build` / `+Patch` version bumping

### 📋 Project Manager
- **Portable Portfolio & Cross-Device Switcher** — track all **Active**, **Recent**, **On Hold**, and **Archived** projects with pinned favorites, Git remote URLs, and 1-click **Sync All to Cloud** / **Pull on New Mac**; auto-clones missing projects into your new Mac's clone folder, automatically **remaps** all tasks/logs/R&D/meetings/links to the new local path, and auto-hydrates staged encrypted secrets (`.env`, Firebase configs, signing keys)
- **Task tracking & Kanban board** — Pending, Upcoming, In Progress, Completed with priorities, search, filters, and List / Kanban board toggle
- **Timeline view** — visual Gantt-style task timeline with today marker
- **Daily log** — track work summaries, blockers, hours, and next steps
- **R&D Hub** — structured technical spikes (Topic, Status, Hypothesis, Findings & Benchmarks, Decision, Reference URLs) with 1-click **Convert to Task** & **Export Markdown**
- **Meeting Notes** — Standup, Sprint Planning, Client Review, Architecture & Retro notes with dynamic Action Items (**Create Task** in 1 click) & **Export Markdown**
- **Links & Git Context** — live Git inspector (branch, ahead/behind, dirty count, latest commit, `git fetch`, 1-click Open Repo / PRs / Issues) + categorized Resource Links & local file links
- **Assets Hub** — auto-detected local asset folders (`assets/`, `images/`, `fonts/`, `Assets.xcassets`) + Figma / Google Drive / Lottie / Icon pack links
- **Secrets & Free Cloud Hosting-Backup** — auto-scans `.env*`, Firebase configs, `.p12`/`.jks`/`key.properties`; `.gitignore` protection; AES-256 encrypted backups to:
  - **Cloudflare R2** (10 GB/month free, $0 egress — native pure-Swift AWS SigV4)
  - **GitHub Private Vault** (100% free unlimited private repos via `gh` CLI, strictly encrypted)
  - **Backblaze B2 / Custom S3** (10 GB free S3-compatible)
  - **Local / External Drive / iCloud Drive** snapshots with 1-click restore
- **Progress dashboard** — at-a-glance project health, Git branch, knowledge counts & cloud backup status

### 🖥️ Menu Bar & Web Admin Panel
- **Always-visible memory pressure indicator** — color-coded dot (green/yellow/red)
- **Built-in Web Admin Panel (`http://127.0.0.1:4890`)** — embedded pure-Swift HTTP/REST server (`Network.framework`) with zero Node/Python overhead; view & manage live RAM/CPU sparklines, processes, emulators, Flutter commands, Kanban tasks, timeline, daily logs, R&D hub, meeting notes, links/Git/assets, and Cloudflare R2 / GitHub Private Vault backups right from your browser
- **Quick actions** — optimize RAM, manage simulators, or open Web Admin without leaving the menu bar
- **Lightweight** — minimal resource footprint (~15 MB RAM)

## 🛠️ Requirements

- macOS 14.0+ (Sonoma or later)
- Apple Silicon (M1/M2/M3/M4)
- Xcode Command Line Tools (`xcode-select --install`)
- Flutter SDK (optional, for Flutter-specific features)

## 📦 Build & Install

```bash
# Clone the repository
git clone https://github.com/Ismail554/FlutterPulse.git
cd FlutterPulse

# Build (debug)
chmod +x build.sh
./build.sh

# Build & install to /Applications
./build.sh --install
```

The build script uses `swiftc` directly (no Xcode.app required) targeting `arm64-apple-macosx14.0`.

## 📁 Project Structure

```
FlutterPulse/
├── Sources/
│   ├── FlutterPulseApp.swift          # App entry point (Window + MenuBarExtra)
│   ├── Models.swift                    # System monitoring data models
│   ├── SystemMonitor.swift             # Mach VM stats, CPU sampling, process scanning
│   ├── OptimizerService.swift          # Optimization actions & project runner
│   ├── DashboardView.swift             # Main window with tabbed dashboard
│   ├── MenuBarView.swift               # Menu bar popover UI
│   ├── ProjectManagementModels.swift   # Task, log, R&D, meeting, link, asset & cloud models
│   ├── ProjectManagementStore.swift    # JSON persistence, Git/asset scanners & CRUD
│   ├── ProjectManagementView.swift     # Project manager UI (Progress, Tasks/Kanban, Timeline, Logs)
│   ├── ProjectPortfolioView.swift      # Active/Recent Project Registry & New-Device Bootstrap UI
│   ├── ProjectLinksAndAssetsView.swift # Live Git inspector, Resource Links & Assets Hub
│   ├── ProjectKnowledgeView.swift      # R&D Hub & Meeting Notes with Markdown export
│   ├── CloudBackupService.swift        # Pure-Swift Cloudflare R2/S3 SigV4 & GitHub Private Vault engine
│   ├── CloudBackupView.swift           # Cloud backup configuration, remote list & restore UI
│   └── WebAdminServer.swift            # Embedded localhost HTTP/REST Web Admin server (port 4890)
├── Resources/
│   ├── Info.plist                       # Bundle configuration
│   ├── AppIcon.icns                     # Custom Flutter-themed icon
│   └── WebAdmin/index.html              # Single-page Web Admin Panel dashboard
├── Scripts/
│   ├── generate_icon.swift              # Programmatic icon generator
│   └── deploy_webadmin_cloudflare.sh    # 1-command Cloudflare Pages (Free) Web Admin deploy
├── build.sh                             # Build & install script
└── README.md
```

## 🗄️ Data Storage

- **Settings**: `UserDefaults` (standard macOS preferences)
- **Project data**: `~/Library/Application Support/FlutterPulse/pm_store.json`
- **Cloud credentials**: `~/Library/Application Support/FlutterPulse/.cloud_credentials.json` (`chmod 600`, excluded from backups)
- **Backups**: Local/Drive snapshots + Cloudflare R2 / Backblaze B2 / GitHub Private Vault with AES-256-CBC PBKDF2 encryption

## 🤝 Contributing

1. Fork the repository
2. Create a feature branch (`git checkout -b feature/amazing-feature`)
3. Commit your changes (`git commit -m 'Add amazing feature'`)
4. Push to the branch (`git push origin feature/amazing-feature`)
5. Open a Pull Request

## 📄 License

This project is licensed under the MIT License — see the [LICENSE](LICENSE) file for details.

---

**Built with ❤️ for Flutter developers on Apple Silicon**
