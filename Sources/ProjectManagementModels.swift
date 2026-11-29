import Foundation
import SwiftUI

enum PMTaskStatus: String, Codable, CaseIterable, Identifiable, Sendable {
    case pending = "Pending"
    case upcoming = "Upcoming"
    case inProgress = "In Progress"
    case completed = "Completed"

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .pending: return .orange
        case .upcoming: return .blue
        case .inProgress: return .purple
        case .completed: return .green
        }
    }

    var icon: String {
        switch self {
        case .pending: return "clock"
        case .upcoming: return "calendar"
        case .inProgress: return "play.circle.fill"
        case .completed: return "checkmark.circle.fill"
        }
    }
}

enum PMTaskPriority: String, Codable, CaseIterable, Identifiable, Sendable {
    case low = "Low"
    case medium = "Medium"
    case high = "High"
    case critical = "Critical"

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .low: return .secondary
        case .medium: return .blue
        case .high: return .orange
        case .critical: return .red
        }
    }
}

struct PMTask: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var projectPath: String
    var title: String
    var notes: String = ""
    var status: PMTaskStatus = .pending
    var priority: PMTaskPriority = .medium
    var category: String = "Feature"
    var startDate: Date = Date()
    var dueDate: Date = Calendar.current.date(byAdding: .day, value: 3, to: Date()) ?? Date()
    var createdAt: Date = Date()
    var completedAt: Date? = nil

    var isOverdue: Bool {
        status != .completed && Calendar.current.startOfDay(for: dueDate) < Calendar.current.startOfDay(for: Date())
    }
}

struct DailyLogEntry: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var projectPath: String
    var date: Date = Date()
    var summary: String
    var blockers: String = ""
    var nextSteps: String = ""
    var hoursWorked: Double = 1.0
    var tag: String = "Development"
}

struct TrackedSecretFile: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var projectPath: String
    var relativePath: String
    var absolutePath: String
    var sizeBytes: Int64
    var modifiedAt: Date
    var isGitIgnored: Bool
    var isCustomAdded: Bool = false
}

struct SecretBackupRecord: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var projectPath: String
    var projectName: String
    var destinationRoot: String
    var snapshotPath: String
    var fileCount: Int
    var totalBytes: Int64
    var encrypted: Bool
    var createdAt: Date = Date()
}

struct PMStoreData: Codable, Sendable {
    var tasks: [PMTask] = []
    var dailyLogs: [DailyLogEntry] = []
    var customSecretPaths: [String: [String]] = [:] // projectPath -> [absolutePath]
    var backupDrivePath: String = ""
    var backupRecords: [SecretBackupRecord] = []
}
