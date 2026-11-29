import AppKit
import Darwin
import Foundation

@MainActor
final class SystemMonitor: ObservableObject {
    @Published var memory = MemoryMetrics()
    @Published var cpu = CpuMetrics()
    @Published var disk = DiskMetrics()
    @Published var thermal = ThermalStatusLevel.nominal
    @Published var processes: [ProcessEntry] = []
    @Published var zombieCandidates: [ProcessEntry] = []
    @Published var flutterStatus = FlutterEnvironmentStatus()
    @Published var discoveredProjects: [ProjectSummary] = []
    @Published var ramHistory: [Double] = []
    @Published var cpuHistory: [Double] = []
    @Published var lastUpdated = Date()

    var highRamAlertsEnabled: Bool {
        UserDefaults.standard.object(forKey: "highRamAlertsEnabled") as? Bool ?? true
    }

    var swapAlertThresholdGB: Double {
        UserDefaults.standard.object(forKey: "swapAlertThresholdGB") as? Double ?? 2.0
    }

    private var timer: Timer?
    private var slowTimer: Timer?
    private var previousCpuInfo: [integer_t]?
    private var lastAlertDate: Date = .distantPast

    private let devKeywords = [
        "flutter", "dart", "simulator", "simctl", "xcode", "xcodebuild",
        "clang", "swift", "pod", "ruby", "antigravity", "coresimulator",
        "sourcekit", "lldb", "ibtool", "actool", "qemu", "emulator",
        "adb", "gradle", "kotlin", "android"
    ]

    private let zombieKeywords = [
        "flutter_tester", "gradledaemon", "qemu-system", "analysis_server.dart.snapshot",
        "sourcekitservice", "adb"
    ]

    init() {
        refreshFast()
        refreshEnvironment()
    }

    func start() {
        stop()
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshFast()
            }
        }
        slowTimer = Timer.scheduledTimer(withTimeInterval: 10.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshEnvironment()
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        slowTimer?.invalidate()
        slowTimer = nil
    }

    func refreshFast() {
        let mem = Self.sampleMemory()
        let cpuSample = sampleCpu()
        let diskSample = Self.sampleDisk()
        let thermalSample = ThermalStatusLevel(from: ProcessInfo.processInfo.thermalState)

        self.memory = mem
        self.cpu = cpuSample
        self.disk = diskSample
        self.thermal = thermalSample
        self.lastUpdated = Date()

        ramHistory.append(mem.usedFraction * 100.0)
        if ramHistory.count > 60 { ramHistory.removeFirst(ramHistory.count - 60) }

        cpuHistory.append(cpuSample.totalPercent)
        if cpuHistory.count > 60 { cpuHistory.removeFirst(cpuHistory.count - 60) }

        checkMemoryAlert(mem: mem)

        let keywords = devKeywords
        let zKeywords = zombieKeywords
        Task.detached(priority: .utility) {
            let list = Self.sampleProcesses(devKeywords: keywords, zombieKeywords: zKeywords)
            let zombies = list.filter { $0.isZombieCandidate }
            let gradleProcs = list.filter { $0.fullCommand.lowercased().contains("gradledaemon") }
            let androidEmuCount = list.filter {
                let l = $0.fullCommand.lowercased()
                return l.contains("qemu-system") || l.contains("/emulator/qemu")
            }.count

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.processes = list
                self.zombieCandidates = zombies
                self.flutterStatus.gradleDaemonCount = gradleProcs.count
                self.flutterStatus.gradleDaemonMB = gradleProcs.reduce(0) { $0 + $1.rssMB }
                self.flutterStatus.bootedAndroidEmulators = androidEmuCount
            }
        }
    }

    func refreshEnvironment(customProjectPath: String? = nil) {
        Task.detached(priority: .utility) {
            let status = Self.sampleFlutterEnvironment()
            let projects = Self.scanProjects(extraPath: customProjectPath)
            await MainActor.run { [weak self] in
                guard let self else { return }
                var updated = status
                updated.gradleDaemonCount = self.flutterStatus.gradleDaemonCount
                updated.gradleDaemonMB = self.flutterStatus.gradleDaemonMB
                updated.bootedAndroidEmulators = self.flutterStatus.bootedAndroidEmulators
                self.flutterStatus = updated
                self.discoveredProjects = projects
            }
        }
    }

    private func checkMemoryAlert(mem: MemoryMetrics) {
        guard highRamAlertsEnabled else { return }
        let shouldAlert = mem.pressure == .critical || mem.swapUsedGB >= swapAlertThresholdGB
        guard shouldAlert, Date().timeIntervalSince(lastAlertDate) > 180 else { return }
        lastAlertDate = Date()

        let title = mem.pressure == .critical ? "Critical RAM Pressure" : "High Swap Usage"
        let msg = String(format: "%.2f / %.0f GB used · Swap %.2f GB. Open FlutterPulse to optimize.", mem.usedGB, mem.totalGB, mem.swapUsedGB)
        Task.detached(priority: .utility) {
            let script = "display notification \"\(msg)\" with title \"FlutterPulse: \(title)\""
            _ = Self.runSync("/usr/bin/osascript", args: ["-e", script])
        }
    }

    // MARK: - Mach / Sysctl Samplers

    private static func sampleMemory() -> MemoryMetrics {
        var m = MemoryMetrics()

        var totalMem: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        if sysctlbyname("hw.memsize", &totalMem, &size, nil, 0) == 0 {
            m.totalBytes = totalMem
        }

        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let pSize = UInt64(pageSize)

        var vmStat = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kerr = withUnsafeMutablePointer(to: &vmStat) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }

        if kerr == KERN_SUCCESS {
            let active = UInt64(vmStat.active_count) * pSize
            let inactive = UInt64(vmStat.inactive_count) * pSize
            let wired = UInt64(vmStat.wire_count) * pSize
            let compressed = UInt64(vmStat.compressor_page_count) * pSize
            let speculative = UInt64(vmStat.speculative_count) * pSize
            let free = UInt64(vmStat.free_count) * pSize
            let purgeable = UInt64(vmStat.purgeable_count) * pSize
            let external = UInt64(vmStat.external_page_count) * pSize

            m.activeBytes = active
            m.wiredBytes = wired
            m.compressedBytes = compressed
            m.cachedBytes = external + purgeable + inactive
            m.freeBytes = free + speculative
        }

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 {
            m.swapUsedBytes = UInt64(swap.xsu_used)
            m.swapTotalBytes = UInt64(swap.xsu_total)
        }

        var pressureVal: Int32 = 1
        var pValSize = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &pressureVal, &pValSize, nil, 0) == 0 {
            m.pressure = MemoryPressureLevel(rawValue: Int(pressureVal)) ?? .normal
        } else {
            if m.usedFraction > 0.88 { m.pressure = .critical }
            else if m.usedFraction > 0.76 { m.pressure = .warning }
            else { m.pressure = .normal }
        }

        return m
    }

    private func sampleCpu() -> CpuMetrics {
        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCpuInfo: mach_msg_type_number_t = 0

        let result = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUs,
            &cpuInfo,
            &numCpuInfo
        )
        guard result == KERN_SUCCESS, let info = cpuInfo else {
            return CpuMetrics()
        }
        defer {
            let size = vm_size_t(numCpuInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }

        let current = Array(UnsafeBufferPointer(start: info, count: Int(numCpuInfo)))
        guard let prev = previousCpuInfo, prev.count == current.count else {
            previousCpuInfo = current
            return CpuMetrics()
        }
        previousCpuInfo = current

        var userTicks: Double = 0
        var sysTicks: Double = 0
        var idleTicks: Double = 0
        var niceTicks: Double = 0

        let strideCount = Int(CPU_STATE_MAX)
        for core in 0..<Int(numCPUs) {
            let base = core * strideCount
            let du = Double(max(0, Int64(current[base + Int(CPU_STATE_USER)]) - Int64(prev[base + Int(CPU_STATE_USER)])))
            let ds = Double(max(0, Int64(current[base + Int(CPU_STATE_SYSTEM)]) - Int64(prev[base + Int(CPU_STATE_SYSTEM)])))
            let di = Double(max(0, Int64(current[base + Int(CPU_STATE_IDLE)]) - Int64(prev[base + Int(CPU_STATE_IDLE)])))
            let dn = Double(max(0, Int64(current[base + Int(CPU_STATE_NICE)]) - Int64(prev[base + Int(CPU_STATE_NICE)])))
            userTicks += du
            sysTicks += ds
            idleTicks += di
            niceTicks += dn
        }

        let total = userTicks + sysTicks + idleTicks + niceTicks
        guard total > 0 else { return CpuMetrics() }

        return CpuMetrics(
            userPercent: ((userTicks + niceTicks) / total) * 100.0,
            systemPercent: (sysTicks / total) * 100.0,
            idlePercent: (idleTicks / total) * 100.0
        )
    }

    private static func sampleDisk() -> DiskMetrics {
        let homeURL = FileManager.default.homeDirectoryForCurrentUser
        do {
            let vals = try homeURL.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
            let avail = Double(vals.volumeAvailableCapacityForImportantUsage ?? 0) / 1_000_000_000.0
            let total = Double(vals.volumeTotalCapacity ?? 0) / 1_000_000_000.0
            return DiskMetrics(freeGB: avail, totalGB: total)
        } catch {
            return DiskMetrics()
        }
    }

    nonisolated private static func sampleProcesses(devKeywords: [String], zombieKeywords: [String]) -> [ProcessEntry] {
        let output = runSync("/bin/ps", args: ["-axo", "pid=,rss=,%cpu=,comm="])
        var entries: [ProcessEntry] = []

        for line in output.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let parts = trimmed.split(maxSplits: 3, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
            guard parts.count == 4,
                  let pid = Int32(parts[0]),
                  let rssKB = Double(parts[1]),
                  let cpu = Double(parts[2]) else { continue }

            let rssMB = rssKB / 1024.0
            if rssMB < 8.0 { continue }

            let fullCmd = String(parts[3])
            let baseName = URL(fileURLWithPath: fullCmd).lastPathComponent
            let lower = fullCmd.lowercased()
            let isDev = devKeywords.contains(where: { lower.contains($0) })
            let isZombie = zombieKeywords.contains(where: { lower.contains($0) })

            var appName: String? = nil
            if let range = fullCmd.range(of: ".app/") {
                let prefix = String(fullCmd[..<range.upperBound])
                appName = URL(fileURLWithPath: prefix).deletingPathExtension().lastPathComponent
            }

            entries.append(ProcessEntry(
                id: pid,
                name: appName ?? baseName,
                fullCommand: fullCmd,
                rssMB: rssMB,
                cpuPercent: cpu,
                isFlutterRelated: isDev,
                isZombieCandidate: isZombie,
                bundleOrAppName: appName
            ))
        }

        return entries.sorted { $0.rssMB > $1.rssMB }
    }

    nonisolated private static func sampleFlutterEnvironment() -> FlutterEnvironmentStatus {
        var s = FlutterEnvironmentStatus()
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser

        s.xcodeInstalled = fm.fileExists(atPath: "/Applications/Xcode.app")

        // Detect Android SDK path
        let androidCandidates = [
            ProcessInfo.processInfo.environment["ANDROID_HOME"],
            ProcessInfo.processInfo.environment["ANDROID_SDK_ROOT"],
            home.appendingPathComponent("Library/Android/sdk").path,
            "/opt/homebrew/share/android-commandlinetools"
        ].compactMap { $0 }
        s.androidSdkPath = androidCandidates.first(where: { fm.fileExists(atPath: $0) })

        let versionCandidates = [
            "/opt/homebrew/share/flutter/bin/cache/flutter.version.json",
            "/usr/local/share/flutter/bin/cache/flutter.version.json",
            home.appendingPathComponent("fvm/default/bin/cache/flutter.version.json").path,
            home.appendingPathComponent("development/flutter/bin/cache/flutter.version.json").path,
            home.appendingPathComponent("flutter/bin/cache/flutter.version.json").path
        ]
        if let foundPath = versionCandidates.first(where: { fm.fileExists(atPath: $0) }),
           let data = fm.contents(atPath: foundPath),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            s.flutterVersion = (obj["frameworkVersion"] as? String) ?? "Installed"
            s.dartVersion = (obj["dartSdkVersion"] as? String) ?? ""
        } else if OptimizerService.resolveBinary("flutter") != nil {
            s.flutterVersion = "Installed"
        } else {
            s.flutterVersion = "Not Found"
        }

        let flutterSettingsURL = home.appendingPathComponent(".config/flutter/settings")
        if let data = try? Data(contentsOf: flutterSettingsURL),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            s.arm64OnlyEnabled = (obj["enable-macos-arm64-only"] as? Bool) ?? false
            s.androidEnabled = (obj["enable-android"] as? Bool) ?? true
            s.iosEnabled = (obj["enable-ios"] as? Bool) ?? true
        } else {
            s.androidEnabled = true
            s.iosEnabled = true
        }

        // Check ~/.gradle/gradle.properties optimization
        let gradlePropsURL = home.appendingPathComponent(".gradle/gradle.properties")
        if let txt = try? String(contentsOf: gradlePropsURL, encoding: .utf8) {
            s.gradleOptimized = txt.contains("-Xmx2048m") || txt.contains("-Xmx1536m")
        }

        var devices: [SimulatorDevice] = []

        // iOS Simulators
        if s.xcodeInstalled {
            let simOut = runSync("/usr/bin/xcrun", args: ["simctl", "list", "devices", "available", "-j"])
            if let data = simOut.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let devMap = json["devices"] as? [String: [[String: Any]]] {
                var bootedNames: [String] = []
                for (runtimeKey, list) in devMap {
                    let cleanRuntime = runtimeKey
                        .replacingOccurrences(of: "com.apple.CoreSimulator.SimRuntime.", with: "")
                        .replacingOccurrences(of: "-", with: " ")
                    for dev in list {
                        guard let name = dev["name"] as? String,
                              let udid = dev["udid"] as? String else { continue }
                        let state = (dev["state"] as? String) ?? "Shutdown"
                        let booted = (state == "Booted")
                        if booted { bootedNames.append(name) }
                        if cleanRuntime.lowercased().contains("ios") {
                            devices.append(SimulatorDevice(
                                id: udid,
                                name: name,
                                runtime: cleanRuntime,
                                isBooted: booted,
                                platform: .ios
                            ))
                        }
                    }
                }
                s.bootedSimulatorNames = bootedNames
                s.bootedSimulators = bootedNames.count
            }
        }

        // Android AVDs (from ~/.android/avd/*.ini) with live running check
        let runningPs = runSync("/bin/ps", args: ["-axo", "command"])
        let avdDir = home.appendingPathComponent(".android/avd")
        if let files = try? fm.contentsOfDirectory(at: avdDir, includingPropertiesForKeys: nil) {
            for f in files where f.pathExtension == "ini" {
                let name = f.deletingPathExtension().lastPathComponent
                let booted = runningPs.contains("-avd \(name)") || runningPs.contains("@\(name)")
                devices.append(SimulatorDevice(
                    id: name,
                    name: name.replacingOccurrences(of: "_", with: " "),
                    runtime: "Android AVD",
                    isBooted: booted,
                    platform: .android
                ))
            }
        }

        s.availableDevices = devices.sorted {
            if $0.isBooted != $1.isBooted { return $0.isBooted }
            if $0.platform != $1.platform { return $0.platform == .ios }
            return $0.name < $1.name
        }

        s.derivedDataMB = directorySizeMB(home.appendingPathComponent("Library/Developer/Xcode/DerivedData"))
        s.gradleCacheMB = directorySizeMB(home.appendingPathComponent(".gradle/caches"))
        s.brewCacheMB = directorySizeMB(home.appendingPathComponent("Library/Caches/Homebrew/downloads"))

        return s
    }

    nonisolated private static func scanProjects(extraPath: String?) -> [ProjectSummary] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var candidateDirs: [URL] = []

        let scratchRoot = home.appendingPathComponent(".gemini/antigravity/scratch")
        if let children = try? fm.contentsOfDirectory(at: scratchRoot, includingPropertiesForKeys: [.isDirectoryKey]) {
            candidateDirs.append(contentsOf: children)
        }
        if let extraPath, !extraPath.isEmpty {
            candidateDirs.insert(URL(fileURLWithPath: extraPath), at: 0)
        }

        var seen = Set<String>()
        var results: [ProjectSummary] = []

        for dir in candidateDirs {
            let path = dir.standardizedFileURL.path
            guard !seen.contains(path) else { continue }
            seen.insert(path)

            let pubspec = dir.appendingPathComponent("pubspec.yaml")
            guard fm.fileExists(atPath: pubspec.path) else { continue }

            results.append(ProjectSummary(
                name: dir.lastPathComponent,
                path: path,
                buildMB: directorySizeMB(dir.appendingPathComponent("build")),
                dartToolMB: directorySizeMB(dir.appendingPathComponent(".dart_tool")),
                podsMB: directorySizeMB(dir.appendingPathComponent("ios/Pods")),
                androidGradleMB: directorySizeMB(dir.appendingPathComponent("android/.gradle"))
            ))
        }

        return results
    }

    nonisolated private static func directorySizeMB(_ url: URL) -> Double {
        guard FileManager.default.fileExists(atPath: url.path) else { return 0 }
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles],
            errorHandler: nil
        ) else { return 0 }

        var bytes: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let vals = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
               vals.isRegularFile == true,
               let size = vals.fileSize {
                bytes += Int64(size)
            }
        }
        return Double(bytes) / 1_048_576.0
    }

    nonisolated static func runSync(_ launchPath: String, args: [String]) -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: launchPath)
        proc.arguments = args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }
}
