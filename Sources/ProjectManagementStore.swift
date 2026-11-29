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

    private let storeURL: URL

    init() {
        let appSupport = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/FlutterPulse", isDirectory: true)
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        self.storeURL = appSupport.appendingPathComponent("pm_store.json")
        load()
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
}
