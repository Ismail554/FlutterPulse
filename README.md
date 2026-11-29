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

### 🚀 Smart Optimizer
- **One-click RAM recovery** — kill Xcode, simulators, Gradle daemons, Dart analyzers
- **iOS Simulator management** — boot/shutdown devices, single-emulator guard
- **Android/Gradle cleanup** — stop Gradle daemons, cap memory usage
- **Flutter config toggles** — enable/disable platforms on the fly
- **Project runner** — run Flutter commands (analyze, test, build) from the app

### 📋 Project Manager
- **Task tracking** — Pending, Upcoming, In Progress, Completed with priorities
- **Timeline view** — visual Gantt-style task timeline
- **Daily log** — track work summaries, blockers, hours, and next steps
- **Secrets & backup** — scan for `.env`, keystore, Firebase configs; backup with optional AES-256 encryption
- **Progress dashboard** — at-a-glance project health overview

### 🖥️ Menu Bar Integration
- **Always-visible memory pressure indicator** — color-coded dot (green/yellow/red)
- **Quick actions** — optimize RAM, manage simulators without opening the full window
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
│   ├── ProjectManagementModels.swift   # Task, log, secrets data models
│   ├── ProjectManagementStore.swift    # JSON persistence & CRUD operations
│   └── ProjectManagementView.swift     # Project manager UI (tabs & forms)
├── Resources/
│   ├── Info.plist                       # Bundle configuration
│   └── AppIcon.icns                     # Custom Flutter-themed icon
├── Scripts/
│   └── generate_icon.swift              # Programmatic icon generator
├── build.sh                             # Build & install script
└── README.md
```

## 🗄️ Data Storage

- **Settings**: `UserDefaults` (standard macOS preferences)
- **Project data**: `~/Library/Application Support/FlutterPulse/pm_store.json`
- **Secret backups**: User-configured destination with optional AES-256-CBC encryption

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
