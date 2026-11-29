import AppKit
import CryptoKit
import Foundation

@MainActor
final class ProjectManagementStore: ObservableObject {
    @Published var data = PMStoreData()
    @Published var scannedSecrets: [TrackedSecretFile] = []
    @Published var missingGitIgnoreRules: [String] = []
    @Published var statusMessage: String = ""
    @Published var isBusy = false

    // Live Project Context (Git + Local Assets)
    @Published var gitStatus = GitRepoStatus()
    @Published var localAssetFolders: [LocalAssetFolder] = []

    // Cloud Backup State
    @Published var cloudCredentials = CloudBackupCredentials()
    @Published var cloudStatusMessage: String = ""
    @Published var cloudIsBusy = false
    @Published var remoteCloudBackups: [RemoteCloudObject] = []
    @Published var detectedGitHubUser: String = ""

    private let storeURL: URL

    init() {
        let appSupport = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/FlutterPulse", isDirectory: true)
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        self.storeURL = appSupport.appendingPathComponent("pm_store.json")
        self.cloudCredentials = CloudBackupService.loadCredentials()
        load()
        detectGitHubAccount()
    }

    func load() {
        guard let raw = try? Data(contentsOf: storeURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode(PMStoreData.self, from: raw) {
            self.data = decoded
        }
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let encoded = try? encoder.encode(data) {
            try? encoded.write(to: storeURL, options: .atomic)
        }
    }

    // MARK: - Tasks

    func tasks(for projectPath: String) -> [PMTask] {
        data.tasks.filter { $0.projectPath == projectPath }
            .sorted {
                if $0.status == .completed && $1.status != .completed { return false }
                if $0.status != .completed && $1.status == .completed { return true }
                return $0.dueDate < $1.dueDate
            }
    }

    func addTask(_ task: PMTask) {
        data.tasks.append(task)
        save()
    }

    func updateTaskStatus(_ taskID: UUID, status: PMTaskStatus) {
        guard let idx = data.tasks.firstIndex(where: { $0.id == taskID }) else { return }
        data.tasks[idx].status = status
        data.tasks[idx].completedAt = (status == .completed) ? Date() : nil
        save()
    }

    func deleteTask(_ taskID: UUID) {
        data.tasks.removeAll { $0.id == taskID }
        save()
    }

    // MARK: - Daily Logs

    func logs(for projectPath: String) -> [DailyLogEntry] {
        data.dailyLogs.filter { $0.projectPath == projectPath }
            .sorted { $0.date > $1.date }
    }

    func addDailyLog(_ entry: DailyLogEntry) {
        data.dailyLogs.insert(entry, at: 0)
        save()
    }

    func deleteDailyLog(_ id: UUID) {
        data.dailyLogs.removeAll { $0.id == id }
        save()
    }

    // MARK: - Secret Files Discovery & .gitignore Check

    func scanSecrets(for projectPath: String) {
        guard !projectPath.isEmpty else {
            scannedSecrets = []
            missingGitIgnoreRules = []
            return
        }
        let custom = data.customSecretPaths[projectPath] ?? []
        Task.detached(priority: .utility) {
            let (files, missingRules) = Self.performSecretScan(projectPath: projectPath, customPaths: custom)
            await MainActor.run { [weak self] in
                self?.scannedSecrets = files
                self?.missingGitIgnoreRules = missingRules
            }
        }
    }

    func addCustomSecretFile(projectPath: String, filePath: String) {
        var list = data.customSecretPaths[projectPath] ?? []
        if !list.contains(filePath) {
            list.append(filePath)
            data.customSecretPaths[projectPath] = list
            save()
            scanSecrets(for: projectPath)
        }
    }

    func removeCustomSecretFile(projectPath: String, filePath: String) {
        var list = data.customSecretPaths[projectPath] ?? []
        list.removeAll { $0 == filePath }
        data.customSecretPaths[projectPath] = list
        save()
        scanSecrets(for: projectPath)
    }

    func addMissingGitIgnoreRules(for projectPath: String) {
        let missing = missingGitIgnoreRules
        guard !missing.isEmpty else { return }
        let giURL = URL(fileURLWithPath: projectPath).appendingPathComponent(".gitignore")
        var existing = (try? String(contentsOf: giURL, encoding: .utf8)) ?? ""
        if !existing.isEmpty && !existing.hasSuffix("\n") {
            existing += "\n"
        }
        existing += "\n# Secret & Signing Files (added by FlutterPulse)\n"
        existing += missing.joined(separator: "\n") + "\n"
        do {
            try existing.write(to: giURL, atomically: true, encoding: .utf8)
            statusMessage = "Updated .gitignore with \(missing.count) secret protection rules."
            scanSecrets(for: projectPath)
        } catch {
            statusMessage = "Failed to update .gitignore: \(error.localizedDescription)"
        }
    }

    // MARK: - Backup & Restore (Drive / Folder / Optional AES-256 Encrypted Archive)

    func setBackupDrivePath(_ path: String) {
        data.backupDrivePath = path
        save()
    }

    func backupSecrets(projectPath: String, encryptPassword: String?) {
        let drive = data.backupDrivePath
        guard !drive.isEmpty else {
            statusMessage = "Select a Backup Drive / Folder location first."
            return
        }
        let secrets = scannedSecrets
        guard !secrets.isEmpty else {
            statusMessage = "No secret files found to back up for this project."
            return
        }

        isBusy = true
        let projectName = URL(fileURLWithPath: projectPath).lastPathComponent
        let cleanPassword = (encryptPassword?.isEmpty == false) ? encryptPassword : nil

        Task.detached(priority: .userInitiated) {
            let result = Self.performBackup(
                projectPath: projectPath,
                projectName: projectName,
                driveRoot: drive,
                secrets: secrets,
                password: cleanPassword
            )
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isBusy = false
                switch result {
                case .success(let record):
                    self.data.backupRecords.insert(record, at: 0)
                    if self.data.backupRecords.count > 40 {
                        self.data.backupRecords.removeLast(self.data.backupRecords.count - 40)
                    }
                    self.save()
                    self.statusMessage = "Backed up \(record.fileCount) secret file(s) to \(record.snapshotPath)"
                case .failure(let err):
                    self.statusMessage = "Backup failed: \(err.localizedDescription)"
                }
            }
        }
    }

    func restoreBackup(_ record: SecretBackupRecord, password: String?) {
        isBusy = true
        let cleanPass = (password?.isEmpty == false) ? password : nil

        Task.detached(priority: .userInitiated) {
            let result = Self.performRestore(record: record, password: cleanPass)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isBusy = false
                switch result {
                case .success(let count):
                    self.statusMessage = "Restored \(count) file(s) back into \(record.projectName)."
                    self.scanSecrets(for: record.projectPath)
                case .failure(let err):
                    self.statusMessage = "Restore failed: \(err.localizedDescription)"
                }
            }
        }
    }

    // MARK: - Nonisolated File / Backup Workers

    nonisolated private static func performSecretScan(
        projectPath: String,
        customPaths: [String]
    ) -> ([TrackedSecretFile], [String]) {
        let fm = FileManager.default
        let rootURL = URL(fileURLWithPath: projectPath).standardizedFileURL
        let skipDirs: Set<String> = ["build", ".dart_tool", "Pods", ".git", ".symlinks", "DerivedData", ".gradle", "node_modules"]

        let exactSecretNames: Set<String> = [
            "GoogleService-Info.plist",
            "google-services.json",
            "key.properties",
            "firebase_options.dart",
            "secrets.json",
            "secrets.yaml",
            "secrets.dart",
            "ExportOptions.plist"
        ]
        let secretExtensions: Set<String> = ["p12", "cer", "mobileprovision", "jks", "keystore", "p8", "pem", "key"]

        var foundPaths = Set<String>()
        if let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [],
            errorHandler: nil
        ) {
            for case let url as URL in enumerator {
                let name = url.lastPathComponent
                let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
                if vals?.isDirectory == true {
                    if skipDirs.contains(name) {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                guard vals?.isRegularFile == true else { continue }

                let ext = url.pathExtension.lowercased()
                let isEnv = name == ".env" || name.hasPrefix(".env.")
                let isExact = exactSecretNames.contains(name)
                let isExt = secretExtensions.contains(ext)
                let isAuthKey = name.hasPrefix("AuthKey_") && ext == "p8"

                if isEnv || isExact || isExt || isAuthKey {
                    foundPaths.insert(url.standardizedFileURL.path)
                }
            }
        }

        for p in customPaths where fm.fileExists(atPath: p) {
            foundPaths.insert(URL(fileURLWithPath: p).standardizedFileURL.path)
        }

        // Check .gitignore coverage
        let giURL = rootURL.appendingPathComponent(".gitignore")
        let giContent = (try? String(contentsOf: giURL, encoding: .utf8)) ?? ""
        let giLines = Set(giContent.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) })

        let recommendedRules = [".env", ".env.*", "*.p12", "*.jks", "*.keystore", "key.properties", "*.p8", "GoogleService-Info.plist", "google-services.json"]
        let missingRules = recommendedRules.filter { !giLines.contains($0) }

        var results: [TrackedSecretFile] = []
        for absPath in foundPaths.sorted() {
            let url = URL(fileURLWithPath: absPath)
            let attrs = try? fm.attributesOfItem(atPath: absPath)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            let mod = (attrs?[.modificationDate] as? Date) ?? Date()

            let rel: String
            if absPath.hasPrefix(rootURL.path + "/") {
                rel = String(absPath.dropFirst(rootURL.path.count + 1))
            } else {
                rel = url.lastPathComponent
            }

            let ignored = isPathGitIgnored(projectPath: projectPath, path: absPath)
            results.append(TrackedSecretFile(
                projectPath: projectPath,
                relativePath: rel,
                absolutePath: absPath,
                sizeBytes: size,
                modifiedAt: mod,
                isGitIgnored: ignored,
                isCustomAdded: customPaths.contains(absPath)
            ))
        }

        return (results, missingRules)
    }

    nonisolated private static func isPathGitIgnored(projectPath: String, path: String) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        proc.arguments = ["-C", projectPath, "check-ignore", "-q", path]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    nonisolated private static func performBackup(
        projectPath: String,
        projectName: String,
        driveRoot: String,
        secrets: [TrackedSecretFile],
        password: String?
    ) -> Result<SecretBackupRecord, Error> {
        let fm = FileManager.default
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let stamp = df.string(from: Date())

        let baseFolder = URL(fileURLWithPath: driveRoot)
            .appendingPathComponent("FlutterPulse-Backups", isDirectory: true)
            .appendingPathComponent(projectName, isDirectory: true)

        do {
            try fm.createDirectory(at: baseFolder, withIntermediateDirectories: true)

            let stageDir = baseFolder.appendingPathComponent(stamp, isDirectory: true)
            try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)

            var totalBytes: Int64 = 0
            var manifestItems: [[String: String]] = []

            for file in secrets {
                let srcURL = URL(fileURLWithPath: file.absolutePath)
                guard fm.fileExists(atPath: srcURL.path) else { continue }
                let destURL = stageDir.appendingPathComponent(file.relativePath)
                try fm.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: destURL.path) {
                    try fm.removeItem(at: destURL)
                }
                try fm.copyItem(at: srcURL, to: destURL)
                totalBytes += file.sizeBytes

                let data = try Data(contentsOf: srcURL)
                let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                manifestItems.append([
                    "relativePath": file.relativePath,
                    "originalPath": file.absolutePath,
                    "sha256": hash
                ])
            }

            let manifestData = try JSONSerialization.data(withJSONObject: [
                "projectName": projectName,
                "projectPath": projectPath,
                "createdAt": ISO8601DateFormatter().string(from: Date()),
                "files": manifestItems
            ], options: [.prettyPrinted, .sortedKeys])
            try manifestData.write(to: stageDir.appendingPathComponent("backup-manifest.json"))

            if let password {
                // Tar + gzip + AES-256-CBC (PBKDF2) via stdin pipe so password never leaks in ps args
                let tarPath = baseFolder.appendingPathComponent("\(stamp).tar.gz").path
                let encPath = baseFolder.appendingPathComponent("\(stamp).tar.gz.enc").path

                let tarProc = Process()
                tarProc.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
                tarProc.arguments = ["-czf", tarPath, "-C", baseFolder.path, stamp]
                try tarProc.run()
                tarProc.waitUntilExit()
                guard tarProc.terminationStatus == 0 else {
                    throw NSError(domain: "Backup", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to archive secret files."])
                }

                let encProc = Process()
                encProc.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
                encProc.arguments = ["enc", "-aes-256-cbc", "-salt", "-pbkdf2", "-in", tarPath, "-out", encPath, "-pass", "stdin"]
                let inPipe = Pipe()
                encProc.standardInput = inPipe
                encProc.standardError = Pipe()
                try encProc.run()
                if let pwData = (password + "\n").data(using: .utf8) {
                    inPipe.fileHandleForWriting.write(pwData)
                }
                inPipe.fileHandleForWriting.closeFile()
                encProc.waitUntilExit()

                try? fm.removeItem(atPath: tarPath)
                try? fm.removeItem(at: stageDir)

                guard encProc.terminationStatus == 0 else {
                    throw NSError(domain: "Backup", code: 3, userInfo: [NSLocalizedDescriptionKey: "OpenSSL encryption failed."])
                }

                return .success(SecretBackupRecord(
                    projectPath: projectPath,
                    projectName: projectName,
                    destinationRoot: driveRoot,
                    snapshotPath: encPath,
                    fileCount: manifestItems.count,
                    totalBytes: totalBytes,
                    encrypted: true
                ))
            }

            return .success(SecretBackupRecord(
                projectPath: projectPath,
                projectName: projectName,
                destinationRoot: driveRoot,
                snapshotPath: stageDir.path,
                fileCount: manifestItems.count,
                totalBytes: totalBytes,
                encrypted: false
            ))
        } catch {
            return .failure(error)
        }
    }

    nonisolated private static func performRestore(record: SecretBackupRecord, password: String?) -> Result<Int, Error> {
        let fm = FileManager.default
        do {
            var sourceFolder = URL(fileURLWithPath: record.snapshotPath)
            var tempExtractDir: URL? = nil

            if record.encrypted {
                guard let password else {
                    throw NSError(domain: "Restore", code: 1, userInfo: [NSLocalizedDescriptionKey: "Password required to decrypt this backup."])
                }
                let tmpDir = fm.temporaryDirectory.appendingPathComponent("flutterpulse_restore_\(UUID().uuidString)", isDirectory: true)
                try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
                tempExtractDir = tmpDir

                let tarPath = tmpDir.appendingPathComponent("decrypted.tar.gz").path
                let decProc = Process()
                decProc.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
                decProc.arguments = ["enc", "-d", "-aes-256-cbc", "-pbkdf2", "-in", record.snapshotPath, "-out", tarPath, "-pass", "stdin"]
                let inPipe = Pipe()
                decProc.standardInput = inPipe
                decProc.standardError = Pipe()
                try decProc.run()
                if let pwData = (password + "\n").data(using: .utf8) {
                    inPipe.fileHandleForWriting.write(pwData)
                }
                inPipe.fileHandleForWriting.closeFile()
                decProc.waitUntilExit()
                guard decProc.terminationStatus == 0 else {
                    throw NSError(domain: "Restore", code: 2, userInfo: [NSLocalizedDescriptionKey: "Incorrect password or corrupted encrypted backup."])
                }

                let untar = Process()
                untar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
                untar.arguments = ["-xzf", tarPath, "-C", tmpDir.path]
                try untar.run()
                untar.waitUntilExit()
                guard untar.terminationStatus == 0 else {
                    throw NSError(domain: "Restore", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to extract decrypted archive."])
                }

                let extracted = try fm.contentsOfDirectory(at: tmpDir, includingPropertiesForKeys: [.isDirectoryKey])
                    .first(where: { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true })
                guard let extracted else {
                    throw NSError(domain: "Restore", code: 4, userInfo: [NSLocalizedDescriptionKey: "Backup contents not found after extraction."])
                }
                sourceFolder = extracted
            }

            defer {
                if let tempExtractDir { try? fm.removeItem(at: tempExtractDir) }
            }

            let manifestURL = sourceFolder.appendingPathComponent("backup-manifest.json")
            let mData = try Data(contentsOf: manifestURL)
            guard let json = try JSONSerialization.jsonObject(with: mData) as? [String: Any],
                  let files = json["files"] as? [[String: String]] else {
                throw NSError(domain: "Restore", code: 5, userInfo: [NSLocalizedDescriptionKey: "Invalid backup manifest."])
            }

            var restored = 0
            for item in files {
                guard let rel = item["relativePath"] else { continue }
                let src = sourceFolder.appendingPathComponent(rel)
                let dst = URL(fileURLWithPath: record.projectPath).appendingPathComponent(rel)
                guard fm.fileExists(atPath: src.path) else { continue }
                try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: dst.path) {
                    try fm.removeItem(at: dst)
                }
                try fm.copyItem(at: src, to: dst)
                restored += 1
            }

            return .success(restored)
        } catch {
            return .failure(error)
        }
    }

    // MARK: - Resource Links

    func links(for projectPath: String) -> [ProjectLinkItem] {
        data.resourceLinks
            .filter { $0.projectPath == projectPath }
            .sorted { $0.createdAt > $1.createdAt }
    }

    func addResourceLink(_ item: ProjectLinkItem) {
        data.resourceLinks.insert(item, at: 0)
        save()
    }

    func deleteResourceLink(_ id: UUID) {
        data.resourceLinks.removeAll { $0.id == id }
        save()
    }

    // MARK: - Asset Links

    func assets(for projectPath: String) -> [ProjectAssetLink] {
        data.assetLinks
            .filter { $0.projectPath == projectPath }
            .sorted { $0.createdAt > $1.createdAt }
    }

    func addAssetLink(_ item: ProjectAssetLink) {
        data.assetLinks.insert(item, at: 0)
        save()
    }

    func deleteAssetLink(_ id: UUID) {
        data.assetLinks.removeAll { $0.id == id }
        save()
    }

    // MARK: - R&D Hub

    func rndEntries(for projectPath: String) -> [RnDEntry] {
        data.rndEntries
            .filter { $0.projectPath == projectPath }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    func addRnDEntry(_ entry: RnDEntry) {
        data.rndEntries.insert(entry, at: 0)
        save()
    }

    func updateRnDEntry(_ entry: RnDEntry) {
        guard let idx = data.rndEntries.firstIndex(where: { $0.id == entry.id }) else { return }
        var updated = entry
        updated.updatedAt = Date()
        data.rndEntries[idx] = updated
        save()
    }

    func updateRnDStatus(_ id: UUID, status: RnDStatus) {
        guard let idx = data.rndEntries.firstIndex(where: { $0.id == id }) else { return }
        data.rndEntries[idx].status = status
        data.rndEntries[idx].updatedAt = Date()
        save()
    }

    func deleteRnDEntry(_ id: UUID) {
        data.rndEntries.removeAll { $0.id == id }
        save()
    }

    func convertRnDToTask(_ entry: RnDEntry) {
        var noteParts: [String] = ["[R&D: \(entry.topic)]"]
        if !entry.decision.isEmpty { noteParts.append("Decision: \(entry.decision)") }
        if !entry.findings.isEmpty { noteParts.append("Findings: \(entry.findings)") }
        let task = PMTask(
            projectPath: entry.projectPath,
            title: "Implement: \(entry.title)",
            notes: noteParts.joined(separator: " | "),
            status: .pending,
            priority: .medium,
            category: "R&D"
        )
        addTask(task)
        statusMessage = "Created Pending task from R&D: \(entry.title)"
    }

    func markdown(for entry: RnDEntry) -> String {
        var lines: [String] = [
            "# R&D: \(entry.title)",
            "",
            "- **Topic**: \(entry.topic)",
            "- **Status**: \(entry.status.rawValue)",
            "- **Updated**: \(entry.updatedAt.formatted(date: .abbreviated, time: .shortened))",
            ""
        ]
        if !entry.hypothesis.isEmpty {
            lines += ["## Hypothesis / Problem", entry.hypothesis, ""]
        }
        if !entry.findings.isEmpty {
            lines += ["## Findings & Benchmarks", entry.findings, ""]
        }
        if !entry.decision.isEmpty {
            lines += ["## Decision", entry.decision, ""]
        }
        if !entry.referenceLinks.isEmpty {
            lines.append("## Reference Links")
            for link in entry.referenceLinks {
                lines.append("- \(link)")
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Meeting Notes

    func meetings(for projectPath: String) -> [MeetingNote] {
        data.meetingNotes
            .filter { $0.projectPath == projectPath }
            .sorted { $0.date > $1.date }
    }

    func addMeetingNote(_ note: MeetingNote) {
        data.meetingNotes.insert(note, at: 0)
        save()
    }

    func updateMeetingNote(_ note: MeetingNote) {
        guard let idx = data.meetingNotes.firstIndex(where: { $0.id == note.id }) else { return }
        data.meetingNotes[idx] = note
        save()
    }

    func deleteMeetingNote(_ id: UUID) {
        data.meetingNotes.removeAll { $0.id == id }
        save()
    }

    func convertActionItemToTask(meetingID: UUID, itemID: UUID) {
        guard let mIdx = data.meetingNotes.firstIndex(where: { $0.id == meetingID }),
              let iIdx = data.meetingNotes[mIdx].actionItems.firstIndex(where: { $0.id == itemID }) else { return }
        let meeting = data.meetingNotes[mIdx]
        let item = meeting.actionItems[iIdx]
        var notes = "From meeting: \(meeting.title) (\(meeting.date.formatted(date: .abbreviated, time: .omitted)))"
        if !item.owner.isEmpty {
            notes += " · Owner: \(item.owner)"
        }
        let task = PMTask(
            projectPath: meeting.projectPath,
            title: item.title,
            notes: notes,
            status: .pending,
            priority: .medium,
            category: "Meeting"
        )
        addTask(task)
        data.meetingNotes[mIdx].actionItems[iIdx].convertedToTask = true
        save()
        statusMessage = "Converted action item to Pending task: \(item.title)"
    }

    func markdown(for meeting: MeetingNote) -> String {
        var lines: [String] = [
            "# \(meeting.meetingType.rawValue): \(meeting.title)",
            "",
            "- **Date**: \(meeting.date.formatted(date: .abbreviated, time: .shortened))",
        ]
        if !meeting.attendees.isEmpty {
            lines.append("- **Attendees**: \(meeting.attendees)")
        }
        lines.append("")
        if !meeting.notes.isEmpty {
            lines += ["## Discussion Notes", meeting.notes, ""]
        }
        if !meeting.decisions.isEmpty {
            lines += ["## Key Decisions", meeting.decisions, ""]
        }
        if !meeting.actionItems.isEmpty {
            lines.append("## Action Items")
            for item in meeting.actionItems {
                let mark = item.convertedToTask ? "x" : " "
                let owner = item.owner.isEmpty ? "" : " (@\(item.owner))"
                lines.append("- [\(mark)] \(item.title)\(owner)")
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    func exportMarkdownToFile(markdown: String, suggestedName: String, projectPath: String) {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = suggestedName.hasSuffix(".md") ? suggestedName : "\(suggestedName).md"
        if !projectPath.isEmpty {
            let docsURL = URL(fileURLWithPath: projectPath).appendingPathComponent("docs", isDirectory: true)
            if FileManager.default.fileExists(atPath: docsURL.path) {
                panel.directoryURL = docsURL
            } else {
                panel.directoryURL = URL(fileURLWithPath: projectPath)
            }
        }
        if panel.runModal() == .OK, let dest = panel.url {
            do {
                try markdown.write(to: dest, atomically: true, encoding: .utf8)
                statusMessage = "Exported Markdown to \(dest.lastPathComponent)"
            } catch {
                statusMessage = "Export failed: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Live Project Context (Git Inspector & Local Assets Scanner)

    func refreshProjectContext(for projectPath: String) {
        guard !projectPath.isEmpty else {
            gitStatus = GitRepoStatus()
            localAssetFolders = []
            return
        }
        Task.detached(priority: .utility) {
            let git = Self.inspectGitRepo(projectPath: projectPath)
            let assets = Self.scanLocalAssets(projectPath: projectPath)
            await MainActor.run { [weak self] in
                self?.gitStatus = git
                self?.localAssetFolders = assets
            }
        }
    }

    func gitFetch(for projectPath: String) {
        guard !projectPath.isEmpty else { return }
        isBusy = true
        Task.detached(priority: .userInitiated) {
            let out = Self.runGit(projectPath: projectPath, args: ["fetch", "--prune"])
            let git = Self.inspectGitRepo(projectPath: projectPath)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isBusy = false
                self.gitStatus = git
                self.statusMessage = out.code == 0 ? "Fetched latest remote Git state." : "git fetch failed: \(out.err.prefix(120))"
            }
        }
    }

    nonisolated private static func inspectGitRepo(projectPath: String) -> GitRepoStatus {
        let check = runGit(projectPath: projectPath, args: ["rev-parse", "--is-inside-work-tree"])
        guard check.code == 0, check.out.trimmingCharacters(in: .whitespacesAndNewlines) == "true" else {
            return GitRepoStatus()
        }

        let remote = runGit(projectPath: projectPath, args: ["remote", "get-url", "origin"]).out.trimmingCharacters(in: .whitespacesAndNewlines)
        let branch = runGit(projectPath: projectPath, args: ["branch", "--show-current"]).out.trimmingCharacters(in: .whitespacesAndNewlines)
        let porcelain = runGit(projectPath: projectPath, args: ["status", "--porcelain"]).out
        let dirtyCount = porcelain.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        let lastCommit = runGit(projectPath: projectPath, args: ["log", "-1", "--oneline"]).out.trimmingCharacters(in: .whitespacesAndNewlines)

        var aheadBehind = ""
        let ab = runGit(projectPath: projectPath, args: ["rev-list", "--left-right", "--count", "HEAD...@{upstream}"])
        if ab.code == 0 {
            let parts = ab.out.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: { $0.isWhitespace })
            if parts.count == 2 {
                aheadBehind = "↑\(parts[0]) ↓\(parts[1])"
            }
        }

        return GitRepoStatus(
            isGitRepo: true,
            remoteURL: remote,
            browserURL: normalizeGitBrowserURL(remote),
            currentBranch: branch.isEmpty ? "HEAD (detached)" : branch,
            dirtyCount: dirtyCount,
            lastCommitSummary: lastCommit,
            aheadBehind: aheadBehind
        )
    }

    nonisolated static func normalizeGitBrowserURL(_ remote: String) -> String {
        var s = remote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }
        if s.hasPrefix("git@") {
            // git@github.com:user/repo.git -> https://github.com/user/repo
            s = s.replacingOccurrences(of: "git@", with: "https://")
            if let colonRange = s.range(of: ":", range: s.index(s.startIndex, offsetBy: 8)..<s.endIndex) {
                s.replaceSubrange(colonRange, with: "/")
            }
        } else if s.hasPrefix("ssh://git@") {
            s = s.replacingOccurrences(of: "ssh://git@", with: "https://")
        }
        if s.hasSuffix(".git") {
            s = String(s.dropLast(4))
        }
        return s.hasPrefix("http://") || s.hasPrefix("https://") ? s : ""
    }

    nonisolated private static func runGit(projectPath: String, args: [String]) -> (code: Int32, out: String, err: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        proc.arguments = ["-C", projectPath] + args
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        do {
            try proc.run()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return (
                proc.terminationStatus,
                String(data: outData, encoding: .utf8) ?? "",
                String(data: errData, encoding: .utf8) ?? ""
            )
        } catch {
            return (-1, "", error.localizedDescription)
        }
    }

    nonisolated private static func scanLocalAssets(projectPath: String) -> [LocalAssetFolder] {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: projectPath)
        let candidates = [
            "assets",
            "images",
            "fonts",
            "icons",
            "animations",
            "Resources",
            "ios/Runner/Assets.xcassets",
            "macos/Runner/Assets.xcassets",
            "web/icons"
        ]
        var found: [LocalAssetFolder] = []
        for rel in candidates {
            let dirURL = root.appendingPathComponent(rel, isDirectory: true)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dirURL.path, isDirectory: &isDir), isDir.boolValue else { continue }
            var fileCount = 0
            var totalBytes: Int64 = 0
            if let enumerator = fm.enumerator(at: dirURL, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [.skipsHiddenFiles]) {
                for case let url as URL in enumerator {
                    let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    if vals?.isRegularFile == true {
                        fileCount += 1
                        totalBytes += Int64(vals?.fileSize ?? 0)
                    }
                }
            }
            found.append(LocalAssetFolder(
                relativePath: rel,
                absolutePath: dirURL.path,
                fileCount: fileCount,
                sizeBytes: totalBytes
            ))
        }
        return found
    }

    // MARK: - Free Cloud Hosting & Backup (Cloudflare R2 / Backblaze B2 / S3 / GitHub Private Vault)

    func saveCloudSettings(config: CloudBackupConfig, credentials: CloudBackupCredentials) {
        data.cloudConfig = config
        cloudCredentials = credentials
        save()
        CloudBackupService.saveCredentials(credentials)
        cloudStatusMessage = "Saved \(config.provider.shortName) backup settings."
    }

    func detectGitHubAccount() {
        Task.detached(priority: .utility) {
            let user = CloudBackupService.detectGitHubUser() ?? ""
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.detectedGitHubUser = user
                if !user.isEmpty && self.data.cloudConfig.githubRepo.isEmpty {
                    self.data.cloudConfig.githubRepo = "\(user)/flutterpulse-backup-vault"
                    self.save()
                }
            }
        }
    }

    func ensureGitHubPrivateVault() {
        let repo = data.cloudConfig.githubRepo
        cloudIsBusy = true
        cloudStatusMessage = "Checking / creating private GitHub vault..."
        Task.detached(priority: .userInitiated) {
            do {
                let msg = try CloudBackupService.ensureGitHubPrivateVault(repoFullName: repo)
                await MainActor.run { [weak self] in
                    self?.cloudIsBusy = false
                    self?.cloudStatusMessage = msg
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.cloudIsBusy = false
                    self?.cloudStatusMessage = error.localizedDescription
                }
            }
        }
    }

    func testCloudConnection() {
        let config = data.cloudConfig
        let creds = cloudCredentials
        cloudIsBusy = true
        cloudStatusMessage = "Testing connection to \(config.provider.shortName)..."

        Task.detached(priority: .userInitiated) {
            do {
                if config.provider == .githubPrivate {
                    let msg = try CloudBackupService.ensureGitHubPrivateVault(repoFullName: config.githubRepo)
                    let items = try CloudBackupService.listGitHubVaultBackups(
                        repoFullName: config.githubRepo,
                        branch: config.githubBranch,
                        prefix: config.keyPrefix
                    )
                    await MainActor.run { [weak self] in
                        self?.cloudIsBusy = false
                        self?.remoteCloudBackups = items
                        self?.cloudStatusMessage = "\(msg) (\(items.count) backup(s) stored)"
                    }
                } else {
                    let msg = try await CloudBackupService.testS3Connection(config: config, creds: creds)
                    let items = try await CloudBackupService.listS3Objects(config: config, creds: creds)
                    await MainActor.run { [weak self] in
                        self?.cloudIsBusy = false
                        self?.remoteCloudBackups = items
                        self?.cloudStatusMessage = msg
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.cloudIsBusy = false
                    self?.cloudStatusMessage = "Connection failed: \(error.localizedDescription)"
                }
            }
        }
    }

    func refreshCloudBackupsList() {
        let config = data.cloudConfig
        let creds = cloudCredentials
        cloudIsBusy = true
        Task.detached(priority: .userInitiated) {
            do {
                let items: [RemoteCloudObject]
                if config.provider == .githubPrivate {
                    items = try CloudBackupService.listGitHubVaultBackups(
                        repoFullName: config.githubRepo,
                        branch: config.githubBranch,
                        prefix: config.keyPrefix
                    )
                } else {
                    items = try await CloudBackupService.listS3Objects(config: config, creds: creds)
                }
                await MainActor.run { [weak self] in
                    self?.cloudIsBusy = false
                    self?.remoteCloudBackups = items
                    self?.cloudStatusMessage = "Loaded \(items.count) remote backup(s) from \(config.provider.shortName)."
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.cloudIsBusy = false
                    self?.cloudStatusMessage = "List failed: \(error.localizedDescription)"
                }
            }
        }
    }

    func backupToCloud(projectPath: String, password: String?) {
        let config = data.cloudConfig
        let creds = cloudCredentials
        let secrets = scannedSecrets
        let storeFile = storeURL
        let projectName = projectPath.isEmpty ? "workspace" : URL(fileURLWithPath: projectPath).lastPathComponent
        let cleanPassword = (password?.isEmpty == false) ? password : nil

        // Enforce encryption on GitHub Vault so sensitive secrets are never stored in plaintext
        if config.provider == .githubPrivate && cleanPassword == nil {
            cloudStatusMessage = "Encryption password is required for GitHub Private Vault backups."
            return
        }

        // Persist latest workspace data before bundling
        save()

        cloudIsBusy = true
        cloudStatusMessage = "Packaging & uploading backup to \(config.provider.shortName)..."

        Task.detached(priority: .userInitiated) {
            do {
                let bundle = try CloudBackupService.createBackupBundle(
                    projectPath: projectPath,
                    projectName: projectName,
                    secrets: secrets,
                    storeFileURL: storeFile,
                    includeSecrets: config.includeProjectSecrets,
                    includeWorkspace: config.includeWorkspaceData,
                    password: cleanPassword
                )
                defer { try? FileManager.default.removeItem(at: bundle.tempDir) }

                let archiveData = try Data(contentsOf: bundle.archiveURL)
                let df = DateFormatter()
                df.dateFormat = "yyyy-MM-dd_HH-mm-ss"
                let stamp = df.string(from: Date())
                let ext = bundle.encrypted ? "tar.gz.enc" : "tar.gz"
                let prefix = config.keyPrefix.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
                let safeName = projectName.replacingOccurrences(of: " ", with: "_")
                let remoteKey = prefix.isEmpty
                    ? "\(safeName)/\(stamp).\(ext)"
                    : "\(prefix)/\(safeName)/\(stamp).\(ext)"

                let targetLabel: String
                if config.provider == .githubPrivate {
                    try CloudBackupService.uploadToGitHubVault(
                        repoFullName: config.githubRepo,
                        branch: config.githubBranch,
                        remotePath: remoteKey,
                        data: archiveData,
                        commitMessage: "FlutterPulse encrypted backup: \(projectName) (\(stamp))"
                    )
                    targetLabel = config.githubRepo
                } else {
                    try await CloudBackupService.uploadToS3(
                        config: config,
                        creds: creds,
                        objectKey: remoteKey,
                        data: archiveData
                    )
                    targetLabel = config.bucketName
                }

                let record = CloudBackupRecord(
                    provider: config.provider,
                    projectPath: projectPath,
                    projectName: projectName,
                    remoteKey: remoteKey,
                    bucketOrRepo: targetLabel,
                    fileCount: bundle.fileCount,
                    totalBytes: Int64(archiveData.count),
                    encrypted: bundle.encrypted,
                    includesWorkspace: config.includeWorkspaceData
                )

                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.cloudIsBusy = false
                    self.data.cloudBackupRecords.insert(record, at: 0)
                    if self.data.cloudBackupRecords.count > 40 {
                        self.data.cloudBackupRecords.removeLast(self.data.cloudBackupRecords.count - 40)
                    }
                    self.save()
                    self.cloudStatusMessage = "Uploaded \(record.fileCount) item(s) to \(config.provider.shortName): \(remoteKey)"
                    self.refreshCloudBackupsList()
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.cloudIsBusy = false
                    self?.cloudStatusMessage = "Cloud backup failed: \(error.localizedDescription)"
                }
            }
        }
    }

    func restoreFromCloud(
        object: RemoteCloudObject,
        targetProjectPath: String,
        password: String?,
        restoreWorkspace: Bool
    ) {
        let config = data.cloudConfig
        let creds = cloudCredentials
        let storeFile = storeURL
        let cleanPassword = (password?.isEmpty == false) ? password : nil
        let isEncrypted = object.key.hasSuffix(".enc")

        cloudIsBusy = true
        cloudStatusMessage = "Downloading \(object.key) from \(object.provider.shortName)..."

        Task.detached(priority: .userInitiated) {
            do {
                let archiveData: Data
                if object.provider == .githubPrivate {
                    archiveData = try CloudBackupService.downloadFromGitHubVault(
                        repoFullName: object.bucketOrRepo,
                        branch: config.githubBranch,
                        remotePath: object.key
                    )
                } else {
                    archiveData = try await CloudBackupService.downloadFromS3(
                        config: config,
                        creds: creds,
                        objectKey: object.key
                    )
                }

                let summary = try CloudBackupService.restoreBackupBundle(
                    archiveData: archiveData,
                    isEncrypted: isEncrypted,
                    password: cleanPassword,
                    targetProjectPath: targetProjectPath,
                    storeFileURL: storeFile,
                    restoreWorkspace: restoreWorkspace
                )

                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.cloudIsBusy = false
                    if summary.restoredWorkspace {
                        self.load()
                    }
                    if !targetProjectPath.isEmpty {
                        self.scanSecrets(for: targetProjectPath)
                    }
                    var parts: [String] = []
                    if summary.restoredSecretCount > 0 {
                        parts.append("\(summary.restoredSecretCount) secret file(s)")
                    }
                    if summary.restoredWorkspace {
                        parts.append("PM workspace data")
                    }
                    let summaryText = parts.isEmpty ? "backup archive" : parts.joined(separator: " + ")
                    self.cloudStatusMessage = "Restored \(summaryText) from \(object.provider.shortName)."
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.cloudIsBusy = false
                    self?.cloudStatusMessage = "Cloud restore failed: \(error.localizedDescription)"
                }
            }
        }
    }
}
