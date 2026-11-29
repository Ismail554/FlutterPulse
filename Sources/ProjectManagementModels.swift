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

// MARK: - Links & Git Context

enum ProjectLinkCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case repository = "Git Repo"
    case docs = "Documentation"
    case backend = "Backend / Firebase"
    case cicd = "CI/CD & Store"
    case api = "API / Postman"
    case reference = "Reference"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .repository: return "chevron.left.forwardslash.chevron.right"
        case .docs: return "doc.text"
        case .backend: return "server.rack"
        case .cicd: return "shippingbox"
        case .api: return "network"
        case .reference: return "bookmark"
        }
    }

    var color: Color {
        switch self {
        case .repository: return .purple
        case .docs: return .blue
        case .backend: return .orange
        case .cicd: return .green
        case .api: return .teal
        case .reference: return .indigo
        }
    }
}

struct ProjectLinkItem: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var projectPath: String
    var title: String
    var urlOrPath: String
    var category: ProjectLinkCategory = .reference
    var notes: String = ""
    var isLocalPath: Bool = false
    var createdAt: Date = Date()
}

struct GitRepoStatus: Sendable, Equatable {
    var isGitRepo: Bool = false
    var remoteURL: String = ""
    var browserURL: String = ""
    var currentBranch: String = ""
    var dirtyCount: Int = 0
    var lastCommitSummary: String = ""
    var aheadBehind: String = ""
}

// MARK: - Assets Links & Local Asset Folders

enum AssetSourceKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case figma = "Figma"
    case drive = "Drive / Cloud"
    case iconPack = "Icons / Lottie"
    case localFolder = "Local Folder"
    case other = "Other"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .figma: return "paintbrush.pointed"
        case .drive: return "icloud"
        case .iconPack: return "sparkles.rectangle.stack"
        case .localFolder: return "folder"
        case .other: return "photo.on.rectangle.angled"
        }
    }

    var color: Color {
        switch self {
        case .figma: return .pink
        case .drive: return .blue
        case .iconPack: return .purple
        case .localFolder: return .orange
        case .other: return .teal
        }
    }
}

struct ProjectAssetLink: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var projectPath: String
    var title: String
    var location: String
    var kind: AssetSourceKind = .figma
    var notes: String = ""
    var createdAt: Date = Date()
}

struct LocalAssetFolder: Identifiable, Hashable, Sendable {
    var id: String { absolutePath }
    var relativePath: String
    var absolutePath: String
    var fileCount: Int
    var sizeBytes: Int64
}

// MARK: - R&D Hub

enum RnDStatus: String, Codable, CaseIterable, Identifiable, Sendable {
    case exploring = "Exploring"
    case prototyping = "Prototyping"
    case decided = "Decided"
    case archived = "Archived"

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .exploring: return .blue
        case .prototyping: return .orange
        case .decided: return .green
        case .archived: return .secondary
        }
    }

    var icon: String {
        switch self {
        case .exploring: return "magnifyingglass.circle"
        case .prototyping: return "flask"
        case .decided: return "checkmark.seal.fill"
        case .archived: return "archivebox"
        }
    }
}

struct RnDEntry: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var projectPath: String
    var title: String
    var topic: String = "Architecture"
    var status: RnDStatus = .exploring
    var hypothesis: String = ""
    var findings: String = ""
    var decision: String = ""
    var referenceLinks: [String] = []
    var updatedAt: Date = Date()
}

// MARK: - Meeting Notes

enum MeetingType: String, Codable, CaseIterable, Identifiable, Sendable {
    case standup = "Standup"
    case planning = "Sprint Planning"
    case client = "Client Review"
    case architecture = "Architecture"
    case retro = "Retrospective"

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .standup: return .blue
        case .planning: return .purple
        case .client: return .orange
        case .architecture: return .teal
        case .retro: return .green
        }
    }

    var icon: String {
        switch self {
        case .standup: return "person.2"
        case .planning: return "calendar.badge.clock"
        case .client: return "briefcase"
        case .architecture: return "cpu"
        case .retro: return "arrow.triangle.2.circlepath"
        }
    }
}

struct MeetingActionItem: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var title: String
    var owner: String = ""
    var convertedToTask: Bool = false
}

struct MeetingNote: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var projectPath: String
    var title: String
    var meetingType: MeetingType = .standup
    var date: Date = Date()
    var attendees: String = ""
    var notes: String = ""
    var decisions: String = ""
    var actionItems: [MeetingActionItem] = []
}

// MARK: - Free Cloud Hosting & Backup Models (Cloudflare R2 / S3 / GitHub Private Vault)

enum CloudBackupProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    case cloudflareR2 = "Cloudflare R2 (10 GB Free)"
    case githubPrivate = "GitHub Private Vault (Free)"
    case backblazeB2 = "Backblaze B2 (10 GB Free)"
    case customS3 = "Custom S3-Compatible"

    var id: String { rawValue }

    var shortName: String {
        switch self {
        case .cloudflareR2: return "Cloudflare R2"
        case .githubPrivate: return "GitHub Vault"
        case .backblazeB2: return "Backblaze B2"
        case .customS3: return "S3-Compatible"
        }
    }

    var icon: String {
        switch self {
        case .cloudflareR2: return "cloud.bolt.fill"
        case .githubPrivate: return "lock.doc.fill"
        case .backblazeB2: return "externaldrive.fill.badge.icloud"
        case .customS3: return "server.rack"
        }
    }

    var isS3Compatible: Bool {
        self != .githubPrivate
    }
}

struct CloudBackupConfig: Codable, Hashable, Sendable {
    var provider: CloudBackupProvider = .cloudflareR2
    // Cloudflare R2 / S3-compatible fields (non-secret metadata stored in pm_store.json)
    var accountID: String = ""
    var customEndpoint: String = ""
    var bucketName: String = "flutterpulse-backups"
    var region: String = "auto"
    var keyPrefix: String = "flutterpulse"
    // GitHub Private Vault fields
    var githubRepo: String = "" // e.g. "Ismail554/flutterpulse-backup-vault"
    var githubBranch: String = "main"
    var includeWorkspaceData: Bool = true
    var includeProjectSecrets: Bool = true

    var resolvedEndpointURL: String {
        switch provider {
        case .cloudflareR2:
            var cleanID = accountID.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleanID.isEmpty {
                cleanID = customEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !cleanID.isEmpty else { return "" }
            // Smart normalization if user pasted full R2 endpoint URL or domain into Account ID
            if cleanID.hasPrefix("https://") || cleanID.hasPrefix("http://") {
                if let u = URL(string: cleanID), let scheme = u.scheme, let host = u.host {
                    return "\(scheme)://\(host)"
                }
                return cleanID.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            }
            if cleanID.contains(".r2.cloudflarestorage.com") {
                let host = cleanID.split(separator: "/").first.map(String.init) ?? cleanID
                return "https://\(host)"
            }
            return "https://\(cleanID).r2.cloudflarestorage.com"
        case .backblazeB2, .customS3:
            let ep = customEndpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            guard !ep.isEmpty else { return "" }
            return (ep.hasPrefix("http://") || ep.hasPrefix("https://")) ? ep : "https://\(ep)"
        case .githubPrivate:
            return "https://api.github.com"
        }
    }
}

struct CloudBackupCredentials: Codable, Sendable {
    var accessKeyID: String = ""
    var secretAccessKey: String = ""
}

struct CloudBackupRecord: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var provider: CloudBackupProvider
    var projectPath: String
    var projectName: String
    var remoteKey: String
    var bucketOrRepo: String
    var fileCount: Int
    var totalBytes: Int64
    var encrypted: Bool
    var includesWorkspace: Bool
    var createdAt: Date = Date()
}

struct RemoteCloudObject: Identifiable, Hashable, Sendable {
    var id: String { key }
    var key: String
    var sizeBytes: Int64
    var lastModified: String
    var provider: CloudBackupProvider
    var bucketOrRepo: String
}

struct PubspecInfo: Sendable, Equatable {
    var exists: Bool = false
    var packageName: String = ""
    var version: String = ""
    var sdkConstraint: String = ""
    var dependencyCount: Int = 0
    var devDependencyCount: Int = 0
    var usesBuildRunner: Bool = false
    var hasIosFolder: Bool = false
    var hasAndroidFolder: Bool = false
}

// MARK: - Portable Project Portfolio (Multi-Device Active & Recent Management)

enum ManagedProjectState: String, Codable, CaseIterable, Identifiable, Sendable {
    case active = "Active"
    case recent = "Recent"
    case onHold = "On Hold"
    case archived = "Archived"

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .active: return .green
        case .recent: return .blue
        case .onHold: return .orange
        case .archived: return .secondary
        }
    }

    var icon: String {
        switch self {
        case .active: return "bolt.circle.fill"
        case .recent: return "clock.arrow.circlepath"
        case .onHold: return "pause.circle.fill"
        case .archived: return "archivebox.fill"
        }
    }
}

struct ManagedProject: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var name: String
    var localPath: String
    var gitRemoteURL: String = ""
    var browserURL: String = ""
    var defaultBranch: String = "main"
    var state: ManagedProjectState = .active
    var stack: String = "Flutter"
    var notes: String = ""
    var isPinned: Bool = false
    var lastOpenedAt: Date = Date()
    var createdAt: Date = Date()
    var lastSyncedSecretsCount: Int = 0
    var lastSyncedAt: Date? = nil

    var existsLocally: Bool {
        !localPath.isEmpty && FileManager.default.fileExists(atPath: localPath)
    }
}

// MARK: - Persistent Store Data (Backwards-Compatible Decoding)

struct PMStoreData: Codable, Sendable {
    var tasks: [PMTask] = []
    var dailyLogs: [DailyLogEntry] = []
    var customSecretPaths: [String: [String]] = [:] // projectPath -> [absolutePath]
    var backupDrivePath: String = ""
    var backupRecords: [SecretBackupRecord] = []
    var resourceLinks: [ProjectLinkItem] = []
    var assetLinks: [ProjectAssetLink] = []
    var rndEntries: [RnDEntry] = []
    var meetingNotes: [MeetingNote] = []
    var cloudConfig: CloudBackupConfig = CloudBackupConfig()
    var cloudBackupRecords: [CloudBackupRecord] = []
    var managedProjects: [ManagedProject] = []
    var defaultCloneDirectory: String = ""
    var lastPortfolioSyncAt: Date? = nil
    var lastSyncedDeviceName: String = ""

    enum CodingKeys: String, CodingKey {
        case tasks, dailyLogs, customSecretPaths, backupDrivePath, backupRecords
        case resourceLinks, assetLinks, rndEntries, meetingNotes
        case cloudConfig, cloudBackupRecords
        case managedProjects, defaultCloneDirectory, lastPortfolioSyncAt, lastSyncedDeviceName
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tasks = try c.decodeIfPresent([PMTask].self, forKey: .tasks) ?? []
        dailyLogs = try c.decodeIfPresent([DailyLogEntry].self, forKey: .dailyLogs) ?? []
        customSecretPaths = try c.decodeIfPresent([String: [String]].self, forKey: .customSecretPaths) ?? [:]
        backupDrivePath = try c.decodeIfPresent(String.self, forKey: .backupDrivePath) ?? ""
        backupRecords = try c.decodeIfPresent([SecretBackupRecord].self, forKey: .backupRecords) ?? []
        resourceLinks = try c.decodeIfPresent([ProjectLinkItem].self, forKey: .resourceLinks) ?? []
        assetLinks = try c.decodeIfPresent([ProjectAssetLink].self, forKey: .assetLinks) ?? []
        rndEntries = try c.decodeIfPresent([RnDEntry].self, forKey: .rndEntries) ?? []
        meetingNotes = try c.decodeIfPresent([MeetingNote].self, forKey: .meetingNotes) ?? []
        cloudConfig = try c.decodeIfPresent(CloudBackupConfig.self, forKey: .cloudConfig) ?? CloudBackupConfig()
        cloudBackupRecords = try c.decodeIfPresent([CloudBackupRecord].self, forKey: .cloudBackupRecords) ?? []
        managedProjects = try c.decodeIfPresent([ManagedProject].self, forKey: .managedProjects) ?? []
        defaultCloneDirectory = try c.decodeIfPresent(String.self, forKey: .defaultCloneDirectory) ?? ""
        lastPortfolioSyncAt = try c.decodeIfPresent(Date.self, forKey: .lastPortfolioSyncAt)
        lastSyncedDeviceName = try c.decodeIfPresent(String.self, forKey: .lastSyncedDeviceName) ?? ""
    }
}
