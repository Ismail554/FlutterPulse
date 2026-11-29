import Foundation
import SwiftUI

enum MemoryPressureLevel: Int, Sendable {
    case normal = 1
    case warning = 2
    case critical = 4

    var label: String {
        switch self {
        case .normal: return "Normal"
        case .warning: return "Tight"
        case .critical: return "Critical"
        }
    }

    var color: Color {
        switch self {
        case .normal: return .green
        case .warning: return .orange
        case .critical: return .red
        }
    }

    var nsColor: NSColor {
        switch self {
        case .normal: return .systemGreen
        case .warning: return .systemOrange
        case .critical: return .systemRed
        }
    }
}

enum ThermalStatusLevel: Int, Sendable {
    case nominal = 0
    case fair = 1
    case serious = 2
    case critical = 3

    init(from state: ProcessInfo.ThermalState) {
        switch state {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .nominal
        }
    }

    var label: String {
        switch self {
        case .nominal: return "Cool (Nominal)"
        case .fair: return "Warm (Fair)"
        case .serious: return "Hot (Serious)"
        case .critical: return "Throttling (Critical)"
        }
    }

    var color: Color {
        switch self {
        case .nominal: return .green
        case .fair: return .yellow
        case .serious: return .orange
        case .critical: return .red
        }
    }
}

struct MemoryMetrics: Sendable {
    var totalBytes: UInt64 = 8 * 1024 * 1024 * 1024
    var activeBytes: UInt64 = 0
    var wiredBytes: UInt64 = 0
    var compressedBytes: UInt64 = 0
    var cachedBytes: UInt64 = 0
    var freeBytes: UInt64 = 0
    var swapUsedBytes: UInt64 = 0
    var swapTotalBytes: UInt64 = 0
    var pressure: MemoryPressureLevel = .normal

    var usedAppAndSystemBytes: UInt64 {
        activeBytes + wiredBytes + compressedBytes
    }

    var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, Double(usedAppAndSystemBytes) / Double(totalBytes))
    }

    var activeGB: Double { Double(activeBytes) / 1_073_741_824.0 }
    var wiredGB: Double { Double(wiredBytes) / 1_073_741_824.0 }
    var compressedGB: Double { Double(compressedBytes) / 1_073_741_824.0 }
    var cachedGB: Double { Double(cachedBytes) / 1_073_741_824.0 }
    var freeGB: Double { Double(freeBytes) / 1_073_741_824.0 }
    var usedGB: Double { Double(usedAppAndSystemBytes) / 1_073_741_824.0 }
    var totalGB: Double { Double(totalBytes) / 1_073_741_824.0 }
    var swapUsedGB: Double { Double(swapUsedBytes) / 1_073_741_824.0 }
}

struct CpuMetrics: Sendable {
    var userPercent: Double = 0
    var systemPercent: Double = 0
    var idlePercent: Double = 100

    var totalPercent: Double {
        min(100, max(0, userPercent + systemPercent))
    }
}

struct DiskMetrics: Sendable {
    var freeGB: Double = 0
    var totalGB: Double = 0
}

struct ProcessEntry: Identifiable, Hashable, Sendable {
    let id: Int32
    let name: String
    let fullCommand: String
    let rssMB: Double
    let cpuPercent: Double
    let isFlutterRelated: Bool
    let isZombieCandidate: Bool
    let bundleOrAppName: String?
}

struct SimulatorDevice: Identifiable, Hashable, Sendable {
    let id: String // UDID for iOS, AVD name for Android
    let name: String
    let runtime: String
    let isBooted: Bool
    let platform: Platform

    enum Platform: String, Sendable {
        case ios = "iOS Simulator"
        case android = "Android AVD"
    }
}

struct FlutterEnvironmentStatus: Sendable {
    var flutterVersion: String = "Checking..."
    var dartVersion: String = ""
    var bootedSimulators: Int = 0
    var bootedSimulatorNames: [String] = []
    var bootedAndroidEmulators: Int = 0
    var gradleDaemonCount: Int = 0
    var gradleDaemonMB: Double = 0
    var xcodeInstalled: Bool = false
    var androidSdkPath: String? = nil
    var arm64OnlyEnabled: Bool = false
    var androidEnabled: Bool = false
    var iosEnabled: Bool = true
    var gradleOptimized: Bool = false
    var derivedDataMB: Double = 0
    var gradleCacheMB: Double = 0
    var brewCacheMB: Double = 0
    var availableDevices: [SimulatorDevice] = []
}

struct ProjectSummary: Identifiable, Hashable, Sendable {
    var id: String { path }
    let name: String
    let path: String
    let buildMB: Double
    let dartToolMB: Double
    let podsMB: Double
    let androidGradleMB: Double

    var totalArtifactsMB: Double {
        buildMB + dartToolMB + podsMB + androidGradleMB
    }
}

struct ActionLogEntry: Identifiable, Sendable {
    let id = UUID()
    let timestamp: Date
    let title: String
    let detail: String
    let succeeded: Bool
}
