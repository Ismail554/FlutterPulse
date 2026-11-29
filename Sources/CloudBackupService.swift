import CryptoKit
import Foundation

/// Native macOS Cloud Backup Engine supporting:
/// 1. Cloudflare R2 (10 GB/mo free, zero egress) & any S3-compatible provider (Backblaze B2, MinIO) via pure-Swift AWS SigV4.
/// 2. GitHub Private Vault (100% free unlimited private repos) via authenticated `gh` CLI.
enum CloudBackupService {

    struct BundleResult: Sendable {
        let archiveURL: URL
        let tempDir: URL
        let fileCount: Int
        let totalRawBytes: Int64
        let encrypted: Bool
    }

    struct RestoreSummary: Sendable {
        let restoredSecretCount: Int
        let restoredWorkspace: Bool
    }

    struct PortfolioRestoreSummary: Sendable {
        let restoredWorkspace: Bool
        let stagedProjectSecretsCount: Int
        let totalStagedSecretFiles: Int
    }

    // MARK: - Portable Multi-Project Portfolio Bundle (Cross-Device Sync)

    nonisolated static var stagedSecretsRootURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/FlutterPulse/staged_portfolio_secrets", isDirectory: true)
    }

    nonisolated static func stagedSecretsCount(for projectID: UUID) -> Int {
        let dir = stagedSecretsRootURL.appendingPathComponent(projectID.uuidString, isDirectory: true)
        guard FileManager.default.fileExists(atPath: dir.path),
              let enumerator = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey]) else {
            return 0
        }
        var count = 0
        for case let url as URL in enumerator {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                count += 1
            }
        }
        return count
    }

    nonisolated static func createPortfolioBundle(
        projects: [ManagedProject],
        secretsByProjectID: [UUID: [TrackedSecretFile]],
        storeFileURL: URL,
        password: String?,
        deviceName: String
    ) throws -> BundleResult {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("flutterpulse_portfolio_\(UUID().uuidString)", isDirectory: true)
        let stageDir = tmpDir.appendingPathComponent("portfolio", isDirectory: true)
        try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)

        var totalBytes: Int64 = 0
        var totalFiles = 0

        // 1. Copy full PM workspace store (contains managedProjects, tasks, logs, R&D, meetings, links, assets)
        if fm.fileExists(atPath: storeFileURL.path) {
            let dst = stageDir.appendingPathComponent("pm_store.json")
            try fm.copyItem(at: storeFileURL, to: dst)
            let attrs = try? fm.attributesOfItem(atPath: storeFileURL.path)
            totalBytes += (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            totalFiles += 1
        }

        // 2. Copy secrets for every active/recent project keyed by project UUID so they survive path changes across Macs
        let secretsRoot = stageDir.appendingPathComponent("project-secrets", isDirectory: true)
        var projectManifest: [[String: Any]] = []

        for proj in projects {
            let files = secretsByProjectID[proj.id] ?? []
            var relPaths: [String] = []
            if !files.isEmpty {
                let projSecDir = secretsRoot.appendingPathComponent(proj.id.uuidString, isDirectory: true)
                for sec in files {
                    let src = URL(fileURLWithPath: sec.absolutePath)
                    guard fm.fileExists(atPath: src.path) else { continue }
                    let dst = projSecDir.appendingPathComponent(sec.relativePath)
                    try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
                    try fm.copyItem(at: src, to: dst)
                    totalBytes += sec.sizeBytes
                    totalFiles += 1
                    relPaths.append(sec.relativePath)
                }
            }
            projectManifest.append([
                "id": proj.id.uuidString,
                "name": proj.name,
                "state": proj.state.rawValue,
                "gitRemoteURL": proj.gitRemoteURL,
                "secretFiles": relPaths
            ])
        }

        let manifest: [String: Any] = [
            "formatVersion": 3,
            "kind": "portfolio",
            "deviceName": deviceName,
            "createdAt": ISO8601DateFormatter().string(from: Date()),
            "projects": projectManifest
        ]
        let manifestData = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        try manifestData.write(to: stageDir.appendingPathComponent("portfolio-manifest.json"))

        let tarURL = tmpDir.appendingPathComponent("portfolio.tar.gz")
        let tarProc = Process()
        tarProc.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tarProc.arguments = ["-czf", tarURL.path, "-C", tmpDir.path, "portfolio"]
        try tarProc.run()
        tarProc.waitUntilExit()
        guard tarProc.terminationStatus == 0 else {
            try? fm.removeItem(at: tmpDir)
            throw makeError("Failed to archive portfolio bundle.")
        }

        if let password, !password.isEmpty {
            let encURL = tmpDir.appendingPathComponent("portfolio.tar.gz.enc")
            let encProc = Process()
            encProc.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
            encProc.arguments = ["enc", "-aes-256-cbc", "-salt", "-pbkdf2", "-in", tarURL.path, "-out", encURL.path, "-pass", "stdin"]
            let inPipe = Pipe()
            encProc.standardInput = inPipe
            encProc.standardError = Pipe()
            try encProc.run()
            if let pwData = (password + "\n").data(using: .utf8) {
                inPipe.fileHandleForWriting.write(pwData)
            }
            inPipe.fileHandleForWriting.closeFile()
            encProc.waitUntilExit()
            guard encProc.terminationStatus == 0 else {
                try? fm.removeItem(at: tmpDir)
                throw makeError("AES-256 encryption of portfolio bundle failed.")
            }
            return BundleResult(archiveURL: encURL, tempDir: tmpDir, fileCount: totalFiles, totalRawBytes: totalBytes, encrypted: true)
        }

        return BundleResult(archiveURL: tarURL, tempDir: tmpDir, fileCount: totalFiles, totalRawBytes: totalBytes, encrypted: false)
    }

    nonisolated static func restorePortfolioBundle(
        archiveData: Data,
        isEncrypted: Bool,
        password: String?,
        storeFileURL: URL,
        stagedSecretsRoot: URL = stagedSecretsRootURL
    ) throws -> PortfolioRestoreSummary {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("flutterpulse_portfolio_pull_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let tarURL = tmpDir.appendingPathComponent("portfolio.tar.gz")
        if isEncrypted {
            guard let password, !password.isEmpty else {
                throw makeError("Decryption password is required to pull this encrypted portfolio.")
            }
            let encURL = tmpDir.appendingPathComponent("portfolio.tar.gz.enc")
            try archiveData.write(to: encURL)
            let decProc = Process()
            decProc.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
            decProc.arguments = ["enc", "-d", "-aes-256-cbc", "-pbkdf2", "-in", encURL.path, "-out", tarURL.path, "-pass", "stdin"]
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
                throw makeError("Incorrect password or corrupted portfolio archive.")
            }
        } else {
            try archiveData.write(to: tarURL)
        }

        let untar = Process()
        untar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        untar.arguments = ["-xzf", tarURL.path, "-C", tmpDir.path]
        try untar.run()
        untar.waitUntilExit()
        guard untar.terminationStatus == 0 else {
            throw makeError("Failed to extract portfolio archive.")
        }

        // Accept either portfolio/ (v3 portfolio bundle) or payload/ (v2 single-project bundle)
        let portfolioDir = fm.fileExists(atPath: tmpDir.appendingPathComponent("portfolio").path)
            ? tmpDir.appendingPathComponent("portfolio", isDirectory: true)
            : tmpDir.appendingPathComponent("payload", isDirectory: true)

        var restoredWS = false
        let wsFile = portfolioDir.appendingPathComponent("pm_store.json")
        if fm.fileExists(atPath: wsFile.path) {
            try fm.createDirectory(at: storeFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: storeFileURL.path) { try fm.removeItem(at: storeFileURL) }
            try fm.copyItem(at: wsFile, to: storeFileURL)
            restoredWS = true
        }

        // Stage per-project secrets securely (chmod 0700) so cloning any project auto-hydrates them
        var stagedProjects = 0
        var stagedFiles = 0
        let extractedSecretsRoot = portfolioDir.appendingPathComponent("project-secrets", isDirectory: true)
        if fm.fileExists(atPath: extractedSecretsRoot.path) {
            try fm.createDirectory(at: stagedSecretsRoot, withIntermediateDirectories: true)
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stagedSecretsRoot.path)

            let projectDirs = (try? fm.contentsOfDirectory(at: extractedSecretsRoot, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
            for pDir in projectDirs {
                guard (try? pDir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
                let destPDir = stagedSecretsRoot.appendingPathComponent(pDir.lastPathComponent, isDirectory: true)
                if fm.fileExists(atPath: destPDir.path) { try? fm.removeItem(at: destPDir) }
                try fm.copyItem(at: pDir, to: destPDir)
                stagedProjects += 1

                if let en = fm.enumerator(at: destPDir, includingPropertiesForKeys: [.isRegularFileKey]) {
                    for case let f as URL in en {
                        if (try? f.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                            stagedFiles += 1
                        }
                    }
                }
            }
        }

        return PortfolioRestoreSummary(
            restoredWorkspace: restoredWS,
            stagedProjectSecretsCount: stagedProjects,
            totalStagedSecretFiles: stagedFiles
        )
    }

    nonisolated static func hydrateStagedSecrets(
        projectID: UUID,
        into targetProjectPath: String,
        stagedSecretsRoot: URL = stagedSecretsRootURL,
        removeStagedAfterHydrate: Bool = false
    ) throws -> Int {
        let fm = FileManager.default
        let srcDir = stagedSecretsRoot.appendingPathComponent(projectID.uuidString, isDirectory: true).resolvingSymlinksInPath()
        guard fm.fileExists(atPath: srcDir.path) else { return 0 }

        let basePrefix = srcDir.path.hasSuffix("/") ? srcDir.path : srcDir.path + "/"
        var copied = 0
        if let enumerator = fm.enumerator(at: srcDir, includingPropertiesForKeys: [.isRegularFileKey]) {
            for case let fileURL as URL in enumerator {
                guard (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                let resolvedFilePath = fileURL.resolvingSymlinksInPath().path
                guard resolvedFilePath.hasPrefix(basePrefix) else { continue }
                let relPath = String(resolvedFilePath.dropFirst(basePrefix.count))
                let dstURL = URL(fileURLWithPath: targetProjectPath).appendingPathComponent(relPath)
                try fm.createDirectory(at: dstURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: dstURL.path) { try fm.removeItem(at: dstURL) }
                try fm.copyItem(at: fileURL, to: dstURL)
                copied += 1
            }
        }

        if removeStagedAfterHydrate && copied > 0 {
            try? fm.removeItem(at: srcDir)
        }
        return copied
    }

    // MARK: - Credentials Storage (Isolated 0600 file, never backed up in pm_store.json)

    nonisolated static var credentialsURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/FlutterPulse/.cloud_credentials.json")
    }

    nonisolated static func loadCredentials() -> CloudBackupCredentials {
        guard let data = try? Data(contentsOf: credentialsURL),
              let creds = try? JSONDecoder().decode(CloudBackupCredentials.self, from: data) else {
            return CloudBackupCredentials()
        }
        return creds
    }

    nonisolated static func saveCredentials(_ creds: CloudBackupCredentials) {
        let fm = FileManager.default
        let dir = credentialsURL.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if let encoded = try? JSONEncoder().encode(creds) {
            try? encoded.write(to: credentialsURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: credentialsURL.path)
        }
    }

    // MARK: - Bundle Creation & Extraction (Secrets + Optional PM Workspace)

    nonisolated static func createBackupBundle(
        projectPath: String,
        projectName: String,
        secrets: [TrackedSecretFile],
        storeFileURL: URL?,
        includeSecrets: Bool,
        includeWorkspace: Bool,
        password: String?
    ) throws -> BundleResult {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("flutterpulse_cloud_\(UUID().uuidString)", isDirectory: true)
        let stageDir = tmpDir.appendingPathComponent("payload", isDirectory: true)
        try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)

        var totalBytes: Int64 = 0
        var manifestItems: [[String: String]] = []

        if includeSecrets {
            let secretsDir = stageDir.appendingPathComponent("secrets", isDirectory: true)
            try fm.createDirectory(at: secretsDir, withIntermediateDirectories: true)
            for file in secrets {
                let src = URL(fileURLWithPath: file.absolutePath)
                guard fm.fileExists(atPath: src.path) else { continue }
                let dst = secretsDir.appendingPathComponent(file.relativePath)
                try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
                try fm.copyItem(at: src, to: dst)
                totalBytes += file.sizeBytes

                let data = try Data(contentsOf: src)
                let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                manifestItems.append([
                    "relativePath": file.relativePath,
                    "originalPath": file.absolutePath,
                    "sha256": hash
                ])
            }
        }

        var hasWorkspace = false
        if includeWorkspace, let storeFileURL, fm.fileExists(atPath: storeFileURL.path) {
            let dst = stageDir.appendingPathComponent("pm_store.json")
            try fm.copyItem(at: storeFileURL, to: dst)
            let attrs = try? fm.attributesOfItem(atPath: storeFileURL.path)
            totalBytes += (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            hasWorkspace = true
        }

        guard !manifestItems.isEmpty || hasWorkspace else {
            try? fm.removeItem(at: tmpDir)
            throw makeError("Nothing selected to back up (no secret files found and workspace backup disabled).")
        }

        let manifest: [String: Any] = [
            "formatVersion": 2,
            "projectName": projectName,
            "projectPath": projectPath,
            "hasWorkspace": hasWorkspace,
            "createdAt": ISO8601DateFormatter().string(from: Date()),
            "files": manifestItems
        ]
        let manifestData = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        try manifestData.write(to: stageDir.appendingPathComponent("backup-manifest.json"))

        let tarURL = tmpDir.appendingPathComponent("backup.tar.gz")
        let tarProc = Process()
        tarProc.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tarProc.arguments = ["-czf", tarURL.path, "-C", tmpDir.path, "payload"]
        try tarProc.run()
        tarProc.waitUntilExit()
        guard tarProc.terminationStatus == 0 else {
            try? fm.removeItem(at: tmpDir)
            throw makeError("Failed to create compressed tar archive.")
        }

        if let password, !password.isEmpty {
            let encURL = tmpDir.appendingPathComponent("backup.tar.gz.enc")
            let encProc = Process()
            encProc.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
            encProc.arguments = ["enc", "-aes-256-cbc", "-salt", "-pbkdf2", "-in", tarURL.path, "-out", encURL.path, "-pass", "stdin"]
            let inPipe = Pipe()
            encProc.standardInput = inPipe
            encProc.standardError = Pipe()
            try encProc.run()
            if let pwData = (password + "\n").data(using: .utf8) {
                inPipe.fileHandleForWriting.write(pwData)
            }
            inPipe.fileHandleForWriting.closeFile()
            encProc.waitUntilExit()
            guard encProc.terminationStatus == 0 else {
                try? fm.removeItem(at: tmpDir)
                throw makeError("AES-256 encryption failed.")
            }
            return BundleResult(
                archiveURL: encURL,
                tempDir: tmpDir,
                fileCount: manifestItems.count + (hasWorkspace ? 1 : 0),
                totalRawBytes: totalBytes,
                encrypted: true
            )
        }

        return BundleResult(
            archiveURL: tarURL,
            tempDir: tmpDir,
            fileCount: manifestItems.count + (hasWorkspace ? 1 : 0),
            totalRawBytes: totalBytes,
            encrypted: false
        )
    }

    nonisolated static func restoreBackupBundle(
        archiveData: Data,
        isEncrypted: Bool,
        password: String?,
        targetProjectPath: String,
        storeFileURL: URL?,
        restoreWorkspace: Bool
    ) throws -> RestoreSummary {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("flutterpulse_cloud_restore_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let tarURL = tmpDir.appendingPathComponent("archive.tar.gz")
        if isEncrypted {
            guard let password, !password.isEmpty else {
                throw makeError("Decryption password is required for encrypted cloud backups.")
            }
            let encURL = tmpDir.appendingPathComponent("archive.tar.gz.enc")
            try archiveData.write(to: encURL)

            let decProc = Process()
            decProc.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
            decProc.arguments = ["enc", "-d", "-aes-256-cbc", "-pbkdf2", "-in", encURL.path, "-out", tarURL.path, "-pass", "stdin"]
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
                throw makeError("Wrong decryption password or corrupted cloud backup.")
            }
        } else {
            try archiveData.write(to: tarURL)
        }

        let untar = Process()
        untar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        untar.arguments = ["-xzf", tarURL.path, "-C", tmpDir.path]
        try untar.run()
        untar.waitUntilExit()
        guard untar.terminationStatus == 0 else {
            throw makeError("Failed to extract backup archive.")
        }

        let payloadDir = tmpDir.appendingPathComponent("payload", isDirectory: true)
        let manifestURL = payloadDir.appendingPathComponent("backup-manifest.json")
        guard fm.fileExists(atPath: manifestURL.path),
              let mData = try? Data(contentsOf: manifestURL),
              let json = try? JSONSerialization.jsonObject(with: mData) as? [String: Any] else {
            throw makeError("Backup manifest missing or invalid.")
        }

        var restoredCount = 0
        if let files = json["files"] as? [[String: String]], !targetProjectPath.isEmpty {
            let secretsDir = payloadDir.appendingPathComponent("secrets", isDirectory: true)
            for item in files {
                guard let rel = item["relativePath"] else { continue }
                let src = secretsDir.appendingPathComponent(rel)
                guard fm.fileExists(atPath: src.path) else { continue }
                let dst = URL(fileURLWithPath: targetProjectPath).appendingPathComponent(rel)
                try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
                try fm.copyItem(at: src, to: dst)
                restoredCount += 1
            }
        }

        var restoredWS = false
        let wsBackup = payloadDir.appendingPathComponent("pm_store.json")
        if restoreWorkspace, let storeFileURL, fm.fileExists(atPath: wsBackup.path) {
            try fm.createDirectory(at: storeFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: storeFileURL.path) { try fm.removeItem(at: storeFileURL) }
            try fm.copyItem(at: wsBackup, to: storeFileURL)
            restoredWS = true
        }

        return RestoreSummary(restoredSecretCount: restoredCount, restoredWorkspace: restoredWS)
    }

    // MARK: - Cloudflare R2 / S3-Compatible (Pure Swift AWS SigV4)

    nonisolated static func testS3Connection(config: CloudBackupConfig, creds: CloudBackupCredentials) async throws -> String {
        let objects = try await listS3Objects(config: config, creds: creds)
        return "Connected to \(config.provider.shortName) bucket '\(config.bucketName)' (\(objects.count) backup(s) found)."
    }

    nonisolated static func uploadToS3(
        config: CloudBackupConfig,
        creds: CloudBackupCredentials,
        objectKey: String,
        data: Data
    ) async throws {
        let req = try buildSignedS3Request(
            method: "PUT",
            config: config,
            creds: creds,
            objectKey: objectKey,
            queryItems: [],
            body: data,
            contentType: "application/octet-stream"
        )
        let (respData, http) = try await performS3RequestWithRetry(req)
        guard (200...299).contains(http.statusCode) else {
            let detail = extractS3ErrorMessage(from: respData)
            throw makeError("\(config.provider.shortName) upload failed (HTTP \(http.statusCode)): \(detail)")
        }
    }

    nonisolated static func listS3Objects(
        config: CloudBackupConfig,
        creds: CloudBackupCredentials
    ) async throws -> [RemoteCloudObject] {
        let prefix = config.keyPrefix.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        var qItems: [(String, String)] = [("list-type", "2")]
        if !prefix.isEmpty {
            qItems.append(("prefix", prefix + "/"))
        }
        let req = try buildSignedS3Request(
            method: "GET",
            config: config,
            creds: creds,
            objectKey: nil,
            queryItems: qItems,
            body: Data(),
            contentType: nil
        )
        let (respData, http) = try await performS3RequestWithRetry(req)
        guard (200...299).contains(http.statusCode) else {
            let detail = extractS3ErrorMessage(from: respData)
            throw makeError("\(config.provider.shortName) list failed (HTTP \(http.statusCode)): \(detail)")
        }
        return parseS3ListXML(data: respData, provider: config.provider, bucket: config.bucketName)
    }

    nonisolated static func downloadFromS3(
        config: CloudBackupConfig,
        creds: CloudBackupCredentials,
        objectKey: String
    ) async throws -> Data {
        let req = try buildSignedS3Request(
            method: "GET",
            config: config,
            creds: creds,
            objectKey: objectKey,
            queryItems: [],
            body: Data(),
            contentType: nil
        )
        let (respData, http) = try await performS3RequestWithRetry(req)
        guard (200...299).contains(http.statusCode) else {
            let detail = extractS3ErrorMessage(from: respData)
            throw makeError("\(config.provider.shortName) download failed (HTTP \(http.statusCode)): \(detail)")
        }
        return respData
    }

    nonisolated private static func performS3RequestWithRetry(_ request: URLRequest, maxAttempts: Int = 3) async throws -> (Data, HTTPURLResponse) {
        var lastError: Error?
        for attempt in 1...maxAttempts {
            do {
                let (data, resp) = try await URLSession.shared.data(for: request)
                guard let http = resp as? HTTPURLResponse else {
                    throw makeError("Invalid HTTP response from S3 endpoint.")
                }
                if (500...599).contains(http.statusCode) && attempt < maxAttempts {
                    try? await Task.sleep(nanoseconds: UInt64(attempt) * 600_000_000)
                    continue
                }
                return (data, http)
            } catch {
                lastError = error
                if attempt < maxAttempts {
                    try? await Task.sleep(nanoseconds: UInt64(attempt) * 600_000_000)
                    continue
                }
            }
        }
        throw lastError ?? makeError("S3 network request failed after retries.")
    }

    nonisolated static func extractS3ErrorMessage(from data: Data) -> String {
        guard let raw = String(data: data, encoding: .utf8), !raw.isEmpty else {
            return "Empty response body"
        }
        func tag(_ name: String) -> String? {
            guard let start = raw.range(of: "<\(name)>"),
                  let end = raw.range(of: "</\(name)>", range: start.upperBound..<raw.endIndex) else { return nil }
            return String(raw[start.upperBound..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let code = tag("Code")
        let msg = tag("Message")
        if let code, let msg { return "\(code) — \(msg)" }
        if let msg { return msg }
        if let code { return code }
        return String(raw.prefix(220))
    }

    nonisolated static func buildSignedS3Request(
        method: String,
        config: CloudBackupConfig,
        creds: CloudBackupCredentials,
        objectKey: String?,
        queryItems: [(String, String)],
        body: Data,
        contentType: String?,
        date: Date = Date()
    ) throws -> URLRequest {
        let endpointStr = config.resolvedEndpointURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let bucket = config.bucketName.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let accessKey = creds.accessKeyID.trimmingCharacters(in: .whitespacesAndNewlines)
        let secretKey = creds.secretAccessKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let region = config.region.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "auto" : config.region.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !endpointStr.isEmpty, let endpointURL = URL(string: endpointStr), let host = endpointURL.host else {
            throw makeError("Invalid or missing Endpoint / Cloudflare Account ID.")
        }
        guard !bucket.isEmpty else { throw makeError("Bucket name is required.") }
        guard !accessKey.isEmpty, !secretKey.isEmpty else {
            throw makeError("Access Key ID and Secret Access Key are required.")
        }

        // Canonical URI (path-style: /<bucket> or /<bucket>/<key>)
        var pathParts = [awsURIEncode(bucket)]
        if let objectKey, !objectKey.isEmpty {
            let keyParts = objectKey.split(separator: "/").map { awsURIEncode(String($0)) }
            pathParts.append(contentsOf: keyParts)
        }
        let canonicalURI = "/" + pathParts.joined(separator: "/")

        // Canonical Query String (sorted by encoded key, then value)
        let encodedQuery: [(String, String)] = queryItems.map { pair in
            (awsURIEncode(pair.0), awsURIEncode(pair.1))
        }
        let sortedQuery: [(String, String)] = encodedQuery.sorted { lhs, rhs in
            if lhs.0 == rhs.0 { return lhs.1 < rhs.1 }
            return lhs.0 < rhs.0
        }
        let canonicalQuery = sortedQuery.map { "\($0.0)=\($0.1)" }.joined(separator: "&")

        var fullURLStr = endpointStr + canonicalURI
        if !canonicalQuery.isEmpty {
            fullURLStr += "?" + canonicalQuery
        }
        guard let finalURL = URL(string: fullURLStr) else {
            throw makeError("Could not build request URL: \(fullURLStr)")
        }

        let hostHeader = endpointURL.port != nil ? "\(host):\(endpointURL.port!)" : host
        let amzDate = iso8601BasicDateTime(date)
        let dateStamp = String(amzDate.prefix(8))
        let payloadHash = sha256Hex(body)

        let canonicalHeaders =
            "host:\(hostHeader)\n" +
            "x-amz-content-sha256:\(payloadHash)\n" +
            "x-amz-date:\(amzDate)\n"
        let signedHeaders = "host;x-amz-content-sha256;x-amz-date"

        let canonicalRequest = [
            method,
            canonicalURI,
            canonicalQuery,
            canonicalHeaders,
            signedHeaders,
            payloadHash
        ].joined(separator: "\n")

        let credentialScope = "\(dateStamp)/\(region)/s3/aws4_request"
        let stringToSign = [
            "AWS4-HMAC-SHA256",
            amzDate,
            credentialScope,
            sha256Hex(Data(canonicalRequest.utf8))
        ].joined(separator: "\n")

        let kDate = hmacSHA256(key: Data(("AWS4" + secretKey).utf8), message: dateStamp)
        let kRegion = hmacSHA256(key: kDate, message: region)
        let kService = hmacSHA256(key: kRegion, message: "s3")
        let kSigning = hmacSHA256(key: kService, message: "aws4_request")
        let signature = hmacSHA256(key: kSigning, message: stringToSign).map { String(format: "%02x", $0) }.joined()

        let authorization = "AWS4-HMAC-SHA256 Credential=\(accessKey)/\(credentialScope), SignedHeaders=\(signedHeaders), Signature=\(signature)"

        var request = URLRequest(url: finalURL)
        request.httpMethod = method
        request.timeoutInterval = 45
        request.setValue(hostHeader, forHTTPHeaderField: "Host")
        request.setValue(payloadHash, forHTTPHeaderField: "x-amz-content-sha256")
        request.setValue(amzDate, forHTTPHeaderField: "x-amz-date")
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        if let contentType {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        if !body.isEmpty {
            request.httpBody = body
        }
        return request
    }

    // MARK: - GitHub Private Vault (100% Free via authenticated `gh` CLI)

    nonisolated static func ghExecutablePath() -> String? {
        let candidates = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    nonisolated static func detectGitHubUser() -> String? {
        guard let gh = ghExecutablePath() else { return nil }
        let res = runProcess(gh, args: ["api", "user", "--jq", ".login"])
        guard res.code == 0 else { return nil }
        let user = res.out.trimmingCharacters(in: .whitespacesAndNewlines)
        return user.isEmpty ? nil : user
    }

    nonisolated static func ensureGitHubPrivateVault(repoFullName: String) throws -> String {
        guard let gh = ghExecutablePath() else {
            throw makeError("GitHub CLI (`gh`) not found. Install via `brew install gh` and run `gh auth login`.")
        }
        let cleanRepo = repoFullName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanRepo.isEmpty else {
            throw makeError("Enter a repository name (e.g. username/flutterpulse-backup-vault).")
        }

        // Check if repo already exists
        let check = runProcess(gh, args: ["repo", "view", cleanRepo, "--json", "nameWithOwner,isPrivate"])
        if check.code == 0 {
            if check.out.contains("\"isPrivate\":false") {
                throw makeError("Safety block: '\(cleanRepo)' is a PUBLIC repository! Only private repos are allowed for backups.")
            }
            return "Verified private GitHub vault: \(cleanRepo)"
        }

        // Create private repo
        let create = runProcess(gh, args: [
            "repo", "create", cleanRepo,
            "--private",
            "--description", "Encrypted backup vault managed by FlutterPulse",
            "--add-readme"
        ])
        guard create.code == 0 else {
            throw makeError("Failed to create private GitHub repo '\(cleanRepo)': \(create.err.isEmpty ? create.out : create.err)")
        }
        return "Created private GitHub vault repository: \(cleanRepo)"
    }

    nonisolated static func uploadToGitHubVault(
        repoFullName: String,
        branch: String,
        remotePath: String,
        data: Data,
        commitMessage: String
    ) throws {
        guard let gh = ghExecutablePath() else {
            throw makeError("GitHub CLI (`gh`) not found.")
        }
        // Guard GitHub Contents API payload limit (~45 MB raw -> ~60 MB base64)
        if data.count > 45 * 1024 * 1024 {
            throw makeError("Archive is \(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)), exceeding GitHub Contents API limit. Use Cloudflare R2 (10 GB Free) for large archives.")
        }
        let cleanRepo = repoFullName.trimmingCharacters(in: .whitespacesAndNewlines)
        // Safety check: confirm repository is private before uploading any backup
        let check = runProcess(gh, args: ["repo", "view", cleanRepo, "--json", "isPrivate"])
        guard check.code == 0 else {
            throw makeError("Cannot access repo '\(cleanRepo)'. Click 'Create / Verify Private Vault' first.")
        }
        if check.out.contains("\"isPrivate\":false") {
            throw makeError("Refused upload: '\(cleanRepo)' is PUBLIC. Use a private repo only.")
        }

        let targetBranch = branch.isEmpty ? "main" : branch
        var payload: [String: Any] = [
            "message": commitMessage,
            "content": data.base64EncodedString(),
            "branch": targetBranch
        ]

        // If the remote file already exists (e.g. latest-portfolio.tar.gz.enc), pass its current SHA to update cleanly
        let apiPath = "repos/\(cleanRepo)/contents/\(remotePath)"
        let existingCheck = runProcess(gh, args: ["api", "\(apiPath)?ref=\(targetBranch)", "--jq", ".sha"])
        if existingCheck.code == 0 {
            let existingSHA = existingCheck.out.trimmingCharacters(in: .whitespacesAndNewlines)
            if !existingSHA.isEmpty && existingSHA != "null" {
                payload["sha"] = existingSHA
            }
        }

        let payloadData = try JSONSerialization.data(withJSONObject: payload)
        let tmpJSON = FileManager.default.temporaryDirectory.appendingPathComponent("gh_upload_\(UUID().uuidString).json")
        try payloadData.write(to: tmpJSON)
        defer { try? FileManager.default.removeItem(at: tmpJSON) }

        let res = runProcess(gh, args: ["api", "--method", "PUT", apiPath, "--input", tmpJSON.path])
        guard res.code == 0 else {
            throw makeError("GitHub upload failed: \(res.err.isEmpty ? res.out : res.err)")
        }
    }

    nonisolated static func listGitHubVaultBackups(repoFullName: String, branch: String, prefix: String) throws -> [RemoteCloudObject] {
        guard let gh = ghExecutablePath() else {
            throw makeError("GitHub CLI (`gh`) not found.")
        }
        let cleanRepo = repoFullName.trimmingCharacters(in: .whitespacesAndNewlines)
        let br = branch.isEmpty ? "main" : branch
        let res = runProcess(gh, args: ["api", "repos/\(cleanRepo)/git/trees/\(br)?recursive=1"])
        guard res.code == 0 else {
            throw makeError("Could not list backups in '\(cleanRepo)': \(res.err.isEmpty ? res.out : res.err)")
        }
        guard let jsonData = res.out.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let tree = root["tree"] as? [[String: Any]] else {
            return []
        }

        let cleanPrefix = prefix.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        var results: [RemoteCloudObject] = []
        for entry in tree {
            guard let type = entry["type"] as? String, type == "blob",
                  let path = entry["path"] as? String else { continue }
            if !cleanPrefix.isEmpty && !path.hasPrefix(cleanPrefix + "/") { continue }
            guard path.hasSuffix(".tar.gz.enc") || path.hasSuffix(".tar.gz") else { continue }
            let size = (entry["size"] as? NSNumber)?.int64Value ?? 0
            results.append(RemoteCloudObject(
                key: path,
                sizeBytes: size,
                lastModified: "GitHub (\(br))",
                provider: .githubPrivate,
                bucketOrRepo: cleanRepo
            ))
        }
        return results.sorted { $0.key > $1.key }
    }

    nonisolated static func downloadFromGitHubVault(repoFullName: String, branch: String, remotePath: String) throws -> Data {
        guard let gh = ghExecutablePath() else {
            throw makeError("GitHub CLI (`gh`) not found.")
        }
        let cleanRepo = repoFullName.trimmingCharacters(in: .whitespacesAndNewlines)
        let br = branch.isEmpty ? "main" : branch
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: gh)
        proc.arguments = [
            "api",
            "-H", "Accept: application/vnd.github.raw+json",
            "repos/\(cleanRepo)/contents/\(remotePath)?ref=\(br)"
        ]
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        try proc.run()
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {
            let errStr = String(data: errData, encoding: .utf8) ?? "Unknown error"
            throw makeError("GitHub download failed: \(errStr)")
        }
        return outData
    }

    // MARK: - Crypto, Encoding & XML Helpers

    nonisolated private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated private static func hmacSHA256(key: Data, message: String) -> Data {
        let symKey = SymmetricKey(data: key)
        let mac = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: symKey)
        return Data(mac)
    }

    nonisolated private static func iso8601BasicDateTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .iso8601)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return f.string(from: date)
    }

    nonisolated static func awsURIEncode(_ str: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
        return str.addingPercentEncoding(withAllowedCharacters: allowed) ?? str
    }

    nonisolated private static func parseS3ListXML(data: Data, provider: CloudBackupProvider, bucket: String) -> [RemoteCloudObject] {
        let delegate = S3ListXMLParserDelegate(provider: provider, bucket: bucket)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.objects.sorted { $0.lastModified > $1.lastModified }
    }

    nonisolated private static func runProcess(_ exe: String, args: [String]) -> (code: Int32, out: String, err: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: exe)
        proc.arguments = args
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

    nonisolated private static func makeError(_ message: String) -> NSError {
        NSError(domain: "CloudBackupService", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

private final class S3ListXMLParserDelegate: NSObject, XMLParserDelegate {
    let provider: CloudBackupProvider
    let bucket: String
    var objects: [RemoteCloudObject] = []

    private var inContents = false
    private var currentElement = ""
    private var currentKey = ""
    private var currentSize = ""
    private var currentLastMod = ""

    init(provider: CloudBackupProvider, bucket: String) {
        self.provider = provider
        self.bucket = bucket
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        currentElement = elementName
        if elementName == "Contents" {
            inContents = true
            currentKey = ""
            currentSize = ""
            currentLastMod = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inContents else { return }
        switch currentElement {
        case "Key": currentKey += string
        case "Size": currentSize += string
        case "LastModified": currentLastMod += string
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "Contents" {
            inContents = false
            let k = currentKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !k.isEmpty {
                objects.append(RemoteCloudObject(
                    key: k,
                    sizeBytes: Int64(currentSize.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0,
                    lastModified: currentLastMod.trimmingCharacters(in: .whitespacesAndNewlines),
                    provider: provider,
                    bucketOrRepo: bucket
                ))
            }
        }
        currentElement = ""
    }
}
