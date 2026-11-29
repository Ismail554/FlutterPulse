import AppKit
import SwiftUI

enum DashboardTab: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case emulators = "Emulators"
    case projectManager = "Project Manager"
    case projects = "Project Runner"
    case processes = "Processes"
    case optimize = "Optimize & Settings"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.67percent"
        case .emulators: return "iphone.and.arrow.forward"
        case .projectManager: return "checklist"
        case .projects: return "folder.badge.gearshape"
        case .processes: return "list.bullet.rectangle.portrait"
        case .optimize: return "slider.horizontal.3"
        }
    }
}

struct DashboardView: View {
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var optimizer: OptimizerService
    @ObservedObject var pmStore: ProjectManagementStore
    @ObservedObject var webAdmin: WebAdminServer

    @State private var selectedTab: DashboardTab = .overview
    @State private var searchText = ""
    @State private var devOnly = false
    @State private var zombiesOnly = false

    @AppStorage("singleEmulatorGuard") private var singleEmulatorGuard = true
    @AppStorage("selectedProjectPath") private var selectedProjectPath = ""
    @AppStorage("highRamAlertsEnabled") private var highRamAlertsEnabled = true
    @AppStorage("swapAlertThresholdGB") private var swapAlertThresholdGB = 2.0
    @AppStorage("webAdminEnabled") private var webAdminEnabled = true

    var body: some View {
        NavigationSplitView {
            List(DashboardTab.allCases, selection: $selectedTab) { tab in
                Label(tab.rawValue, systemImage: tab.icon)
                    .tag(tab)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 175, ideal: 195, max: 225)
        } detail: {
            VStack(spacing: 0) {
                headerBar
                Divider()
                Group {
                    switch selectedTab {
                    case .overview: overviewContent
                    case .emulators: emulatorsContent
                    case .projectManager: ProjectManagementView(monitor: monitor, pmStore: pmStore)
                    case .projects: projectsContent
                    case .processes: processesContent
                    case .optimize: optimizeContent
                    }
                }
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 880, minHeight: 600)
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("FlutterPulse — Resource Monitor & Optimizer")
                    .font(.headline)
                Text("Apple M1 · \(String(format: "%.0f", monitor.memory.totalGB)) GB RAM · Updated \(monitor.lastUpdated.formatted(date: .omitted, time: .standard))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            StatusPill(label: "Thermal: \(monitor.thermal.label)", color: monitor.thermal.color)
            StatusPill(label: "Pressure: \(monitor.memory.pressure.label)", color: monitor.memory.pressure.color)

            Button {
                webAdmin.openInBrowser()
            } label: {
                Label("Web Admin", systemImage: "globe")
            }

            Button {
                optimizer.smartOptimizeRAM(monitor: monitor)
            } label: {
                Label(optimizer.isBusy ? "Optimizing..." : "Optimize RAM", systemImage: "bolt.shield.fill")
            }
            .buttonStyle(.borderedProminent)
            .disabled(optimizer.isBusy)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    // MARK: - Overview

    private var overviewContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 185), spacing: 12)], spacing: 12) {
                    MetricCard(
                        title: "RAM Used",
                        value: String(format: "%.2f / %.0f GB", monitor.memory.usedGB, monitor.memory.totalGB),
                        subtitle: String(format: "Swap: %.2f GB · Free: %.2f GB", monitor.memory.swapUsedGB, monitor.memory.freeGB),
                        accent: monitor.memory.pressure.color,
                        systemImage: "memorychip"
                    )
                    MetricCard(
                        title: "CPU & Thermal",
                        value: String(format: "%.1f%%", monitor.cpu.totalPercent),
                        subtitle: "Thermal: \(monitor.thermal.label)",
                        accent: monitor.thermal.color,
                        systemImage: "cpu"
                    )
                    MetricCard(
                        title: "Simulators & Gradle",
                        value: "\(monitor.flutterStatus.bootedSimulators) iOS · \(monitor.flutterStatus.bootedAndroidEmulators) Android",
                        subtitle: String(format: "Gradle Daemons: %d (%.0f MB)", monitor.flutterStatus.gradleDaemonCount, monitor.flutterStatus.gradleDaemonMB),
                        accent: (monitor.flutterStatus.bootedSimulators + monitor.flutterStatus.bootedAndroidEmulators) > 1 ? .orange : .teal,
                        systemImage: "iphone"
                    )
                    MetricCard(
                        title: "Storage Free",
                        value: String(format: "%.0f GB", monitor.disk.freeGB),
                        subtitle: String(format: "Xcode %.0f MB · Gradle %.0f MB", monitor.flutterStatus.derivedDataMB, monitor.flutterStatus.gradleCacheMB),
                        accent: .purple,
                        systemImage: "internaldrive"
                    )
                }

                // Daily-Driver Flutter Workflow Bar
                GroupBox("Daily-Driver Flutter Routines") {
                    HStack(spacing: 10) {
                        Button {
                            optimizer.startFlutterSession(projectPath: selectedProjectPath, monitor: monitor, pmStore: pmStore)
                        } label: {
                            Label("Start Dev Session", systemImage: "play.circle.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(optimizer.isBusy)

                        Button {
                            optimizer.endOfDayWrapUp(monitor: monitor)
                        } label: {
                            Label("End-of-Day Wrap-Up", systemImage: "moon.stars.fill")
                        }
                        .disabled(optimizer.isBusy)

                        Spacer()

                        if !selectedProjectPath.isEmpty && !pmStore.hasLoggedToday(for: selectedProjectPath) {
                            Button {
                                selectedTab = .projectManager
                            } label: {
                                Label("Daily Log Pending", systemImage: "book.badge.plus")
                                    .font(.caption.weight(.semibold))
                            }
                            .tint(.orange)
                            .controlSize(.small)
                        }

                        if pmStore.needsPortfolioSyncReminder {
                            Button {
                                selectedTab = .projectManager
                            } label: {
                                Label("Cloud Sync Due", systemImage: "icloud.and.arrow.up")
                                    .font(.caption.weight(.semibold))
                            }
                            .tint(.blue)
                            .controlSize(.small)
                        }
                    }
                    .padding(6)
                }

                // Memory Breakdown
                GroupBox("Memory Breakdown") {
                    VStack(alignment: .leading, spacing: 10) {
                        GeometryReader { geo in
                            let total = max(1.0, monitor.memory.totalGB)
                            let w = geo.size.width
                            HStack(spacing: 1) {
                                Rectangle().fill(.blue).frame(width: w * min(1, monitor.memory.activeGB / total))
                                Rectangle().fill(.orange).frame(width: w * min(1, monitor.memory.wiredGB / total))
                                Rectangle().fill(.pink).frame(width: w * min(1, monitor.memory.compressedGB / total))
                                Rectangle().fill(.green.opacity(0.45)).frame(width: w * min(1, monitor.memory.cachedGB / total))
                                Spacer(minLength: 0)
                            }
                            .frame(height: 16)
                            .background(Color.secondary.opacity(0.15))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .frame(height: 16)

                        HStack(spacing: 16) {
                            LegendDot(color: .blue, label: String(format: "Active %.2f GB", monitor.memory.activeGB))
                            LegendDot(color: .orange, label: String(format: "Wired %.2f GB", monitor.memory.wiredGB))
                            LegendDot(color: .pink, label: String(format: "Compressed %.2f GB", monitor.memory.compressedGB))
                            LegendDot(color: .green.opacity(0.6), label: String(format: "Cached %.2f GB", monitor.memory.cachedGB))
                            Spacer()
                        }
                        .font(.caption)
                    }
                    .padding(6)
                }

                HStack(spacing: 12) {
                    GroupBox("RAM Usage History (%)") {
                        SparklineView(values: monitor.ramHistory, color: monitor.memory.pressure.color)
                            .frame(height: 70)
                            .padding(.top, 4)
                    }
                    GroupBox("CPU Usage History (%)") {
                        SparklineView(values: monitor.cpuHistory, color: .blue)
                            .frame(height: 70)
                            .padding(.top, 4)
                    }
                }

                HStack(alignment: .top, spacing: 12) {
                    GroupBox("Quick RAM Actions") {
                        VStack(alignment: .leading, spacing: 8) {
                            ActionRowButton(
                                title: "Shutdown iOS Simulators",
                                detail: "Frees ~1.5–2.5 GB instantly",
                                systemImage: "iphone.slash",
                                disabled: optimizer.isBusy
                            ) { optimizer.shutdownSimulators(monitor: monitor) }

                            ActionRowButton(
                                title: "Stop Android Emulators",
                                detail: "Kills qemu / AVD instances",
                                systemImage: "candybarphone",
                                disabled: optimizer.isBusy
                            ) { optimizer.killAndroidEmulators(monitor: monitor) }

                            ActionRowButton(
                                title: "Stop Gradle Daemons",
                                detail: "Frees ~1.5–2.5 GB after Android builds",
                                systemImage: "stop.circle",
                                disabled: optimizer.isBusy
                            ) { optimizer.stopGradleDaemons(monitor: monitor) }

                            ActionRowButton(
                                title: "Quit Xcode GUI",
                                detail: "Frees ~1.6 GB (keeps CLI)",
                                systemImage: "xmark.app",
                                disabled: optimizer.isBusy
                            ) { optimizer.quitXcodeGUI(monitor: monitor) }

                            ActionRowButton(
                                title: "Restart Dart Analyzer",
                                detail: "Clears bloated analyzer heap",
                                systemImage: "arrow.clockwise",
                                disabled: optimizer.isBusy
                            ) { optimizer.restartDartAnalyzer(monitor: monitor) }
                        }
                        .padding(4)
                    }
                    .frame(maxWidth: 340)

                    VStack(spacing: 12) {
                        GroupBox("Top Memory Consumers") {
                            VStack(spacing: 6) {
                                ForEach(monitor.processes.prefix(6)) { proc in
                                    HStack {
                                        Circle()
                                            .fill(proc.isFlutterRelated ? Color.accentColor : Color.secondary.opacity(0.4))
                                            .frame(width: 7, height: 7)
                                        Text(proc.name).lineLimit(1)
                                        Spacer()
                                        Text(String(format: "%.0f MB", proc.rssMB))
                                            .font(.system(.caption, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                    .font(.callout)
                                }
                            }
                            .padding(4)
                        }

                        GroupBox("Background Dev & Zombie Detector (\(monitor.zombieCandidates.count))") {
                            if monitor.zombieCandidates.isEmpty {
                                Text("Clean—no lingering Gradle Daemons, flutter_tester, or emulator processes.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(4)
                            } else {
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(monitor.zombieCandidates.prefix(4)) { z in
                                        HStack {
                                            Text(z.name).font(.caption.weight(.medium))
                                            Text("PID \(z.id)").font(.caption2).foregroundStyle(.secondary)
                                            Spacer()
                                            Text(String(format: "%.0f MB", z.rssMB))
                                                .font(.system(.caption, design: .monospaced))
                                        }
                                    }
                                    Button("Clean All Dev Background Processes") {
                                        optimizer.cleanZombieProcesses(monitor: monitor)
                                    }
                                    .controlSize(.small)
                                    .disabled(optimizer.isBusy)
                                }
                                .padding(4)
                            }
                        }
                    }
                }

                if !optimizer.logs.isEmpty {
                    GroupBox("Recent Optimization Activity") {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(optimizer.logs.prefix(5)) { entry in
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: entry.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                        .foregroundStyle(entry.succeeded ? .green : .orange)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(entry.title).font(.caption.weight(.semibold))
                                        Text(entry.detail).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(entry.timestamp.formatted(date: .omitted, time: .shortened))
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .padding(4)
                    }
                }
            }
            .padding(18)
        }
    }

    // MARK: - Emulators & Single-Emulator Guard

    private var emulatorsContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("8 GB RAM Single-Emulator Guard") {
                    HStack(alignment: .center, spacing: 12) {
                        Toggle(isOn: $singleEmulatorGuard) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Automatically shut down the other platform's emulator before booting")
                                    .font(.callout.weight(.medium))
                                Text("Prevents iOS Simulator (~2 GB) and Android Emulator + Gradle (~4 GB) from colliding on 8 GB RAM.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .toggleStyle(.switch)

                        Spacer()

                        Button("Shutdown All") {
                            optimizer.shutdownAllEmulators(monitor: monitor)
                        }
                        .disabled(optimizer.isBusy)
                    }
                    .padding(6)
                }

                GroupBox("Available Simulators & Android AVDs (\(monitor.flutterStatus.availableDevices.count))") {
                    if monitor.flutterStatus.availableDevices.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("No simulators or Android AVDs detected yet.")
                                .font(.callout.weight(.medium))
                            Text("• For iOS Simulator: install Xcode.app from the Mac App Store and run `xcodebuild -downloadPlatform iOS`.\n• For Android Emulator: install Android Studio and create an ARM64 (`arm64-v8a`) AVD.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(monitor.flutterStatus.availableDevices) { dev in
                                HStack(spacing: 10) {
                                    Image(systemName: dev.platform == .ios ? "iphone" : "candybarphone")
                                        .foregroundStyle(dev.isBooted ? .green : Color.accentColor)
                                        .frame(width: 20)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(dev.name).font(.callout.weight(.medium))
                                        Text("\(dev.platform.rawValue) · \(dev.runtime)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if dev.isBooted {
                                        Text("Booted")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.green)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(.green.opacity(0.12), in: Capsule())
                                    }
                                    Button(dev.isBooted ? "Focus" : "Launch") {
                                        optimizer.launchDevice(dev, singleEmulatorGuard: singleEmulatorGuard, monitor: monitor)
                                    }
                                    .controlSize(.small)
                                    .disabled(optimizer.isBusy)
                                }
                                .padding(.vertical, 2)
                                Divider()
                            }
                        }
                        .padding(6)
                    }
                }
            }
            .padding(18)
        }
    }

    // MARK: - Projects Quick Runner

    private var activeProject: ProjectSummary? {
        if !selectedProjectPath.isEmpty,
           let match = monitor.discoveredProjects.first(where: { $0.path == selectedProjectPath }) {
            return match
        }
        return monitor.discoveredProjects.first
    }

    private var projectsContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Flutter Project Quick-Runner")
                            .font(.headline)
                        Text("Inspect artifact bloat (build/, .dart_tool/, Pods/, .gradle/) and run pub/analyze/test/clean.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Choose Project Folder...") {
                        pickProjectFolder()
                    }
                }

                if monitor.discoveredProjects.isEmpty {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("No Flutter project selected or found in ~/.gemini/antigravity/scratch.")
                                .font(.callout.weight(.medium))
                            Text("Click \"Choose Project Folder...\" above to open any folder containing a pubspec.yaml.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    GroupBox("Projects") {
                        VStack(spacing: 8) {
                            ForEach(monitor.discoveredProjects) { proj in
                                let isSel = activeProject?.path == proj.path
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(proj.name).font(.callout.weight(.semibold))
                                        Text(proj.path).font(.caption2).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(String(format: "Artifacts: %.0f MB", proj.totalArtifactsMB))
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                    Button(isSel ? "Selected" : "Select") {
                                        selectedProjectPath = proj.path
                                    }
                                    .controlSize(.small)
                                    .disabled(isSel)
                                }
                                Divider()
                            }
                        }
                        .padding(6)
                    }

                    if let proj = activeProject {
                        GroupBox("Actions for \(proj.name)") {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 14) {
                                    LegendDot(color: .blue, label: String(format: "build: %.0f MB", proj.buildMB))
                                    LegendDot(color: .teal, label: String(format: ".dart_tool: %.0f MB", proj.dartToolMB))
                                    LegendDot(color: .orange, label: String(format: "ios/Pods: %.0f MB", proj.podsMB))
                                    LegendDot(color: .purple, label: String(format: "android/.gradle: %.0f MB", proj.androidGradleMB))
                                }
                                .font(.caption)

                                HStack(spacing: 8) {
                                    ForEach(ProjectCommand.allCases) { cmd in
                                        Button(cmd.rawValue) {
                                            optimizer.runProjectCommand(projectPath: proj.path, command: cmd, monitor: monitor)
                                        }
                                        .disabled(optimizer.isRunningProjectCmd)
                                    }
                                }
                            }
                            .padding(6)
                        }
                    }

                    if !optimizer.projectOutput.isEmpty {
                        GroupBox("Command Output") {
                            ScrollView {
                                Text(optimizer.projectOutput)
                                    .font(.system(.caption, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(height: 180)
                            .padding(6)
                        }
                    }
                }
            }
            .padding(18)
        }
    }

    private func pickProjectFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Select Flutter Project"
        if panel.runModal() == .OK, let url = panel.url {
            selectedProjectPath = url.path
            monitor.refreshEnvironment(customProjectPath: url.path)
        }
    }

    // MARK: - Processes

    private var filteredProcesses: [ProcessEntry] {
        monitor.processes.filter { proc in
            (!devOnly || proc.isFlutterRelated) &&
            (!zombiesOnly || proc.isZombieCandidate) &&
            (searchText.isEmpty || proc.name.localizedCaseInsensitiveContains(searchText) || proc.fullCommand.localizedCaseInsensitiveContains(searchText))
        }
    }

    private var processesContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                TextField("Search processes...", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 240)

                Toggle("Flutter & Dev Only", isOn: $devOnly)
                    .toggleStyle(.checkbox)

                Toggle("Zombies / Daemons", isOn: $zombiesOnly)
                    .toggleStyle(.checkbox)

                Spacer()

                Button {
                    monitor.refreshFast()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
            .padding(14)

            Divider()

            Table(filteredProcesses) {
                TableColumn("Process") { proc in
                    HStack(spacing: 6) {
                        if proc.isZombieCandidate {
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        } else if proc.isFlutterRelated {
                            Image(systemName: "hammer.fill")
                                .font(.caption2)
                                .foregroundStyle(Color.accentColor)
                        }
                        Text(proc.name).help(proc.fullCommand)
                    }
                }
                TableColumn("PID") { proc in
                    Text("\(proc.id)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }.width(65)

                TableColumn("RAM") { proc in
                    Text(String(format: "%.1f MB", proc.rssMB))
                        .font(.system(.caption, design: .monospaced))
                }.width(85)

                TableColumn("CPU") { proc in
                    Text(String(format: "%.1f%%", proc.cpuPercent))
                        .font(.system(.caption, design: .monospaced))
                }.width(65)

                TableColumn("Action") { proc in
                    if proc.bundleOrAppName != nil || proc.isFlutterRelated {
                        Button("Quit") {
                            optimizer.terminateProcess(proc, monitor: monitor)
                        }
                        .controlSize(.small)
                        .disabled(optimizer.isBusy || proc.name == "FlutterPulse")
                    } else {
                        Text("—").foregroundStyle(.tertiary)
                    }
                }.width(70)
            }
        }
    }

    // MARK: - Optimize & Settings

    private var optimizeContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("Alerts & Thresholds") {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("Send macOS notification on Critical RAM Pressure or High Swap", isOn: $highRamAlertsEnabled)
                        HStack {
                            Text(String(format: "Swap Alert Threshold: %.1f GB", swapAlertThresholdGB))
                                .font(.callout)
                            Slider(value: $swapAlertThresholdGB, in: 1.0...4.0, step: 0.5)
                                .frame(maxWidth: 240)
                        }
                    }
                    .padding(6)
                }

                GroupBox("Flutter & Android Configuration") {
                    VStack(alignment: .leading, spacing: 10) {
                        StatusRow(label: "Flutter SDK", value: "\(monitor.flutterStatus.flutterVersion) (Dart \(monitor.flutterStatus.dartVersion))", ok: true)
                        StatusRow(label: "Xcode.app", value: monitor.flutterStatus.xcodeInstalled ? "Installed" : "Not Installed", ok: monitor.flutterStatus.xcodeInstalled)
                        StatusRow(label: "Android SDK", value: monitor.flutterStatus.androidSdkPath ?? "Not Installed", ok: monitor.flutterStatus.androidSdkPath != nil)

                        Divider()

                        HStack(spacing: 12) {
                            Button(monitor.flutterStatus.androidEnabled ? "Disable Android Target" : "Enable Android Target") {
                                optimizer.toggleFlutterFlag("android", enabled: !monitor.flutterStatus.androidEnabled, monitor: monitor)
                            }
                            .disabled(optimizer.isBusy)

                            Button(monitor.flutterStatus.arm64OnlyEnabled ? "Disable macOS arm64-only" : "Enable macOS arm64-only") {
                                optimizer.toggleFlutterFlag("macos-arm64-only", enabled: !monitor.flutterStatus.arm64OnlyEnabled, monitor: monitor)
                            }
                            .disabled(optimizer.isBusy)

                            Button(monitor.flutterStatus.gradleOptimized ? "Gradle 2 GB Cap Applied" : "Apply 2 GB Gradle Cap") {
                                optimizer.applyGradleMemoryCap(monitor: monitor)
                            }
                            .disabled(optimizer.isBusy)
                        }
                    }
                    .padding(6)
                }

                GroupBox("Web Admin Panel (Localhost Dashboard & API)") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(webAdmin.isRunning ? Color.green : Color.secondary)
                                .frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(webAdmin.isRunning ? "Running at \(webAdmin.urlString)" : "Web Admin Server Stopped")
                                    .font(.callout.weight(.medium))
                                Text("Manage system metrics, emulators, tasks/Kanban, R&D, meetings, links, assets & cloud backups from your browser (bound strictly to 127.0.0.1).")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("Auto-Start", isOn: $webAdminEnabled)
                                .toggleStyle(.switch)
                                .labelsHidden()
                                .onChange(of: webAdminEnabled) { _, on in
                                    if on { webAdmin.start(port: webAdmin.port) } else { webAdmin.stop() }
                                }
                            Button("Copy URL") {
                                copyToClipboard(webAdmin.urlString)
                            }
                            Button("Open Web Admin") {
                                webAdminEnabled = true
                                webAdmin.openInBrowser()
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        if !webAdmin.lastError.isEmpty {
                            Text("Server notice: \(webAdmin.lastError)")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }

                        Divider()

                        HStack(spacing: 10) {
                            Image(systemName: webAdmin.authToken.isEmpty ? "lock.open" : "lock.fill")
                                .foregroundStyle(webAdmin.authToken.isEmpty ? Color.secondary : Color.green)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(webAdmin.authToken.isEmpty ? "Remote Auth Token: Off (Localhost open)" : "Remote Auth Token Active (Required for Cloudflare Tunnel / Pages)")
                                    .font(.caption.weight(.medium))
                                Text("Host Resources/WebAdmin free on Cloudflare Pages & connect securely via `cloudflared tunnel --url \(webAdmin.urlString)`")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if webAdmin.authToken.isEmpty {
                                Button("Generate Auth Token") {
                                    webAdmin.generateAuthToken()
                                }
                                .controlSize(.small)
                            } else {
                                Button("Copy Token") {
                                    copyToClipboard(webAdmin.authToken)
                                }
                                .controlSize(.small)
                                Button("Clear Token") {
                                    webAdmin.setAuthToken("")
                                }
                                .controlSize(.small)
                            }
                            Button("Copy Tunnel Cmd") {
                                copyToClipboard("cloudflared tunnel --url \(webAdmin.urlString)")
                            }
                            .controlSize(.small)
                        }
                    }
                    .padding(6)
                }

                GroupBox("Storage Cleanup & Diagnostics") {
                    VStack(alignment: .leading, spacing: 10) {
                        ActionRowButton(
                            title: "Clear Xcode DerivedData",
                            detail: String(format: "Currently %.0f MB", monitor.flutterStatus.derivedDataMB),
                            systemImage: "trash",
                            disabled: optimizer.isBusy
                        ) { optimizer.cleanDerivedData(monitor: monitor) }

                        ActionRowButton(
                            title: "Clear Gradle Caches (~/.gradle/caches)",
                            detail: String(format: "Currently %.0f MB — stops daemons first", monitor.flutterStatus.gradleCacheMB),
                            systemImage: "externaldrive.badge.minus",
                            disabled: optimizer.isBusy
                        ) { optimizer.cleanGradleCaches(monitor: monitor) }

                        ActionRowButton(
                            title: "Remove Unavailable Simulators",
                            detail: "Deletes outdated simulator devices",
                            systemImage: "iphone.gen1.slash",
                            disabled: optimizer.isBusy
                        ) { optimizer.deleteUnavailableSimulators(monitor: monitor) }

                        ActionRowButton(
                            title: "Prune Homebrew Cache",
                            detail: String(format: "Reclaims ~%.0f MB", monitor.flutterStatus.brewCacheMB),
                            systemImage: "shippingbox",
                            disabled: optimizer.isBusy
                        ) { optimizer.pruneHomebrewCache(monitor: monitor) }

                        ActionRowButton(
                            title: "Run Flutter Doctor",
                            detail: "Verify Flutter, Xcode, Android, and simulators",
                            systemImage: "stethoscope",
                            disabled: optimizer.isBusy
                        ) { optimizer.runFlutterDoctor(monitor: monitor) }
                    }
                    .padding(6)
                }

                if let latest = optimizer.logs.first {
                    GroupBox("Latest Output: \(latest.title)") {
                        Text(latest.detail)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(6)
                    }
                }
            }
            .padding(18)
        }
    }
}

// MARK: - Subviews

private struct StatusPill: View {
    let label: String
    let color: Color
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(color.opacity(0.12), in: Capsule())
        .overlay(Capsule().stroke(color.opacity(0.35), lineWidth: 1))
    }
}

private struct MetricCard: View {
    let title: String
    let value: String
    let subtitle: String
    let accent: Color
    let systemImage: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(title, systemImage: systemImage)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Circle().fill(accent).frame(width: 7, height: 7)
            }
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.18), lineWidth: 1))
    }
}

private struct LegendDot: View {
    let color: Color
    let label: String
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).foregroundStyle(.secondary)
        }
    }
}

private struct SparklineView: View {
    let values: [Double]
    let color: Color

    var body: some View {
        Canvas { context, size in
            guard values.count > 1 else { return }
            var path = Path()
            let stepX = size.width / CGFloat(max(1, values.count - 1))
            for (idx, val) in values.enumerated() {
                let x = CGFloat(idx) * stepX
                let clamped = min(100, max(0, val)) / 100.0
                let y = size.height - (CGFloat(clamped) * (size.height - 6)) - 3
                if idx == 0 { path.move(to: CGPoint(x: x, y: y)) }
                else { path.addLine(to: CGPoint(x: x, y: y)) }
            }
            context.stroke(path, with: .color(color), lineWidth: 2)

            var fill = path
            fill.addLine(to: CGPoint(x: size.width, y: size.height))
            fill.addLine(to: CGPoint(x: 0, y: size.height))
            fill.closeSubpath()
            context.fill(fill, with: .color(color.opacity(0.14)))
        }
        .frame(maxWidth: .infinity)
    }
}

private struct ActionRowButton: View {
    let title: String
    let detail: String
    let systemImage: String
    let disabled: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .frame(width: 20)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.callout.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Run", action: action)
                .controlSize(.small)
                .disabled(disabled)
        }
    }
}

private struct StatusRow: View {
    let label: String
    let value: String
    let ok: Bool

    var body: some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            HStack(spacing: 5) {
                Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(ok ? .green : .orange)
                Text(value)
                    .font(.system(.callout, design: .monospaced))
            }
        }
        .font(.callout)
    }
}
