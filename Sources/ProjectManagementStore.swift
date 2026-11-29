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

    // Live Project Context (Git + Local Assets + Flutter Pubspec)
    @Published var gitStatus = GitRepoStatus()
    @Published var localAssetFolders: [LocalAssetFolder] = []
    @Published var pubspec = PubspecInfo()

    // Cloud Backup State
    @Published var cloudCredentials = CloudBackupCredentials()
    @Published var cloudStatusMessage: String = ""
    @Published var cloudIsBusy = false
    @Published var remoteCloudBackups: [RemoteCloudObject] = []
    @Published var detectedGitHubUser: String = ""

    // Portable Multi-Device Portfolio State
    @Published var portfolioIsBusy = false
    @Published var portfolioStatusMessage: String = ""

    private let storeURL: URL

    init() {
        let appSupport = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/FlutterPulse", isDirectory: true)
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        self.storeURL = appSupport.appendingPathComponent("pm_store.json")
        self.cloudCredentials = CloudBackupService.loadCredentials()
        load()
        if data.defaultCloneDirectory.isEmpty {
            data.defaultCloneDirectory = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Projects", isDirectory: true).path
        }
        detectGitHubAccount()
    }

    private var backupStoreURL: URL {
        storeURL.deletingLastPathComponent().appendingPathComponent("pm_store.json.bak")
    }

    nonisolated static func normalizePath(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let expanded = (trimmed as NSString).expandingTildeInPath
        var standardized = URL(fileURLWithPath: expanded).standardizedFileURL.path
        while standardized.count > 1 && standardized.hasSuffix("/") {
            standardized.removeLast()
        }
        return standardized
    }

    func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let raw = try? Data(contentsOf: storeURL),
           let decoded = try? decoder.decode(PMStoreData.self, from: raw) {
            self.data = decoded
            return
        }
        // Automatic corruption recovery from rolling .bak snapshot
        if let bakRaw = try? Data(contentsOf: backupStoreURL),
           let recovered = try? decoder.decode(PMStoreData.self, from: bakRaw) {
            self.data = recovered
            self.statusMessage = "Recovered PM workspace from automatic rolling backup."
            save()
        }
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let encoded = try? encoder.encode(data) else { return }
        let fm = FileManager.default
        if fm.fileExists(atPath: storeURL.path) {
            try? fm.removeItem(at: backupStoreURL)
            try? fm.copyItem(at: storeURL, to: backupStoreURL)
        }
        try? encoded.write(to: storeURL, options: .atomic)
    }

    // MARK: - Daily Driver Health Helpers

    func hasLoggedToday(for projectPath: String) -> Bool {
        let norm = Self.normalizePath(projectPath)
        let cal = Calendar.current
        return data.dailyLogs.contains {
            Self.normalizePath($0.projectPath) == norm && cal.isDateInToday($0.date)
        }
    }

    var needsPortfolioSyncReminder: Bool {
        guard !data.managedProjects.isEmpty else { return false }
        guard let last = data.lastPortfolioSyncAt else { return true }
        return Date().timeIntervalSince(last) > 86_400
    }

    func bumpPubspecVersion(for projectPath: String, mode: String) {
        let norm = Self.normalizePath(projectPath)
        guard !norm.isEmpty else { return }
        let pubURL = URL(fileURLWithPath: norm).appendingPathComponent("pubspec.yaml")
        guard var content = try? String(contentsOf: pubURL, encoding: .utf8) else {
            statusMessage = "No pubspec.yaml found in this project."
            return
        }
        let lines = content.components(separatedBy: "\n")
        var updatedLines: [String] = []
        var newVersionStr: String? = nil

        for line in lines {
            if line.hasPrefix("version:") && newVersionStr == nil {
                let raw = line.dropFirst("version:".count).trimmingCharacters(in: .whitespaces)
                let plusParts = raw.split(separator: "+", maxSplits: 1)
                let semver = String(plusParts[0])
                let buildNum = plusParts.count > 1 ? (Int(plusParts[1]) ?? 1) : 1
                var nums = semver.split(separator: ".").compactMap { Int($0) }
                while nums.count < 3 { nums.append(0) }

                let nextBuild = buildNum + 1
                if mode == "patch" {
                    nums[2] += 1
                } else if mode == "minor" {
                    nums[1] += 1
                    nums[2] = 0
                }
                let nextVer = "\(nums[0]).\(nums[1]).\(nums[2])+\(nextBuild)"
                newVersionStr = nextVer
                updatedLines.append("version: \(nextVer)")
            } else {
                updatedLines.append(line)
            }
        }

        guard let newVersionStr else {
            statusMessage = "Could not find a `version:` line in pubspec.yaml."
            return
        }
        content = updatedLines.joined(separator: "\n")
        do {
            try content.write(to: pubURL, atomically: true, encoding: .utf8)
            statusMessage = "Bumped pubspec.yaml version to \(newVersionStr)."
            refreshProjectContext(for: norm)
        } catch {
            statusMessage = "Failed to update pubspec.yaml: \(error.localizedDescription)"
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
        let norm = Self.normalizePath(projectPath)
        guard !norm.isEmpty else {
            gitStatus = GitRepoStatus()
            localAssetFolders = []
            pubspec = PubspecInfo()
            return
        }
        Task.detached(priority: .utility) {
            let git = Self.inspectGitRepo(projectPath: norm)
            let assets = Self.scanLocalAssets(projectPath: norm)
            let pub = Self.parsePubspec(projectPath: norm)
            await MainActor.run { [weak self] in
                self?.gitStatus = git
                self?.localAssetFolders = assets
                self?.pubspec = pub
            }
        }
    }

    nonisolated static func parsePubspec(projectPath: String) -> PubspecInfo {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: projectPath)
        let pubURL = root.appendingPathComponent("pubspec.yaml")
        guard let content = try? String(contentsOf: pubURL, encoding: .utf8) else {
            return PubspecInfo()
        }
        var info = PubspecInfo(exists: true)
        info.hasIosFolder = fm.fileExists(atPath: root.appendingPathComponent("ios").path)
        info.hasAndroidFolder = fm.fileExists(atPath: root.appendingPathComponent("android").path)

        var section = ""
        for rawLine in content.components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let indent = rawLine.prefix(while: { $0 == " " || $0 == "\t" }).count
            if indent == 0 {
                if trimmed.hasPrefix("name:") {
                    info.packageName = trimmed.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
                    section = ""
                } else if trimmed.hasPrefix("version:") {
                    info.version = trimmed.dropFirst(8).trimmingCharacters(in: .whitespacesAndNewlines)
                    section = ""
                } else if trimmed == "dependencies:" {
                    section = "deps"
                } else if trimmed == "dev_dependencies:" {
                    section = "dev_deps"
                } else if trimmed == "environment:" {
                    section = "env"
                } else {
                    section = ""
                }
            } else if indent == 2 {
                if section == "env" && trimmed.hasPrefix("sdk:") {
                    info.sdkConstraint = trimmed.dropFirst(4).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                } else if section == "deps", trimmed.contains(":"), !trimmed.hasPrefix("flutter:") {
                    info.dependencyCount += 1
                } else if section == "dev_deps", trimmed.contains(":") {
                    info.devDependencyCount += 1
                    if trimmed.hasPrefix("build_runner:") {
                        info.usesBuildRunner = true
                    }
                }
            }
        }
        return info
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

    // MARK: - Portable Project Registry & Cross-Device Switcher

    var resolvedDefaultCloneDirectory: String {
        if !data.defaultCloneDirectory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return data.defaultCloneDirectory
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Projects").path
    }

    var sortedManagedProjects: [ManagedProject] {
        let rank: (ManagedProjectState) -> Int = { st in
            switch st {
            case .active: return 0
            case .recent: return 1
            case .onHold: return 2
            case .archived: return 3
            }
        }
        return data.managedProjects.sorted { a, b in
            if a.isPinned != b.isPinned { return a.isPinned }
            if rank(a.state) != rank(b.state) { return rank(a.state) < rank(b.state) }
            return a.lastOpenedAt > b.lastOpenedAt
        }
    }

    func setDefaultCloneDirectory(_ path: String) {
        data.defaultCloneDirectory = path.trimmingCharacters(in: .whitespacesAndNewlines)
        save()
    }

    func registerOrTouchProject(path: String, state: ManagedProjectState? = nil) {
        let cleanPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPath.isEmpty else { return }
        let name = URL(fileURLWithPath: cleanPath).lastPathComponent

        if let idx = data.managedProjects.firstIndex(where: { $0.localPath == cleanPath }) {
            data.managedProjects[idx].lastOpenedAt = Date()
            if let state { data.managedProjects[idx].state = state }
            save()
            refreshManagedProjectGitMetadata(id: data.managedProjects[idx].id, path: cleanPath)
            return
        }

        let detectedStack = Self.detectProjectStack(at: cleanPath)
        let project = ManagedProject(
            name: name,
            localPath: cleanPath,
            state: state ?? .active,
            stack: detectedStack,
            lastOpenedAt: Date()
        )
        data.managedProjects.insert(project, at: 0)
        save()
        refreshManagedProjectGitMetadata(id: project.id, path: cleanPath)
    }

    func syncDiscoveredProjects(_ discovered: [ProjectSummary]) {
        var changed = false
        for proj in discovered {
            if !data.managedProjects.contains(where: { $0.localPath == proj.path }) {
                let mp = ManagedProject(
                    name: proj.name,
                    localPath: proj.path,
                    state: .recent,
                    stack: Self.detectProjectStack(at: proj.path),
                    lastOpenedAt: Date()
                )
                data.managedProjects.append(mp)
                refreshManagedProjectGitMetadata(id: mp.id, path: proj.path)
                changed = true
            }
        }
        if changed { save() }
    }

    func addRemoteProject(
        name: String,
        gitRemoteURL: String,
        localPath: String = "",
        state: ManagedProjectState = .active,
        stack: String = "Flutter",
        notes: String = ""
    ) {
        let cleanRemote = gitRemoteURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanLocal = localPath.trimmingCharacters(in: .whitespacesAndNewlines)
        var cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanName.isEmpty && !cleanRemote.isEmpty {
            cleanName = URL(string: cleanRemote.replacingOccurrences(of: ".git", with: ""))?.lastPathComponent ?? "NewProject"
        }
        if cleanName.isEmpty && !cleanLocal.isEmpty {
            cleanName = URL(fileURLWithPath: cleanLocal).lastPathComponent
        }
        guard !cleanName.isEmpty else { return }

        let project = ManagedProject(
            name: cleanName,
            localPath: cleanLocal,
            gitRemoteURL: cleanRemote,
            browserURL: Self.normalizeGitBrowserURL(cleanRemote),
            state: state,
            stack: stack.isEmpty ? "Flutter" : stack,
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        data.managedProjects.insert(project, at: 0)
        save()
        if !cleanLocal.isEmpty && FileManager.default.fileExists(atPath: cleanLocal) {
            refreshManagedProjectGitMetadata(id: project.id, path: cleanLocal)
        }
        portfolioStatusMessage = "Registered project '\(cleanName)' in your portable portfolio."
    }

    func updateProjectState(_ id: UUID, state: ManagedProjectState) {
        guard let idx = data.managedProjects.firstIndex(where: { $0.id == id }) else { return }
        data.managedProjects[idx].state = state
        save()
    }

    func togglePinProject(_ id: UUID) {
        guard let idx = data.managedProjects.firstIndex(where: { $0.id == id }) else { return }
        data.managedProjects[idx].isPinned.toggle()
        save()
    }

    func updateProjectMetadata(_ id: UUID, gitRemoteURL: String? = nil, stack: String? = nil, notes: String? = nil) {
        guard let idx = data.managedProjects.firstIndex(where: { $0.id == id }) else { return }
        if let gitRemoteURL {
            let clean = gitRemoteURL.trimmingCharacters(in: .whitespacesAndNewlines)
            data.managedProjects[idx].gitRemoteURL = clean
            data.managedProjects[idx].browserURL = Self.normalizeGitBrowserURL(clean)
        }
        if let stack { data.managedProjects[idx].stack = stack }
        if let notes { data.managedProjects[idx].notes = notes }
        save()
    }

    func deleteManagedProject(_ id: UUID) {
        data.managedProjects.removeAll { $0.id == id }
        save()
    }

    /// Remaps all Tasks, Daily Logs, R&D, Meetings, Links, Assets, and Secrets metadata
    /// when a project moves to a new folder path on a new Mac.
    func remapProjectPath(from oldPath: String, to newPath: String) {
        let cleanNew = newPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanNew.isEmpty else { return }

        if !oldPath.isEmpty && oldPath != cleanNew {
            for i in data.tasks.indices where data.tasks[i].projectPath == oldPath {
                data.tasks[i].projectPath = cleanNew
            }
            for i in data.dailyLogs.indices where data.dailyLogs[i].projectPath == oldPath {
                data.dailyLogs[i].projectPath = cleanNew
            }
            for i in data.rndEntries.indices where data.rndEntries[i].projectPath == oldPath {
                data.rndEntries[i].projectPath = cleanNew
            }
            for i in data.meetingNotes.indices where data.meetingNotes[i].projectPath == oldPath {
                data.meetingNotes[i].projectPath = cleanNew
            }
            for i in data.resourceLinks.indices where data.resourceLinks[i].projectPath == oldPath {
                data.resourceLinks[i].projectPath = cleanNew
            }
            for i in data.assetLinks.indices where data.assetLinks[i].projectPath == oldPath {
                data.assetLinks[i].projectPath = cleanNew
            }
            for i in data.backupRecords.indices where data.backupRecords[i].projectPath == oldPath {
                data.backupRecords[i].projectPath = cleanNew
            }
            for i in data.cloudBackupRecords.indices where data.cloudBackupRecords[i].projectPath == oldPath {
                data.cloudBackupRecords[i].projectPath = cleanNew
            }
            if let oldCustom = data.customSecretPaths.removeValue(forKey: oldPath) {
                data.customSecretPaths[cleanNew] = oldCustom
            }
        }
        save()
    }

    func relinkProject(_ id: UUID, newPath: String, hydrateStagedSecrets: Bool = true) {
        guard let idx = data.managedProjects.firstIndex(where: { $0.id == id }) else { return }
        let oldPath = data.managedProjects[idx].localPath
        let cleanNew = newPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanNew.isEmpty else { return }

        data.managedProjects[idx].localPath = cleanNew
        data.managedProjects[idx].lastOpenedAt = Date()
        remapProjectPath(from: oldPath, to: cleanNew)

        var hydratedCount = 0
        if hydrateStagedSecrets {
            hydratedCount = (try? CloudBackupService.hydrateStagedSecrets(projectID: id, into: cleanNew)) ?? 0
        }

        UserDefaults.standard.set(cleanNew, forKey: "selectedProjectPath")
        refreshManagedProjectGitMetadata(id: id, path: cleanNew)
        scanSecrets(for: cleanNew)
        refreshProjectContext(for: cleanNew)

        let extra = hydratedCount > 0 ? " & restored \(hydratedCount) secret file(s)" : ""
        portfolioStatusMessage = "Relinked '\(data.managedProjects[idx].name)' to \(cleanNew)\(extra)."
    }

    func cloneAndHydrateProject(_ id: UUID, cloneRoot: String? = nil) {
        guard let proj = data.managedProjects.first(where: { $0.id == id }) else { return }
        let remote = proj.gitRemoteURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !remote.isEmpty else {
            portfolioStatusMessage = "Cannot clone '\(proj.name)': no Git remote URL saved. Edit the project or use Relink Folder."
            return
        }

        let rootPath = (cloneRoot?.isEmpty == false) ? cloneRoot! : resolvedDefaultCloneDirectory
        let safeFolder = proj.name
            .replacingOccurrences(of: "/", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let targetURL = URL(fileURLWithPath: rootPath).appendingPathComponent(safeFolder, isDirectory: true)

        portfolioIsBusy = true
        portfolioStatusMessage = "Cloning '\(proj.name)' into \(targetURL.path)..."

        Task.detached(priority: .userInitiated) {
            let result = Self.performCloneAndHydrate(project: proj, rootPath: rootPath, targetURL: targetURL)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.portfolioIsBusy = false
                switch result {
                case .success(let hydratedSecrets):
                    if let idx = self.data.managedProjects.firstIndex(where: { $0.id == proj.id }) {
                        let oldPath = self.data.managedProjects[idx].localPath
                        self.data.managedProjects[idx].localPath = targetURL.path
                        self.data.managedProjects[idx].lastOpenedAt = Date()
                        self.remapProjectPath(from: oldPath, to: targetURL.path)
                    }
                    UserDefaults.standard.set(targetURL.path, forKey: "selectedProjectPath")
                    self.scanSecrets(for: targetURL.path)
                    self.refreshProjectContext(for: targetURL.path)
                    let secMsg = hydratedSecrets > 0 ? " + hydrated \(hydratedSecrets) secret file(s)" : ""
                    self.portfolioStatusMessage = "Ready! Cloned '\(proj.name)' to \(targetURL.path)\(secMsg)."
                case .failure(let err):
                    self.portfolioStatusMessage = "Clone failed for '\(proj.name)': \(err.localizedDescription)"
                }
            }
        }
    }

    func cloneAllMissingActiveProjects(cloneRoot: String? = nil) {
        let targets = data.managedProjects.filter {
            ($0.state == .active || $0.isPinned) && !$0.existsLocally && !$0.gitRemoteURL.trimmingCharacters(in: .whitespaces).isEmpty
        }
        guard !targets.isEmpty else {
            portfolioStatusMessage = "All active projects with Git URLs are already present on this Mac!"
            return
        }

        let rootPath = (cloneRoot?.isEmpty == false) ? cloneRoot! : resolvedDefaultCloneDirectory
        portfolioIsBusy = true
        portfolioStatusMessage = "Cloning \(targets.count) active project(s) into \(rootPath)..."

        Task.detached(priority: .userInitiated) {
            var cloned: [(UUID, String, String, Int)] = []
            var failures: [String] = []

            for proj in targets {
                let safeFolder = proj.name.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
                let targetURL = URL(fileURLWithPath: rootPath).appendingPathComponent(safeFolder, isDirectory: true)
                switch Self.performCloneAndHydrate(project: proj, rootPath: rootPath, targetURL: targetURL) {
                case .success(let secCount):
                    cloned.append((proj.id, proj.localPath, targetURL.path, secCount))
                case .failure(let err):
                    failures.append("\(proj.name): \(err.localizedDescription)")
                }
            }

            let finalCloned = cloned
            let finalFailures = failures

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.portfolioIsBusy = false
                var totalSecrets = 0
                for (id, oldPath, newPath, secCount) in finalCloned {
                    if let idx = self.data.managedProjects.firstIndex(where: { $0.id == id }) {
                        self.data.managedProjects[idx].localPath = newPath
                        self.data.managedProjects[idx].lastOpenedAt = Date()
                    }
                    self.remapProjectPath(from: oldPath, to: newPath)
                    totalSecrets += secCount
                }
                if let first = finalCloned.first {
                    UserDefaults.standard.set(first.2, forKey: "selectedProjectPath")
                    self.scanSecrets(for: first.2)
                    self.refreshProjectContext(for: first.2)
                }
                if finalFailures.isEmpty {
                    self.portfolioStatusMessage = "Bootstrapped \(finalCloned.count) active project(s) + \(totalSecrets) secret file(s) on this Mac!"
                } else {
                    self.portfolioStatusMessage = "Cloned \(finalCloned.count) project(s); \(finalFailures.count) failed (\(finalFailures.first ?? ""))."
                }
            }
        }
    }

    /// Syncs ALL Active & Recent projects (Registry + Tasks/Logs/R&D/Meetings/Links + Multi-Project Secrets)
    /// as a single AES-256 encrypted portable bundle to Cloudflare R2 / GitHub Private Vault / Backblaze B2.
    func syncPortfolioToCloud(password: String?) {
        let config = data.cloudConfig
        let creds = cloudCredentials
        let cleanPassword = (password?.isEmpty == false) ? password : nil

        if config.provider == .githubPrivate && cleanPassword == nil {
            portfolioStatusMessage = "Encryption password is required to sync your portfolio to GitHub Private Vault."
            return
        }

        let deviceName = Host.current().localizedName ?? "Mac"
        let projectsSnapshot = data.managedProjects
        let customSecretsMap = data.customSecretPaths
        let storeFile = storeURL

        portfolioIsBusy = true
        portfolioStatusMessage = "Scanning secrets across \(projectsSnapshot.count) project(s) & syncing portfolio to \(config.provider.shortName)..."

        Task.detached(priority: .userInitiated) {
            do {
                // Scan secrets for every locally available Active / Recent / Pinned project
                var secretsByID: [UUID: [TrackedSecretFile]] = [:]
                var secretCounts: [UUID: Int] = [:]
                for proj in projectsSnapshot where proj.state != .archived && proj.existsLocally {
                    let custom = customSecretsMap[proj.localPath] ?? []
                    let (files, _) = Self.performSecretScan(projectPath: proj.localPath, customPaths: custom)
                    secretsByID[proj.id] = files
                    secretCounts[proj.id] = files.count
                }

                let finalSecretCounts = secretCounts

                // Update metadata & persist pm_store.json before packaging it into the bundle
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    let now = Date()
                    self.data.lastPortfolioSyncAt = now
                    self.data.lastSyncedDeviceName = deviceName
                    for i in self.data.managedProjects.indices {
                        let pid = self.data.managedProjects[i].id
                        if let cnt = finalSecretCounts[pid] {
                            self.data.managedProjects[i].lastSyncedSecretsCount = cnt
                            self.data.managedProjects[i].lastSyncedAt = now
                        }
                    }
                    self.save()
                }

                let bundle = try CloudBackupService.createPortfolioBundle(
                    projects: projectsSnapshot,
                    secretsByProjectID: secretsByID,
                    storeFileURL: storeFile,
                    password: cleanPassword,
                    deviceName: deviceName
                )
                defer { try? FileManager.default.removeItem(at: bundle.tempDir) }

                let archiveData = try Data(contentsOf: bundle.archiveURL)
                let df = DateFormatter()
                df.dateFormat = "yyyy-MM-dd_HH-mm-ss"
                let stamp = df.string(from: Date())
                let ext = bundle.encrypted ? "tar.gz.enc" : "tar.gz"
                let prefix = config.keyPrefix.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
                let basePrefix = prefix.isEmpty ? "portfolio" : "\(prefix)/portfolio"
                let historyKey = "\(basePrefix)/\(stamp).\(ext)"
                let latestKey = "\(basePrefix)/latest-portfolio.\(ext)"

                let targetLabel: String
                if config.provider == .githubPrivate {
                    try CloudBackupService.uploadToGitHubVault(
                        repoFullName: config.githubRepo,
                        branch: config.githubBranch,
                        remotePath: historyKey,
                        data: archiveData,
                        commitMessage: "FlutterPulse portfolio sync from \(deviceName) (\(stamp))"
                    )
                    try CloudBackupService.uploadToGitHubVault(
                        repoFullName: config.githubRepo,
                        branch: config.githubBranch,
                        remotePath: latestKey,
                        data: archiveData,
                        commitMessage: "Update latest portable portfolio from \(deviceName)"
                    )
                    targetLabel = config.githubRepo
                } else {
                    try await CloudBackupService.uploadToS3(config: config, creds: creds, objectKey: historyKey, data: archiveData)
                    try await CloudBackupService.uploadToS3(config: config, creds: creds, objectKey: latestKey, data: archiveData)
                    targetLabel = config.bucketName
                }

                let record = CloudBackupRecord(
                    provider: config.provider,
                    projectPath: "ALL_PROJECTS",
                    projectName: "Full Portfolio (\(projectsSnapshot.count) projects)",
                    remoteKey: latestKey,
                    bucketOrRepo: targetLabel,
                    fileCount: bundle.fileCount,
                    totalBytes: Int64(archiveData.count),
                    encrypted: bundle.encrypted,
                    includesWorkspace: true
                )

                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.portfolioIsBusy = false
                    self.data.cloudBackupRecords.insert(record, at: 0)
                    self.save()
                    let msg = "Synced \(projectsSnapshot.count) project(s) + \(bundle.fileCount - 1) secret file(s) to \(config.provider.shortName) (\(latestKey)). Ready for any new Mac!"
                    self.portfolioStatusMessage = msg
                    self.cloudStatusMessage = msg
                    self.refreshCloudBackupsList()
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.portfolioIsBusy = false
                    self?.portfolioStatusMessage = "Portfolio sync failed: \(error.localizedDescription)"
                }
            }
        }
    }

    /// Pulls the latest portable portfolio snapshot onto a new (or secondary) Mac,
    /// restoring all Active & Recent projects, tasks, R&D, meetings, links, and staging per-project secrets.
    func pullPortfolioFromCloud(password: String?, remoteKey: String? = nil) {
        let config = data.cloudConfig
        let creds = cloudCredentials
        let storeFile = storeURL
        let cleanPassword = (password?.isEmpty == false) ? password : nil

        let prefix = config.keyPrefix.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let basePrefix = prefix.isEmpty ? "portfolio" : "\(prefix)/portfolio"
        let keyToFetch: String
        if let remoteKey, !remoteKey.isEmpty {
            keyToFetch = remoteKey
        } else {
            keyToFetch = cleanPassword != nil ? "\(basePrefix)/latest-portfolio.tar.gz.enc" : "\(basePrefix)/latest-portfolio.tar.gz"
        }

        portfolioIsBusy = true
        portfolioStatusMessage = "Pulling portfolio '\(keyToFetch)' from \(config.provider.shortName)..."

        Task.detached(priority: .userInitiated) {
            do {
                let archiveData: Data
                if config.provider == .githubPrivate {
                    archiveData = try CloudBackupService.downloadFromGitHubVault(
                        repoFullName: config.githubRepo,
                        branch: config.githubBranch,
                        remotePath: keyToFetch
                    )
                } else {
                    archiveData = try await CloudBackupService.downloadFromS3(
                        config: config,
                        creds: creds,
                        objectKey: keyToFetch
                    )
                }

                // Save a local pre-pull snapshot so nothing on this Mac is ever lost
                let prePullBak = storeFile.deletingLastPathComponent().appendingPathComponent("pm_store.pre-pull.bak.json")
                if FileManager.default.fileExists(atPath: storeFile.path) {
                    try? FileManager.default.removeItem(at: prePullBak)
                    try? FileManager.default.copyItem(at: storeFile, to: prePullBak)
                }

                let localCloudConfig = config
                let localCloneDir = await MainActor.run { self.data.defaultCloneDirectory }

                let summary = try CloudBackupService.restorePortfolioBundle(
                    archiveData: archiveData,
                    isEncrypted: keyToFetch.hasSuffix(".enc"),
                    password: cleanPassword,
                    storeFileURL: storeFile
                )

                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.portfolioIsBusy = false
                    if summary.restoredWorkspace {
                        self.load()
                        // Preserve this Mac's active cloud connection settings & clone directory
                        self.data.cloudConfig = localCloudConfig
                        if !localCloneDir.isEmpty {
                            self.data.defaultCloneDirectory = localCloneDir
                        }
                        self.save()
                    }
                    let count = self.data.managedProjects.count
                    let missing = self.data.managedProjects.filter { !$0.existsLocally && $0.state != .archived }.count
                    self.portfolioStatusMessage = "Pulled \(count) project(s) from \(config.provider.shortName) (\(summary.totalStagedSecretFiles) secret file(s) staged). \(missing) ready to clone on this Mac."
                    self.cloudStatusMessage = self.portfolioStatusMessage
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.portfolioIsBusy = false
                    self?.portfolioStatusMessage = "Portfolio pull failed: \(error.localizedDescription)"
                }
            }
        }
    }

    // MARK: - Portfolio Helpers

    private func refreshManagedProjectGitMetadata(id: UUID, path: String) {
        Task.detached(priority: .utility) {
            let git = Self.inspectGitRepo(projectPath: path)
            guard git.isGitRepo else { return }
            await MainActor.run { [weak self] in
                guard let self, let idx = self.data.managedProjects.firstIndex(where: { $0.id == id }) else { return }
                var changed = false
                if !git.remoteURL.isEmpty && self.data.managedProjects[idx].gitRemoteURL != git.remoteURL {
                    self.data.managedProjects[idx].gitRemoteURL = git.remoteURL
                    self.data.managedProjects[idx].browserURL = git.browserURL
                    changed = true
                }
                if !git.currentBranch.isEmpty && self.data.managedProjects[idx].defaultBranch != git.currentBranch {
                    self.data.managedProjects[idx].defaultBranch = git.currentBranch
                    changed = true
                }
                if changed { self.save() }
            }
        }
    }

    nonisolated private static func detectProjectStack(at path: String) -> String {
        let fm = FileManager.default
        if fm.fileExists(atPath: path + "/pubspec.yaml") { return "Flutter" }
        if fm.fileExists(atPath: path + "/Package.swift") || fm.fileExists(atPath: path + "/build.sh") { return "Swift / macOS" }
        if fm.fileExists(atPath: path + "/package.json") { return "Node / Web" }
        if fm.fileExists(atPath: path + "/pyproject.toml") || fm.fileExists(atPath: path + "/requirements.txt") { return "Python" }
        return "Project"
    }

    nonisolated private static func performCloneAndHydrate(project: ManagedProject, rootPath: String, targetURL: URL) -> Result<Int, Error> {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: URL(fileURLWithPath: rootPath), withIntermediateDirectories: true)

            var needsClone = true
            if fm.fileExists(atPath: targetURL.path) {
                let gitDir = targetURL.appendingPathComponent(".git").path
                if fm.fileExists(atPath: gitDir) {
                    // Existing git repository: fast-forward pull latest changes safely
                    _ = runGit(projectPath: targetURL.path, args: ["pull", "--ff-only"])
                    needsClone = false
                } else {
                    let contents = (try? fm.contentsOfDirectory(atPath: targetURL.path)) ?? []
                    if contents.isEmpty {
                        try? fm.removeItem(at: targetURL)
                    } else {
                        return .failure(NSError(domain: "PortfolioClone", code: 2, userInfo: [
                            NSLocalizedDescriptionKey: "Folder \(targetURL.path) already exists and is not empty. Use Relink Folder or choose a different Clone Folder."
                        ]))
                    }
                }
            }

            if needsClone {
                func tryGitClone(_ url: String) -> (Int32, String) {
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
                    proc.arguments = ["clone", url, targetURL.path]
                    var env = ProcessInfo.processInfo.environment
                    env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
                    env["GIT_TERMINAL_PROMPT"] = "0"
                    proc.environment = env
                    let errPipe = Pipe()
                    proc.standardOutput = Pipe()
                    proc.standardError = errPipe
                    do {
                        try proc.run()
                        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                        proc.waitUntilExit()
                        return (proc.terminationStatus, String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
                    } catch {
                        return (-1, error.localizedDescription)
                    }
                }

                var (code, errMsg) = tryGitClone(project.gitRemoteURL)
                // Automatic SSH -> HTTPS fallback on brand-new Macs without SSH keys yet
                if code != 0 && project.gitRemoteURL.hasPrefix("git@") && !project.browserURL.isEmpty {
                    try? fm.removeItem(at: targetURL)
                    let httpsClone = project.browserURL.hasSuffix(".git") ? project.browserURL : project.browserURL + ".git"
                    (code, errMsg) = tryGitClone(httpsClone)
                }
                guard code == 0 else {
                    return .failure(NSError(domain: "PortfolioClone", code: 1, userInfo: [
                        NSLocalizedDescriptionKey: errMsg.isEmpty ? "git clone failed" : errMsg
                    ]))
                }
            }

            let hydrated = (try? CloudBackupService.hydrateStagedSecrets(projectID: project.id, into: targetURL.path)) ?? 0
            return .success(hydrated)
        } catch {
            return .failure(error)
        }
    }
}
