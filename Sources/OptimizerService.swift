import AppKit
import Foundation

enum ProjectCommand: String, CaseIterable, Identifiable {
    case pubGet = "flutter pub get"
    case analyze = "flutter analyze"
    case test = "flutter test"
    case dartFix = "dart fix --apply"
    case dartFormat = "dart format ."
    case pubOutdated = "flutter pub outdated"
    case buildRunner = "dart run build_runner"
    case clean = "flutter clean"
    case podInstall = "pod install"

    var id: String { rawValue }
}

@MainActor
final class OptimizerService: ObservableObject {
    @Published var isBusy = false
    @Published var logs: [ActionLogEntry] = []
    @Published var projectOutput: String = ""
    @Published var isRunningProjectCmd = false

    // MARK: - iOS / Xcode / Dart Actions

    func shutdownSimulators(monitor: SystemMonitor) {
        runAction(title: "Shutdown iOS Simulators", monitor: monitor) {
            Self.performShutdownSimulators()
        }
    }

    func quitXcodeGUI(monitor: SystemMonitor) {
        runAction(title: "Quit Xcode GUI", monitor: monitor) {
            Self.performQuitXcode()
        }
    }

    func restartDartAnalyzer(monitor: SystemMonitor) {
        runAction(title: "Restart Dart Analysis Server", monitor: monitor) {
            let res = Self.exec("/usr/bin/pkill", ["-f", "analysis_server.dart.snapshot"])
            if res.exitCode == 0 {
                return (true, "Stopped bloated Dart Analysis Server; IDE will respawn a clean instance automatically.")
            } else {
                return (true, "No active Dart Analysis Server process found.")
            }
        }
    }

    // MARK: - Android & Gradle Actions

    func stopGradleDaemons(monitor: SystemMonitor) {
        runAction(title: "Stop Gradle Daemons", monitor: monitor) {
            Self.performStopGradleDaemons()
        }
    }

    func killAndroidEmulators(monitor: SystemMonitor) {
        let sdk = monitor.flutterStatus.androidSdkPath
        runAction(title: "Stop Android Emulators", monitor: monitor) {
            Self.performKillAndroidEmulators(androidSdkPath: sdk)
        }
    }

    func stopAndroidAndGradle(monitor: SystemMonitor) {
        let sdk = monitor.flutterStatus.androidSdkPath
        runAction(title: "Stop Android Emulators & Gradle", monitor: monitor) {
            let emu = Self.performKillAndroidEmulators(androidSdkPath: sdk)
            let gradle = Self.performStopGradleDaemons()
            return (true, "\(emu.1) • \(gradle.1)")
        }
    }

    func shutdownAllEmulators(monitor: SystemMonitor) {
        let sdk = monitor.flutterStatus.androidSdkPath
        runAction(title: "Shutdown All Simulators & Emulators", monitor: monitor) {
            let ios = Self.performShutdownSimulators()
            let emu = Self.performKillAndroidEmulators(androidSdkPath: sdk)
            let gradle = Self.performStopGradleDaemons()
            return (true, "\(ios.1) • \(emu.1) • \(gradle.1)")
        }
    }

    func applyGradleMemoryCap(monitor: SystemMonitor) {
        runAction(title: "Configure 8 GB Gradle Memory Cap", monitor: monitor) {
            let fm = FileManager.default
            let gradleDir = fm.homeDirectoryForCurrentUser.appendingPathComponent(".gradle")
            let propsURL = gradleDir.appendingPathComponent("gradle.properties")

            do {
                try fm.createDirectory(at: gradleDir, withIntermediateDirectories: true)
                let existing = (try? String(contentsOf: propsURL, encoding: .utf8)) ?? ""
                var lines = existing
                    .split(separator: "\n", omittingEmptySubsequences: false)
                    .map(String.init)
                    .filter { line in
                        let t = line.trimmingCharacters(in: .whitespaces)
                        return !t.hasPrefix("org.gradle.jvmargs=")
                            && !t.hasPrefix("org.gradle.daemon=")
                            && !t.hasPrefix("org.gradle.parallel=")
                            && !t.hasPrefix("org.gradle.caching=")
                    }

                while lines.last?.isEmpty == true { lines.removeLast() }
                lines.append("org.gradle.jvmargs=-Xmx2048m -XX:MaxMetaspaceSize=512m")
                lines.append("org.gradle.daemon=true")
                lines.append("org.gradle.parallel=true")
                lines.append("org.gradle.caching=true")

                let content = lines.joined(separator: "\n") + "\n"
                try content.write(to: propsURL, atomically: true, encoding: .utf8)
                return (true, "Saved 2048 MB Gradle cap to ~/.gradle/gradle.properties.")
            } catch {
                return (false, "Failed to update gradle.properties: \(error.localizedDescription)")
            }
        }
    }

    func cleanGradleCaches(monitor: SystemMonitor) {
        runAction(title: "Clear Gradle Caches", monitor: monitor) {
            _ = Self.performStopGradleDaemons()
            let cacheDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gradle/caches")
            guard FileManager.default.fileExists(atPath: cacheDir.path) else {
                return (true, "No ~/.gradle/caches directory found.")
            }
            let items = (try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil)) ?? []
            var removed = 0
            for item in items where (try? FileManager.default.removeItem(at: item)) != nil {
                removed += 1
            }
            return (true, "Removed \(removed) Gradle cache entries.")
        }
    }

    // MARK: - Smart RAM & Zombie Cleanup

    func smartOptimizeRAM(monitor: SystemMonitor) {
        let sdk = monitor.flutterStatus.androidSdkPath
        runAction(title: "Smart 8 GB RAM Recovery", monitor: monitor) {
            var actions: [String] = []

            let simRes = Self.performShutdownSimulators()
            if simRes.1.contains("succeeded") || simRes.1.contains("Terminated") {
                actions.append("Shut down iOS Simulators")
            }

            let emuRes = Self.performKillAndroidEmulators(androidSdkPath: sdk)
            if emuRes.1.contains("Stopped") {
                actions.append("Stopped Android Emulators")
            }

            let gradleRes = Self.performStopGradleDaemons()
            if gradleRes.1.contains("Stopped") {
                actions.append("Stopped Gradle Daemons")
            }

            let xcodeRes = Self.performQuitXcode()
            if xcodeRes.1.contains("Requested") {
                actions.append("Quit Xcode GUI")
            }

            let dartKill = Self.exec("/usr/bin/pkill", ["-f", "analysis_server.dart.snapshot"])
            if dartKill.exitCode == 0 {
                actions.append("Recycled Dart Analyzer")
            }

            if actions.isEmpty {
                return (true, "Environment is already lean—no heavy simulators, emulators, Gradle daemons, or Xcode GUI running.")
            }
            return (true, actions.joined(separator: " → "))
        }
    }

    func cleanZombieProcesses(monitor: SystemMonitor) {
        let zombies = monitor.zombieCandidates
        runAction(title: "Clean Dev Background Processes", monitor: monitor) {
            if zombies.isEmpty {
                return (true, "No orphaned or heavy background dev processes detected.")
            }
            var killed = 0
            for z in zombies {
                if Self.exec("/bin/kill", ["-TERM", "\(z.id)"]).exitCode == 0 {
                    killed += 1
                }
            }
            return (true, "Sent clean termination signal to \(killed) background dev process(es).")
        }
    }

    // MARK: - Emulator Launcher + Single-Emulator Guard

    func launchDevice(_ device: SimulatorDevice, singleEmulatorGuard: Bool, monitor: SystemMonitor) {
        let sdk = monitor.flutterStatus.androidSdkPath
        runAction(title: "Launch \(device.name)", monitor: monitor) {
            var notes: [String] = []

            switch device.platform {
            case .ios:
                if singleEmulatorGuard {
                    let emu = Self.performKillAndroidEmulators(androidSdkPath: sdk)
                    if emu.1.contains("Stopped") { notes.append("Guard stopped Android Emulator") }
                    let gradle = Self.performStopGradleDaemons()
                    if gradle.1.contains("Stopped") { notes.append("Guard stopped Gradle") }
                }
                guard FileManager.default.fileExists(atPath: "/Applications/Xcode.app") else {
                    return (false, "Xcode.app is required to boot iOS Simulators.")
                }
                if !device.isBooted {
                    _ = Self.exec("/usr/bin/xcrun", ["simctl", "boot", device.id])
                }
                _ = Self.exec("/usr/bin/open", ["-a", "Simulator"])
                notes.append("Booted \(device.name)")
                return (true, notes.joined(separator: " → "))

            case .android:
                if singleEmulatorGuard {
                    let sim = Self.performShutdownSimulators()
                    if sim.1.contains("succeeded") || sim.1.contains("Terminated") {
                        notes.append("Guard shut down iOS Simulator")
                    }
                }
                guard let sdk, FileManager.default.fileExists(atPath: "\(sdk)/emulator/emulator") else {
                    return (false, "Android Emulator binary not found in Android SDK.")
                }
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "\(sdk)/emulator/emulator")
                proc.arguments = ["-avd", device.id, "-gpu", "host"]
                var env = ProcessInfo.processInfo.environment
                env["ANDROID_HOME"] = sdk
                env["ANDROID_SDK_ROOT"] = sdk
                proc.environment = env
                proc.standardOutput = FileHandle.nullDevice
                proc.standardError = FileHandle.nullDevice
                do {
                    try proc.run()
                    notes.append("Launched AVD \(device.name)")
                    return (true, notes.joined(separator: " → "))
                } catch {
                    return (false, "Failed to launch AVD: \(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - Daily Driver Routines (Start Session / End of Day Wrap-Up)

    func startFlutterSession(projectPath: String, monitor: SystemMonitor, pmStore: ProjectManagementStore) {
        let gradleAlreadyOptimized = monitor.flutterStatus.gradleOptimized
        runAction(title: "Start Flutter Dev Session (8 GB Optimal)", monitor: monitor) {
            var steps: [String] = []
            if Self.exec("/usr/bin/pkill", ["-f", "flutter_tester"]).exitCode == 0 {
                steps.append("Cleared stale flutter_tester")
            }
            if Self.exec("/usr/bin/pkill", ["-f", "analysis_server.dart.snapshot"]).exitCode == 0 {
                steps.append("Reset Dart Analyzer")
            }
            let gr = Self.performStopGradleDaemons()
            if gr.1.contains("Stopped") { steps.append("Reset idle Gradle daemons") }
            if !gradleAlreadyOptimized {
                let fm = FileManager.default
                let gradleDir = fm.homeDirectoryForCurrentUser.appendingPathComponent(".gradle")
                let propsURL = gradleDir.appendingPathComponent("gradle.properties")
                try? fm.createDirectory(at: gradleDir, withIntermediateDirectories: true)
                let existing = (try? String(contentsOf: propsURL, encoding: .utf8)) ?? ""
                if !existing.contains("org.gradle.jvmargs=") {
                    let appended = existing + (existing.hasSuffix("\n") || existing.isEmpty ? "" : "\n")
                        + "org.gradle.jvmargs=-Xmx2048m -XX:MaxMetaspaceSize=512m\norg.gradle.daemon=true\norg.gradle.parallel=true\norg.gradle.caching=true\n"
                    try? appended.write(to: propsURL, atomically: true, encoding: .utf8)
                    steps.append("Applied 2 GB Gradle cap")
                }
            }
            if !projectPath.isEmpty {
                let gitFetch = Self.exec("/usr/bin/git", ["-C", projectPath, "fetch", "--prune"])
                if gitFetch.exitCode == 0 { steps.append("Fetched latest Git remote") }
            }
            return (true, steps.isEmpty ? "Environment already clean and ready for Flutter coding." : steps.joined(separator: " • "))
        }
        if !projectPath.isEmpty {
            pmStore.refreshProjectContext(for: projectPath)
            pmStore.scanSecrets(for: projectPath)
        }
    }

    func endOfDayWrapUp(monitor: SystemMonitor) {
        let sdk = monitor.flutterStatus.androidSdkPath
        runAction(title: "End-of-Day Flutter Wrap-Up", monitor: monitor) {
            let ios = Self.performShutdownSimulators()
            let emu = Self.performKillAndroidEmulators(androidSdkPath: sdk)
            let gradle = Self.performStopGradleDaemons()
            let xcode = Self.performQuitXcode()
            _ = Self.exec("/usr/bin/pkill", ["-f", "flutter_tester"])
            return (true, "\(ios.1) • \(emu.1) • \(gradle.1) • \(xcode.1)")
        }
    }

    // MARK: - Flutter Config & Maintenance

    func toggleFlutterFlag(_ flag: String, enabled: Bool, monitor: SystemMonitor) {
        let arg = enabled ? "--enable-\(flag)" : "--no-enable-\(flag)"
        runAction(title: "Flutter Config \(arg)", monitor: monitor) {
            guard let flutterBin = Self.resolveBinary("flutter") else {
                return (false, "Flutter CLI not found in Homebrew, FVM, or PATH.")
            }
            let res = Self.exec(flutterBin, ["config", arg])
            return (res.exitCode == 0, res.output.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    func cleanDerivedData(monitor: SystemMonitor) {
        runAction(title: "Clear Xcode DerivedData", monitor: monitor) {
            let dir = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Developer/Xcode/DerivedData")
            guard FileManager.default.fileExists(atPath: dir.path) else {
                return (true, "DerivedData folder does not exist yet.")
            }
            let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            var removed = 0
            for item in items where (try? FileManager.default.removeItem(at: item)) != nil {
                removed += 1
            }
            return (true, "Removed \(removed) DerivedData build folders.")
        }
    }

    func deleteUnavailableSimulators(monitor: SystemMonitor) {
        runAction(title: "Remove Unavailable Simulators", monitor: monitor) {
            guard FileManager.default.fileExists(atPath: "/Applications/Xcode.app") else {
                return (false, "Xcode.app is not installed yet.")
            }
            let res = Self.exec("/usr/bin/xcrun", ["simctl", "delete", "unavailable"])
            return (res.exitCode == 0, res.output.isEmpty ? "Cleaned unavailable simulators." : res.output)
        }
    }

    func pruneHomebrewCache(monitor: SystemMonitor) {
        runAction(title: "Prune Homebrew Download Cache", monitor: monitor) {
            let brewPath = FileManager.default.fileExists(atPath: "/opt/homebrew/bin/brew")
                ? "/opt/homebrew/bin/brew" : "/usr/local/bin/brew"
            guard FileManager.default.fileExists(atPath: brewPath) else {
                return (false, "Homebrew binary not found.")
            }
            let res = Self.exec(brewPath, ["cleanup", "--prune=all"])
            return (res.exitCode == 0, res.output.isEmpty ? "Pruned cached Homebrew archives." : res.output)
        }
    }

    func runFlutterDoctor(monitor: SystemMonitor) {
        runAction(title: "Run Flutter Doctor", monitor: monitor) {
            guard let flutterBin = Self.resolveBinary("flutter") else {
                return (false, "Flutter CLI not found.")
            }
            let res = Self.exec(flutterBin, ["doctor"])
            return (res.exitCode == 0, res.output.isEmpty ? "Completed." : res.output)
        }
    }

    func terminateProcess(_ entry: ProcessEntry, monitor: SystemMonitor) {
        runAction(title: "Quit \(entry.name) (PID \(entry.id))", monitor: monitor) {
            if let running = NSRunningApplication(processIdentifier: entry.id) {
                let ok = running.terminate()
                return (ok, ok ? "Sent graceful quit to \(entry.name)." : "Could not quit \(entry.name).")
            }
            let res = Self.exec("/bin/kill", ["-TERM", "\(entry.id)"])
            return (res.exitCode == 0, res.exitCode == 0 ? "Sent SIGTERM to PID \(entry.id)." : res.output)
        }
    }

    // MARK: - Project Quick Runner

    func runProjectCommand(projectPath: String, command: ProjectCommand, monitor: SystemMonitor) {
        guard !isRunningProjectCmd else { return }
        isRunningProjectCmd = true
        projectOutput = "$ cd \(projectPath) && \(command.rawValue)\nRunning...\n"

        Task.detached(priority: .userInitiated) {
            let flutterBin = Self.resolveBinary("flutter")
            let dartBin = Self.resolveBinary("dart")
            let podBin = Self.resolveBinary("pod")

            let res: (exitCode: Int32, output: String)
            switch command {
            case .pubGet:
                res = flutterBin.map { Self.exec($0, ["pub", "get"], cwd: projectPath) } ?? (-1, "Flutter binary not found.")
            case .analyze:
                res = flutterBin.map { Self.exec($0, ["analyze"], cwd: projectPath) } ?? (-1, "Flutter binary not found.")
            case .test:
                res = flutterBin.map { Self.exec($0, ["test"], cwd: projectPath) } ?? (-1, "Flutter binary not found.")
            case .dartFix:
                res = dartBin.map { Self.exec($0, ["fix", "--apply"], cwd: projectPath) } ?? (-1, "Dart binary not found.")
            case .dartFormat:
                res = dartBin.map { Self.exec($0, ["format", "."], cwd: projectPath) } ?? (-1, "Dart binary not found.")
            case .pubOutdated:
                res = flutterBin.map { Self.exec($0, ["pub", "outdated"], cwd: projectPath) } ?? (-1, "Flutter binary not found.")
            case .buildRunner:
                res = dartBin.map { Self.exec($0, ["run", "build_runner", "build", "--delete-conflicting-outputs"], cwd: projectPath) } ?? (-1, "Dart binary not found.")
            case .clean:
                res = flutterBin.map { Self.exec($0, ["clean"], cwd: projectPath) } ?? (-1, "Flutter binary not found.")
            case .podInstall:
                let iosDir = URL(fileURLWithPath: projectPath).appendingPathComponent("ios").path
                if FileManager.default.fileExists(atPath: iosDir) {
                    res = podBin.map { Self.exec($0, ["install"], cwd: iosDir) } ?? (-1, "CocoaPods (`pod`) not found. Install via `brew install cocoapods`.")
                } else {
                    res = (-1, "No ios/ folder found in \(projectPath).")
                }
            }

            await MainActor.run {
                self.projectOutput = "$ \(command.rawValue)\n\n" + res.output + "\n[Exit code: \(res.exitCode)]"
                self.isRunningProjectCmd = false
                monitor.refreshEnvironment(customProjectPath: projectPath)
            }
        }
    }

    // MARK: - Shared Helpers

    nonisolated private static func performShutdownSimulators() -> (Bool, String) {
        var notes: [String] = []
        if FileManager.default.fileExists(atPath: "/Applications/Xcode.app") {
            let res = exec("/usr/bin/xcrun", ["simctl", "shutdown", "all"])
            notes.append(res.exitCode == 0 ? "simctl shutdown all succeeded" : res.output)
        }
        for app in NSWorkspace.shared.runningApplications where app.bundleIdentifier == "com.apple.iphonesimulator" {
            app.terminate()
            notes.append("Terminated Simulator.app")
        }
        if notes.isEmpty { notes.append("No booted iOS Simulators found.") }
        return (true, notes.joined(separator: " • "))
    }

    nonisolated private static func performQuitXcode() -> (Bool, String) {
        let xcodes = NSWorkspace.shared.runningApplications.filter {
            $0.bundleIdentifier == "com.apple.dt.Xcode"
        }
        if xcodes.isEmpty {
            return (true, "Xcode GUI is not currently running.")
        }
        for app in xcodes { app.terminate() }
        return (true, "Requested Xcode GUI to quit (xcodebuild CLI remains available).")
    }

    nonisolated private static func performStopGradleDaemons() -> (Bool, String) {
        let res = exec("/usr/bin/pkill", ["-f", "GradleDaemon"])
        if res.exitCode == 0 {
            return (true, "Stopped active Gradle Daemon(s).")
        }
        return (true, "No running Gradle Daemons found.")
    }

    nonisolated private static func performKillAndroidEmulators(androidSdkPath: String?) -> (Bool, String) {
        var stopped = false
        if let sdk = androidSdkPath {
            let adb = "\(sdk)/platform-tools/adb"
            if FileManager.default.fileExists(atPath: adb) {
                let res = exec(adb, ["emu", "kill"])
                if res.exitCode == 0 { stopped = true }
            }
        }
        if exec("/usr/bin/pkill", ["-f", "qemu-system"]).exitCode == 0 {
            stopped = true
        }
        return (true, stopped ? "Stopped running Android Emulator(s)." : "No running Android Emulators found.")
    }

    private func runAction(
        title: String,
        monitor: SystemMonitor,
        work: @escaping @Sendable () -> (Bool, String)
    ) {
        guard !isBusy else { return }
        isBusy = true
        let beforeGB = monitor.memory.usedGB

        Task.detached(priority: .userInitiated) {
            let (ok, msg) = work()
            try? await Task.sleep(nanoseconds: 650_000_000)

            await MainActor.run {
                monitor.refreshFast()
                monitor.refreshEnvironment()
                let afterGB = monitor.memory.usedGB
                let delta = beforeGB - afterGB
                let deltaNote = delta > 0.05 ? String(format: " (Freed ~%.2f GB RAM)", delta) : ""

                self.logs.insert(
                    ActionLogEntry(
                        timestamp: Date(),
                        title: title,
                        detail: msg.trimmingCharacters(in: .whitespacesAndNewlines) + deltaNote,
                        succeeded: ok
                    ),
                    at: 0
                )
                if self.logs.count > 20 {
                    self.logs.removeLast(self.logs.count - 20)
                }
                self.isBusy = false
            }
        }
    }

    nonisolated static func resolveBinary(_ name: String) -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let searchDirs = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/fvm/default/bin",
            "\(home)/development/flutter/bin",
            "\(home)/flutter/bin",
            "\(home)/.pub-cache/bin",
            "/usr/bin",
            "/bin"
        ]
        for dir in searchDirs {
            let candidate = "\(dir)/\(name)"
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    nonisolated static func exec(_ path: String, _ args: [String], cwd: String? = nil) -> (exitCode: Int32, output: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        if let cwd {
            proc.currentDirectoryURL = URL(fileURLWithPath: cwd)
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(home)/fvm/default/bin:\(home)/development/flutter/bin:\(home)/flutter/bin:\(home)/.pub-cache/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["LANG"] = "en_US.UTF-8"
        env["LC_ALL"] = "en_US.UTF-8"
        proc.environment = env

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return (proc.terminationStatus, String(data: data, encoding: .utf8) ?? "")
        } catch {
            return (-1, error.localizedDescription)
        }
    }
}
