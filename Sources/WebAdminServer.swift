import AppKit
import Foundation
import Network

/// Lightweight embedded HTTP/1.1 Web Admin server bound to 127.0.0.1.
/// Serves the single-page Web Admin Panel and live REST JSON API directly from FlutterPulse's in-memory stores.
@MainActor
final class WebAdminServer: ObservableObject {
    @Published var isRunning = false
    @Published var port: UInt16 = 4890
    @Published var lastError = ""
    @Published var authToken: String = UserDefaults.standard.string(forKey: "webAdminAuthToken") ?? ""

    var urlString: String { "http://127.0.0.1:\(port)" }

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "local.ismail.FlutterPulse.WebAdmin", qos: .userInitiated)

    private weak var monitor: SystemMonitor?
    private weak var optimizer: OptimizerService?
    private weak var pmStore: ProjectManagementStore?

    func configure(monitor: SystemMonitor, optimizer: OptimizerService, pmStore: ProjectManagementStore) {
        self.monitor = monitor
        self.optimizer = optimizer
        self.pmStore = pmStore
    }

    func setAuthToken(_ token: String) {
        let clean = token.trimmingCharacters(in: .whitespacesAndNewlines)
        authToken = clean
        UserDefaults.standard.set(clean, forKey: "webAdminAuthToken")
    }

    func generateAuthToken() {
        let chars = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789"
        let token = String((0..<24).compactMap { _ in chars.randomElement() })
        setAuthToken(token)
    }

    func start(port: UInt16 = 4890, attemptFallback: Bool = true) {
        stop()
        self.port = port
        self.lastError = ""

        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            guard let nwPort = NWEndpoint.Port(rawValue: port) else {
                lastError = "Invalid port \(port)"
                return
            }
            params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)

            let listener = try NWListener(using: params)
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.isRunning = true
                        self.lastError = ""
                    case .failed(let err):
                        self.isRunning = false
                        // Automatic port fallback (4890..4899) if port is busy
                        if attemptFallback && port < 4899 {
                            self.start(port: port + 1, attemptFallback: true)
                        } else {
                            self.lastError = err.localizedDescription
                        }
                    case .cancelled:
                        self.isRunning = false
                    default:
                        break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] conn in
                self?.accept(connection: conn)
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            self.isRunning = false
            if attemptFallback && port < 4899 {
                start(port: port + 1, attemptFallback: true)
            } else {
                self.lastError = error.localizedDescription
            }
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
    }

    func openInBrowser() {
        if !isRunning {
            start(port: port)
        }
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Connection Reader

    nonisolated private func accept(connection: NWConnection) {
        connection.start(queue: queue)
        receiveHTTPRequest(on: connection, buffer: Data())
    }

    nonisolated private func receiveHTTPRequest(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            var acc = buffer
            if let data, !data.isEmpty {
                acc.append(data)
            }

            if acc.count > 2_000_000 {
                self.sendRaw(on: connection, status: "413 Payload Too Large", contentType: "application/json", body: Data("{\"error\":\"Payload too large\"}".utf8))
                return
            }

            let separator = Data("\r\n\r\n".utf8)
            if let headerRange = acc.range(of: separator) {
                let headerData = acc[..<headerRange.lowerBound]
                let headerStr = String(data: headerData, encoding: .utf8) ?? ""
                let contentLength = Self.parseContentLength(from: headerStr)
                let bodyStart = headerRange.upperBound
                let currentBodyLen = acc.count - bodyStart

                if currentBodyLen >= contentLength || isComplete || error != nil {
                    let bodyData = acc[bodyStart..<min(acc.count, bodyStart + contentLength)]
                    let req = Self.parseRequest(headerStr: headerStr, body: Data(bodyData))
                    Task { @MainActor in
                        let resp = self.route(request: req)
                        self.sendRaw(on: connection, status: resp.status, contentType: resp.contentType, body: resp.body)
                    }
                    return
                }
            }

            if isComplete || error != nil {
                connection.cancel()
                return
            }
            self.receiveHTTPRequest(on: connection, buffer: acc)
        }
    }

    nonisolated private func sendRaw(on connection: NWConnection, status: String, contentType: String, body: Data) {
        let headerLines = [
            "HTTP/1.1 \(status)",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)",
            "Access-Control-Allow-Origin: *",
            "Access-Control-Allow-Methods: GET, POST, PATCH, DELETE, OPTIONS",
            "Access-Control-Allow-Headers: Content-Type, X-FlutterPulse-Token",
            "Cache-Control: no-store",
            "Connection: close"
        ]
        let header = headerLines.joined(separator: "\r\n") + "\r\n\r\n"
        var responseData = Data(header.utf8)
        responseData.append(body)
        connection.send(content: responseData, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            self.queue.asyncAfter(deadline: .now() + 0.05) {
                connection.cancel()
            }
        })
    }

    // MARK: - HTTP Parsing

    private struct HTTPRequest: Sendable {
        let method: String
        let path: String
        let query: [String: String]
        let headers: [String: String]
        let body: Data
    }

    private struct HTTPResponse: Sendable {
        let status: String
        let contentType: String
        let body: Data
    }

    nonisolated private static func parseContentLength(from headers: String) -> Int {
        for line in headers.split(separator: "\r\n") {
            let lower = line.lowercased()
            if lower.hasPrefix("content-length:") {
                let val = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
                return Int(val) ?? 0
            }
        }
        return 0
    }

    nonisolated private static func parseRequest(headerStr: String, body: Data) -> HTTPRequest {
        let firstLine = headerStr.split(separator: "\r\n").first.map(String.init) ?? "GET / HTTP/1.1"
        let parts = firstLine.split(separator: " ")
        let method = parts.count > 0 ? String(parts[0]).uppercased() : "GET"
        let rawTarget = parts.count > 1 ? String(parts[1]) : "/"

        let comps = URLComponents(string: "http://127.0.0.1" + rawTarget)
        let path = comps?.path ?? "/"
        var query: [String: String] = [:]
        for item in comps?.queryItems ?? [] {
            query[item.name] = item.value ?? ""
        }
        var headers: [String: String] = [:]
        for line in headerStr.split(separator: "\r\n").dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                headers[k] = v
            }
        }
        return HTTPRequest(method: method, path: path, query: query, headers: headers, body: body)
    }

    // MARK: - Router

    private func route(request: HTTPRequest) -> HTTPResponse {
        if request.method == "OPTIONS" {
            return HTTPResponse(status: "204 No Content", contentType: "text/plain", body: Data())
        }

        // Serve Web Admin SPA
        if request.method == "GET" && (request.path == "/" || request.path == "/index.html") {
            return serveIndexHTML()
        }

        // Optional Token Auth Guard for remote Cloudflare Tunnel / Cloudflare Pages usage
        if !authToken.isEmpty && request.path.hasPrefix("/api/") && request.path != "/api/health" {
            let provided = request.headers["x-flutterpulse-token"] ?? request.query["token"] ?? ""
            if provided != authToken {
                return jsonResponse(["error": "Unauthorized: invalid or missing X-FlutterPulse-Token"], status: "401 Unauthorized")
            }
        }

        switch (request.method, request.path) {
        case ("GET", "/api/health"):
            return jsonResponse(["ok": true, "app": "FlutterPulse", "port": Int(port), "authRequired": !authToken.isEmpty])

        case ("GET", "/api/overview"):
            return handleOverview()

        case ("GET", "/api/pm"):
            return handlePMState(projectQuery: request.query["project"])

        case ("POST", "/api/project/select"):
            return handleSelectProject(body: request.body)

        case ("POST", "/api/optimize"):
            return handleOptimize(body: request.body)

        case ("POST", "/api/emulator/launch"):
            return handleLaunchEmulator(body: request.body)

        case ("POST", "/api/project/command"):
            return handleProjectCommand(body: request.body)

        case ("GET", "/api/project/output"):
            return jsonResponse([
                "isRunning": optimizer?.isRunningProjectCmd ?? false,
                "output": optimizer?.projectOutput ?? ""
            ])

        // Tasks
        case ("POST", "/api/pm/tasks"):
            return handleAddTask(body: request.body)
        case ("PATCH", "/api/pm/tasks"):
            return handleUpdateTask(body: request.body)
        case ("DELETE", "/api/pm/tasks"):
            return handleDeleteByID(idStr: request.query["id"]) { pmStore?.deleteTask($0) }

        // Daily Logs
        case ("POST", "/api/pm/logs"):
            return handleAddLog(body: request.body)
        case ("DELETE", "/api/pm/logs"):
            return handleDeleteByID(idStr: request.query["id"]) { pmStore?.deleteDailyLog($0) }

        // R&D Hub
        case ("POST", "/api/pm/rnd"):
            return handleAddRnD(body: request.body)
        case ("PATCH", "/api/pm/rnd"):
            return handleUpdateRnDStatus(body: request.body)
        case ("POST", "/api/pm/rnd/convert"):
            return handleConvertRnD(body: request.body)
        case ("DELETE", "/api/pm/rnd"):
            return handleDeleteByID(idStr: request.query["id"]) { pmStore?.deleteRnDEntry($0) }

        // Meetings
        case ("POST", "/api/pm/meetings"):
            return handleAddMeeting(body: request.body)
        case ("POST", "/api/pm/meetings/convert-action"):
            return handleConvertActionItem(body: request.body)
        case ("DELETE", "/api/pm/meetings"):
            return handleDeleteByID(idStr: request.query["id"]) { pmStore?.deleteMeetingNote($0) }

        // Links & Assets
        case ("POST", "/api/pm/links"):
            return handleAddLink(body: request.body)
        case ("DELETE", "/api/pm/links"):
            return handleDeleteByID(idStr: request.query["id"]) { pmStore?.deleteResourceLink($0) }

        case ("POST", "/api/pm/assets"):
            return handleAddAsset(body: request.body)
        case ("DELETE", "/api/pm/assets"):
            return handleDeleteByID(idStr: request.query["id"]) { pmStore?.deleteAssetLink($0) }

        // Git & Secrets
        case ("POST", "/api/pm/git/fetch"):
            return handleGitFetch(body: request.body)
        case ("POST", "/api/pm/secrets/rescan"):
            return handleSecretsRescan(body: request.body)
        case ("POST", "/api/pm/secrets/gitignore"):
            return handleSecretsGitIgnore(body: request.body)
        case ("POST", "/api/pm/pubspec/bump"):
            return handlePubspecBump(body: request.body)

        // Cloud Hosting & Backup
        case ("POST", "/api/pm/cloud/config"):
            return handleCloudConfig(body: request.body)
        case ("POST", "/api/pm/cloud/test"):
            pmStore?.testCloudConnection()
            return jsonResponse(["ok": true, "message": "Testing cloud connection..."])
        case ("POST", "/api/pm/cloud/vault"):
            pmStore?.ensureGitHubPrivateVault()
            return jsonResponse(["ok": true, "message": "Verifying / creating private GitHub vault..."])
        case ("POST", "/api/pm/cloud/backup"):
            return handleCloudBackup(body: request.body)
        case ("POST", "/api/pm/cloud/restore"):
            return handleCloudRestore(body: request.body)

        // Portable Portfolio & Cross-Device Sync
        case ("GET", "/api/portfolio"):
            return handlePortfolioState()
        case ("POST", "/api/portfolio/register"):
            return handlePortfolioRegister(body: request.body)
        case ("PATCH", "/api/portfolio/project"):
            return handlePortfolioUpdate(body: request.body)
        case ("DELETE", "/api/portfolio/project"):
            return handleDeleteByID(idStr: request.query["id"]) { pmStore?.deleteManagedProject($0) }
        case ("POST", "/api/portfolio/clone"):
            return handlePortfolioClone(body: request.body)
        case ("POST", "/api/portfolio/clone-all"):
            return handlePortfolioCloneAll(body: request.body)
        case ("POST", "/api/portfolio/relink"):
            return handlePortfolioRelink(body: request.body)
        case ("POST", "/api/portfolio/clone-root"):
            return handlePortfolioCloneRoot(body: request.body)
        case ("POST", "/api/portfolio/sync"):
            return handlePortfolioSync(body: request.body)
        case ("POST", "/api/portfolio/pull"):
            return handlePortfolioPull(body: request.body)

        default:
            return jsonResponse(["error": "Not found: \(request.method) \(request.path)"], status: "404 Not Found")
        }
    }

    // MARK: - Static HTML Loader

    private func serveIndexHTML() -> HTTPResponse {
        let candidates: [URL?] = [
            Bundle.main.resourceURL?.appendingPathComponent("WebAdmin/index.html"),
            URL(fileURLWithPath: "/Users/ismail/.gemini/antigravity/scratch/FlutterPulse/Resources/WebAdmin/index.html")
        ]
        for url in candidates.compactMap({ $0 }) {
            if let data = try? Data(contentsOf: url) {
                return HTTPResponse(status: "200 OK", contentType: "text/html; charset=utf-8", body: data)
            }
        }
        return HTTPResponse(
            status: "404 Not Found",
            contentType: "text/plain; charset=utf-8",
            body: Data("FlutterPulse WebAdmin UI (WebAdmin/index.html) not found in bundle.".utf8)
        )
    }

    // MARK: - API Handlers

    private func activeProjectPath(override: String? = nil) -> String {
        if let override, !override.isEmpty { return override }
        let saved = UserDefaults.standard.string(forKey: "selectedProjectPath") ?? ""
        if !saved.isEmpty { return saved }
        return monitor?.discoveredProjects.first?.path ?? ""
    }

    private func handleOverview() -> HTTPResponse {
        guard let monitor, let optimizer else {
            return jsonResponse(["error": "Monitor unavailable"], status: "503 Service Unavailable")
        }
        let m = monitor.memory
        let c = monitor.cpu
        let d = monitor.disk
        let f = monitor.flutterStatus
        let iso = ISO8601DateFormatter()

        let devices: [[String: Any]] = f.availableDevices.map { dev in
            [
                "id": dev.id,
                "name": dev.name,
                "runtime": dev.runtime,
                "isBooted": dev.isBooted,
                "platform": dev.platform.rawValue
            ]
        }

        let procs: [[String: Any]] = monitor.processes.prefix(35).map { p in
            [
                "pid": Int(p.id),
                "name": p.name,
                "rssMB": round(p.rssMB * 10) / 10,
                "cpuPercent": round(p.cpuPercent * 10) / 10,
                "isFlutterRelated": p.isFlutterRelated,
                "isZombieCandidate": p.isZombieCandidate
            ]
        }

        let projects: [[String: Any]] = monitor.discoveredProjects.map { p in
            [
                "name": p.name,
                "path": p.path,
                "buildMB": round(p.buildMB * 10) / 10,
                "dartToolMB": round(p.dartToolMB * 10) / 10,
                "podsMB": round(p.podsMB * 10) / 10,
                "androidGradleMB": round(p.androidGradleMB * 10) / 10,
                "totalArtifactsMB": round(p.totalArtifactsMB * 10) / 10
            ]
        }

        let logs: [[String: Any]] = optimizer.logs.prefix(12).map { l in
            [
                "title": l.title,
                "detail": l.detail,
                "succeeded": l.succeeded,
                "timestamp": iso.string(from: l.timestamp)
            ]
        }

        let payload: [String: Any] = [
            "updatedAt": iso.string(from: monitor.lastUpdated),
            "selectedProjectPath": activeProjectPath(),
            "memory": [
                "usedGB": m.usedGB,
                "totalGB": m.totalGB,
                "freeGB": m.freeGB,
                "activeGB": m.activeGB,
                "wiredGB": m.wiredGB,
                "compressedGB": m.compressedGB,
                "cachedGB": m.cachedGB,
                "swapUsedGB": m.swapUsedGB,
                "usedFraction": m.usedFraction,
                "pressure": m.pressure.label
            ],
            "cpu": [
                "totalPercent": c.totalPercent,
                "userPercent": c.userPercent,
                "systemPercent": c.systemPercent,
                "idlePercent": c.idlePercent
            ],
            "disk": [
                "freeGB": d.freeGB,
                "totalGB": d.totalGB
            ],
            "thermal": monitor.thermal.label,
            "ramHistory": monitor.ramHistory,
            "cpuHistory": monitor.cpuHistory,
            "flutter": [
                "flutterVersion": f.flutterVersion,
                "dartVersion": f.dartVersion,
                "bootedSimulators": f.bootedSimulators,
                "bootedAndroidEmulators": f.bootedAndroidEmulators,
                "gradleDaemonCount": f.gradleDaemonCount,
                "gradleDaemonMB": f.gradleDaemonMB,
                "xcodeInstalled": f.xcodeInstalled,
                "androidEnabled": f.androidEnabled,
                "arm64OnlyEnabled": f.arm64OnlyEnabled,
                "gradleOptimized": f.gradleOptimized,
                "derivedDataMB": f.derivedDataMB,
                "gradleCacheMB": f.gradleCacheMB,
                "brewCacheMB": f.brewCacheMB,
                "availableDevices": devices
            ],
            "processes": procs,
            "zombieCount": monitor.zombieCandidates.count,
            "projects": projects,
            "optimizerBusy": optimizer.isBusy,
            "optimizerLogs": logs
        ]
        return jsonResponse(payload)
    }

    private func handlePMState(projectQuery: String?) -> HTTPResponse {
        guard let pmStore else {
            return jsonResponse(["error": "PM store unavailable"], status: "503 Service Unavailable")
        }
        let projPath = activeProjectPath(override: projectQuery)
        let iso = ISO8601DateFormatter()

        // Ensure git/secrets are populated if this is the active project and not scanned yet
        if !projPath.isEmpty && !pmStore.gitStatus.isGitRepo && pmStore.localAssetFolders.isEmpty {
            pmStore.refreshProjectContext(for: projPath)
            pmStore.scanSecrets(for: projPath)
        }

        // Collect all known project paths from discovered projects + stored PM items
        var projectSet = Set<String>()
        for p in monitor?.discoveredProjects ?? [] { projectSet.insert(p.path) }
        for t in pmStore.data.tasks { projectSet.insert(t.projectPath) }
        for l in pmStore.data.dailyLogs { projectSet.insert(l.projectPath) }
        for r in pmStore.data.rndEntries { projectSet.insert(r.projectPath) }
        for m in pmStore.data.meetingNotes { projectSet.insert(m.projectPath) }
        if !projPath.isEmpty { projectSet.insert(projPath) }

        let knownProjects: [[String: String]] = projectSet.sorted().map { path in
            ["path": path, "name": URL(fileURLWithPath: path).lastPathComponent]
        }

        let tasks: [[String: Any]] = pmStore.tasks(for: projPath).map { t in
            [
                "id": t.id.uuidString,
                "title": t.title,
                "notes": t.notes,
                "status": t.status.rawValue,
                "priority": t.priority.rawValue,
                "category": t.category,
                "startDate": iso.string(from: t.startDate),
                "dueDate": iso.string(from: t.dueDate),
                "isOverdue": t.isOverdue
            ]
        }

        let logs: [[String: Any]] = pmStore.logs(for: projPath).map { l in
            [
                "id": l.id.uuidString,
                "date": iso.string(from: l.date),
                "summary": l.summary,
                "blockers": l.blockers,
                "nextSteps": l.nextSteps,
                "hoursWorked": l.hoursWorked,
                "tag": l.tag
            ]
        }

        let rnd: [[String: Any]] = pmStore.rndEntries(for: projPath).map { r in
            [
                "id": r.id.uuidString,
                "title": r.title,
                "topic": r.topic,
                "status": r.status.rawValue,
                "hypothesis": r.hypothesis,
                "findings": r.findings,
                "decision": r.decision,
                "referenceLinks": r.referenceLinks,
                "updatedAt": iso.string(from: r.updatedAt)
            ]
        }

        let meetings: [[String: Any]] = pmStore.meetings(for: projPath).map { m in
            [
                "id": m.id.uuidString,
                "title": m.title,
                "meetingType": m.meetingType.rawValue,
                "date": iso.string(from: m.date),
                "attendees": m.attendees,
                "notes": m.notes,
                "decisions": m.decisions,
                "actionItems": m.actionItems.map { item in
                    [
                        "id": item.id.uuidString,
                        "title": item.title,
                        "owner": item.owner,
                        "convertedToTask": item.convertedToTask
                    ]
                }
            ]
        }

        let links: [[String: Any]] = pmStore.links(for: projPath).map { l in
            [
                "id": l.id.uuidString,
                "title": l.title,
                "urlOrPath": l.urlOrPath,
                "category": l.category.rawValue,
                "notes": l.notes,
                "isLocalPath": l.isLocalPath
            ]
        }

        let assets: [[String: Any]] = pmStore.assets(for: projPath).map { a in
            [
                "id": a.id.uuidString,
                "title": a.title,
                "location": a.location,
                "kind": a.kind.rawValue,
                "notes": a.notes
            ]
        }

        let localAssets: [[String: Any]] = pmStore.localAssetFolders.map { f in
            [
                "relativePath": f.relativePath,
                "absolutePath": f.absolutePath,
                "fileCount": f.fileCount,
                "sizeBytes": f.sizeBytes
            ]
        }

        let secrets: [[String: Any]] = pmStore.scannedSecrets.map { s in
            [
                "relativePath": s.relativePath,
                "absolutePath": s.absolutePath,
                "sizeBytes": s.sizeBytes,
                "isGitIgnored": s.isGitIgnored,
                "isCustomAdded": s.isCustomAdded
            ]
        }

        let localBackups: [[String: Any]] = pmStore.data.backupRecords
            .filter { $0.projectPath == projPath }
            .map { b in
                [
                    "projectName": b.projectName,
                    "snapshotPath": b.snapshotPath,
                    "fileCount": b.fileCount,
                    "totalBytes": b.totalBytes,
                    "encrypted": b.encrypted,
                    "createdAt": iso.string(from: b.createdAt)
                ]
            }

        let cfg = pmStore.data.cloudConfig
        let cloudBackups: [[String: Any]] = pmStore.data.cloudBackupRecords.prefix(15).map { r in
            [
                "provider": r.provider.rawValue,
                "projectName": r.projectName,
                "remoteKey": r.remoteKey,
                "bucketOrRepo": r.bucketOrRepo,
                "fileCount": r.fileCount,
                "totalBytes": r.totalBytes,
                "encrypted": r.encrypted,
                "createdAt": iso.string(from: r.createdAt)
            ]
        }

        let remoteBackups: [[String: Any]] = pmStore.remoteCloudBackups.map { obj in
            [
                "key": obj.key,
                "sizeBytes": obj.sizeBytes,
                "lastModified": obj.lastModified,
                "provider": obj.provider.rawValue,
                "bucketOrRepo": obj.bucketOrRepo
            ]
        }

        let git = pmStore.gitStatus
        let payload: [String: Any] = [
            "activeProjectPath": projPath,
            "activeProjectName": projPath.isEmpty ? "No Project Selected" : URL(fileURLWithPath: projPath).lastPathComponent,
            "projects": knownProjects,
            "git": [
                "isGitRepo": git.isGitRepo,
                "remoteURL": git.remoteURL,
                "browserURL": git.browserURL,
                "currentBranch": git.currentBranch,
                "dirtyCount": git.dirtyCount,
                "lastCommitSummary": git.lastCommitSummary,
                "aheadBehind": git.aheadBehind
            ],
            "pubspec": [
                "exists": pmStore.pubspec.exists,
                "packageName": pmStore.pubspec.packageName,
                "version": pmStore.pubspec.version,
                "sdkConstraint": pmStore.pubspec.sdkConstraint,
                "dependencyCount": pmStore.pubspec.dependencyCount,
                "devDependencyCount": pmStore.pubspec.devDependencyCount,
                "usesBuildRunner": pmStore.pubspec.usesBuildRunner
            ],
            "dailyDriver": [
                "loggedToday": pmStore.hasLoggedToday(for: projPath),
                "needsPortfolioSyncReminder": pmStore.needsPortfolioSyncReminder
            ],
            "tasks": tasks,
            "dailyLogs": logs,
            "rndEntries": rnd,
            "meetingNotes": meetings,
            "resourceLinks": links,
            "assetLinks": assets,
            "localAssetFolders": localAssets,
            "scannedSecrets": secrets,
            "missingGitIgnoreRules": pmStore.missingGitIgnoreRules,
            "backupDrivePath": pmStore.data.backupDrivePath,
            "localBackups": localBackups,
            "cloud": [
                "provider": cfg.provider.rawValue,
                "accountID": cfg.accountID,
                "customEndpoint": cfg.customEndpoint,
                "bucketName": cfg.bucketName,
                "region": cfg.region,
                "keyPrefix": cfg.keyPrefix,
                "githubRepo": cfg.githubRepo,
                "githubBranch": cfg.githubBranch,
                "includeWorkspaceData": cfg.includeWorkspaceData,
                "includeProjectSecrets": cfg.includeProjectSecrets,
                "hasCredentials": !pmStore.cloudCredentials.accessKeyID.isEmpty && !pmStore.cloudCredentials.secretAccessKey.isEmpty,
                "detectedGitHubUser": pmStore.detectedGitHubUser,
                "statusMessage": pmStore.cloudStatusMessage,
                "isBusy": pmStore.cloudIsBusy,
                "records": cloudBackups,
                "remoteObjects": remoteBackups
            ],
            "statusMessage": pmStore.statusMessage
        ]
        return jsonResponse(payload)
    }

    private func handleSelectProject(body: Data) -> HTTPResponse {
        guard let obj = decodeJSON(body), let path = obj["path"] as? String, !path.isEmpty else {
            return jsonResponse(["error": "Missing project path"], status: "400 Bad Request")
        }
        UserDefaults.standard.set(path, forKey: "selectedProjectPath")
        monitor?.refreshEnvironment(customProjectPath: path)
        pmStore?.registerOrTouchProject(path: path)
        pmStore?.scanSecrets(for: path)
        pmStore?.refreshProjectContext(for: path)
        return jsonResponse(["ok": true, "selectedProjectPath": path])
    }

    private func handleOptimize(body: Data) -> HTTPResponse {
        guard let monitor, let optimizer,
              let obj = decodeJSON(body),
              let action = obj["action"] as? String else {
            return jsonResponse(["error": "Missing action"], status: "400 Bad Request")
        }
        switch action {
        case "smart": optimizer.smartOptimizeRAM(monitor: monitor)
        case "start_session":
            if let pmStore {
                optimizer.startFlutterSession(projectPath: activeProjectPath(), monitor: monitor, pmStore: pmStore)
            }
        case "end_of_day": optimizer.endOfDayWrapUp(monitor: monitor)
        case "simulators": optimizer.shutdownSimulators(monitor: monitor)
        case "android_gradle": optimizer.stopAndroidAndGradle(monitor: monitor)
        case "all_emulators": optimizer.shutdownAllEmulators(monitor: monitor)
        case "dart": optimizer.restartDartAnalyzer(monitor: monitor)
        case "xcode": optimizer.quitXcodeGUI(monitor: monitor)
        case "gradle_cap": optimizer.applyGradleMemoryCap(monitor: monitor)
        case "derived_data": optimizer.cleanDerivedData(monitor: monitor)
        case "gradle_cache": optimizer.cleanGradleCaches(monitor: monitor)
        case "flutter_doctor": optimizer.runFlutterDoctor(monitor: monitor)
        default:
            return jsonResponse(["error": "Unknown optimize action: \(action)"], status: "400 Bad Request")
        }
        return jsonResponse(["ok": true, "action": action])
    }

    private func handleLaunchEmulator(body: Data) -> HTTPResponse {
        guard let monitor, let optimizer,
              let obj = decodeJSON(body),
              let id = obj["id"] as? String,
              let dev = monitor.flutterStatus.availableDevices.first(where: { $0.id == id }) else {
            return jsonResponse(["error": "Device not found"], status: "404 Not Found")
        }
        let guardOn = UserDefaults.standard.object(forKey: "singleEmulatorGuard") as? Bool ?? true
        optimizer.launchDevice(dev, singleEmulatorGuard: guardOn, monitor: monitor)
        return jsonResponse(["ok": true, "device": dev.name])
    }

    private func handleProjectCommand(body: Data) -> HTTPResponse {
        guard let monitor, let optimizer,
              let obj = decodeJSON(body),
              let cmdRaw = obj["command"] as? String,
              let cmd = ProjectCommand(rawValue: cmdRaw) else {
            return jsonResponse(["error": "Invalid project command"], status: "400 Bad Request")
        }
        let path = (obj["path"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? activeProjectPath()
        guard !path.isEmpty else {
            return jsonResponse(["error": "No project selected"], status: "400 Bad Request")
        }
        optimizer.runProjectCommand(projectPath: path, command: cmd, monitor: monitor)
        return jsonResponse(["ok": true, "command": cmd.rawValue])
    }

    // MARK: - PM CRUD Handlers

    private func handleAddTask(body: Data) -> HTTPResponse {
        guard let pmStore, let obj = decodeJSON(body),
              let title = (obj["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else {
            return jsonResponse(["error": "Task title is required"], status: "400 Bad Request")
        }
        let proj = (obj["projectPath"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? activeProjectPath()
        let status = PMTaskStatus(rawValue: obj["status"] as? String ?? "") ?? .pending
        let priority = PMTaskPriority(rawValue: obj["priority"] as? String ?? "") ?? .medium
        let category = (obj["category"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Feature"
        let notes = obj["notes"] as? String ?? ""
        let start = parseShortDate(obj["startDate"] as? String) ?? Date()
        let due = parseShortDate(obj["dueDate"] as? String) ?? Calendar.current.date(byAdding: .day, value: 3, to: start) ?? start

        let task = PMTask(
            projectPath: proj,
            title: title,
            notes: notes,
            status: status,
            priority: priority,
            category: category,
            startDate: start,
            dueDate: max(start, due)
        )
        pmStore.addTask(task)
        return jsonResponse(["ok": true, "id": task.id.uuidString], status: "201 Created")
    }

    private func handleUpdateTask(body: Data) -> HTTPResponse {
        guard let pmStore, let obj = decodeJSON(body),
              let idStr = obj["id"] as? String, let id = UUID(uuidString: idStr),
              let statusStr = obj["status"] as? String, let status = PMTaskStatus(rawValue: statusStr) else {
            return jsonResponse(["error": "Invalid task id or status"], status: "400 Bad Request")
        }
        pmStore.updateTaskStatus(id, status: status)
        return jsonResponse(["ok": true])
    }

    private func handleAddLog(body: Data) -> HTTPResponse {
        guard let pmStore, let obj = decodeJSON(body),
              let summary = (obj["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !summary.isEmpty else {
            return jsonResponse(["error": "Summary is required"], status: "400 Bad Request")
        }
        let proj = (obj["projectPath"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? activeProjectPath()
        let entry = DailyLogEntry(
            projectPath: proj,
            date: parseShortDate(obj["date"] as? String) ?? Date(),
            summary: summary,
            blockers: obj["blockers"] as? String ?? "",
            nextSteps: obj["nextSteps"] as? String ?? "",
            hoursWorked: (obj["hoursWorked"] as? Double) ?? Double(obj["hoursWorked"] as? Int ?? 2),
            tag: (obj["tag"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Development"
        )
        pmStore.addDailyLog(entry)
        return jsonResponse(["ok": true, "id": entry.id.uuidString], status: "201 Created")
    }

    private func handleAddRnD(body: Data) -> HTTPResponse {
        guard let pmStore, let obj = decodeJSON(body),
              let title = (obj["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else {
            return jsonResponse(["error": "R&D title is required"], status: "400 Bad Request")
        }
        let proj = (obj["projectPath"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? activeProjectPath()
        let refs = (obj["referenceLinks"] as? [String]) ?? []
        let entry = RnDEntry(
            projectPath: proj,
            title: title,
            topic: (obj["topic"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Architecture",
            status: RnDStatus(rawValue: obj["status"] as? String ?? "") ?? .exploring,
            hypothesis: obj["hypothesis"] as? String ?? "",
            findings: obj["findings"] as? String ?? "",
            decision: obj["decision"] as? String ?? "",
            referenceLinks: refs.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        )
        pmStore.addRnDEntry(entry)
        return jsonResponse(["ok": true, "id": entry.id.uuidString], status: "201 Created")
    }

    private func handleUpdateRnDStatus(body: Data) -> HTTPResponse {
        guard let pmStore, let obj = decodeJSON(body),
              let idStr = obj["id"] as? String, let id = UUID(uuidString: idStr),
              let statusStr = obj["status"] as? String, let status = RnDStatus(rawValue: statusStr) else {
            return jsonResponse(["error": "Invalid R&D id or status"], status: "400 Bad Request")
        }
        pmStore.updateRnDStatus(id, status: status)
        return jsonResponse(["ok": true])
    }

    private func handleConvertRnD(body: Data) -> HTTPResponse {
        guard let pmStore, let obj = decodeJSON(body),
              let idStr = obj["id"] as? String, let id = UUID(uuidString: idStr),
              let entry = pmStore.data.rndEntries.first(where: { $0.id == id }) else {
            return jsonResponse(["error": "R&D entry not found"], status: "404 Not Found")
        }
        pmStore.convertRnDToTask(entry)
        return jsonResponse(["ok": true])
    }

    private func handleAddMeeting(body: Data) -> HTTPResponse {
        guard let pmStore, let obj = decodeJSON(body),
              let title = (obj["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else {
            return jsonResponse(["error": "Meeting title is required"], status: "400 Bad Request")
        }
        let proj = (obj["projectPath"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? activeProjectPath()
        let rawItems = (obj["actionItems"] as? [[String: Any]]) ?? []
        let items: [MeetingActionItem] = rawItems.compactMap { dict in
            guard let t = (dict["title"] as? String)?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
            return MeetingActionItem(title: t, owner: dict["owner"] as? String ?? "")
        }
        let note = MeetingNote(
            projectPath: proj,
            title: title,
            meetingType: MeetingType(rawValue: obj["meetingType"] as? String ?? "") ?? .standup,
            date: parseShortDate(obj["date"] as? String) ?? Date(),
            attendees: obj["attendees"] as? String ?? "",
            notes: obj["notes"] as? String ?? "",
            decisions: obj["decisions"] as? String ?? "",
            actionItems: items
        )
        pmStore.addMeetingNote(note)
        return jsonResponse(["ok": true, "id": note.id.uuidString], status: "201 Created")
    }

    private func handleConvertActionItem(body: Data) -> HTTPResponse {
        guard let pmStore, let obj = decodeJSON(body),
              let mID = (obj["meetingID"] as? String).flatMap(UUID.init),
              let iID = (obj["itemID"] as? String).flatMap(UUID.init) else {
            return jsonResponse(["error": "Invalid meetingID or itemID"], status: "400 Bad Request")
        }
        pmStore.convertActionItemToTask(meetingID: mID, itemID: iID)
        return jsonResponse(["ok": true])
    }

    private func handleAddLink(body: Data) -> HTTPResponse {
        guard let pmStore, let obj = decodeJSON(body),
              let title = (obj["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let urlOrPath = (obj["urlOrPath"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty, !urlOrPath.isEmpty else {
            return jsonResponse(["error": "Title and URL/path are required"], status: "400 Bad Request")
        }
        let proj = (obj["projectPath"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? activeProjectPath()
        let item = ProjectLinkItem(
            projectPath: proj,
            title: title,
            urlOrPath: urlOrPath,
            category: ProjectLinkCategory(rawValue: obj["category"] as? String ?? "") ?? .reference,
            notes: obj["notes"] as? String ?? "",
            isLocalPath: obj["isLocalPath"] as? Bool ?? urlOrPath.hasPrefix("/")
        )
        pmStore.addResourceLink(item)
        return jsonResponse(["ok": true, "id": item.id.uuidString], status: "201 Created")
    }

    private func handleAddAsset(body: Data) -> HTTPResponse {
        guard let pmStore, let obj = decodeJSON(body),
              let title = (obj["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let location = (obj["location"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty, !location.isEmpty else {
            return jsonResponse(["error": "Title and location are required"], status: "400 Bad Request")
        }
        let proj = (obj["projectPath"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? activeProjectPath()
        let item = ProjectAssetLink(
            projectPath: proj,
            title: title,
            location: location,
            kind: AssetSourceKind(rawValue: obj["kind"] as? String ?? "") ?? .figma,
            notes: obj["notes"] as? String ?? ""
        )
        pmStore.addAssetLink(item)
        return jsonResponse(["ok": true, "id": item.id.uuidString], status: "201 Created")
    }

    private func handleGitFetch(body: Data) -> HTTPResponse {
        let obj = decodeJSON(body)
        let proj = (obj?["projectPath"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? activeProjectPath()
        pmStore?.gitFetch(for: proj)
        return jsonResponse(["ok": true])
    }

    private func handleSecretsRescan(body: Data) -> HTTPResponse {
        let obj = decodeJSON(body)
        let proj = (obj?["projectPath"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? activeProjectPath()
        pmStore?.scanSecrets(for: proj)
        pmStore?.refreshProjectContext(for: proj)
        return jsonResponse(["ok": true])
    }

    private func handleSecretsGitIgnore(body: Data) -> HTTPResponse {
        let obj = decodeJSON(body)
        let proj = (obj?["projectPath"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? activeProjectPath()
        pmStore?.addMissingGitIgnoreRules(for: proj)
        return jsonResponse(["ok": true])
    }

    private func handlePubspecBump(body: Data) -> HTTPResponse {
        let obj = decodeJSON(body)
        let proj = (obj?["projectPath"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? activeProjectPath()
        let mode = obj?["mode"] as? String ?? "build"
        pmStore?.bumpPubspecVersion(for: proj, mode: mode)
        return jsonResponse(["ok": true])
    }

    private func handleCloudConfig(body: Data) -> HTTPResponse {
        guard let pmStore, let obj = decodeJSON(body) else {
            return jsonResponse(["error": "Invalid JSON"], status: "400 Bad Request")
        }
        var cfg = pmStore.data.cloudConfig
        if let p = obj["provider"] as? String, let prov = CloudBackupProvider(rawValue: p) { cfg.provider = prov }
        if let v = obj["accountID"] as? String { cfg.accountID = v }
        if let v = obj["customEndpoint"] as? String { cfg.customEndpoint = v }
        if let v = obj["bucketName"] as? String { cfg.bucketName = v }
        if let v = obj["region"] as? String { cfg.region = v }
        if let v = obj["keyPrefix"] as? String { cfg.keyPrefix = v }
        if let v = obj["githubRepo"] as? String { cfg.githubRepo = v }
        if let v = obj["githubBranch"] as? String { cfg.githubBranch = v }
        if let v = obj["includeWorkspaceData"] as? Bool { cfg.includeWorkspaceData = v }
        if let v = obj["includeProjectSecrets"] as? Bool { cfg.includeProjectSecrets = v }

        var creds = pmStore.cloudCredentials
        if let ak = obj["accessKeyID"] as? String, !ak.isEmpty { creds.accessKeyID = ak }
        if let sk = obj["secretAccessKey"] as? String, !sk.isEmpty { creds.secretAccessKey = sk }

        pmStore.saveCloudSettings(config: cfg, credentials: creds)
        return jsonResponse(["ok": true])
    }

    private func handleCloudBackup(body: Data) -> HTTPResponse {
        guard let pmStore, let obj = decodeJSON(body) else {
            return jsonResponse(["error": "Invalid JSON"], status: "400 Bad Request")
        }
        let proj = (obj["projectPath"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? activeProjectPath()
        let pw = obj["password"] as? String
        pmStore.backupToCloud(projectPath: proj, password: pw)
        return jsonResponse(["ok": true])
    }

    private func handleCloudRestore(body: Data) -> HTTPResponse {
        guard let pmStore, let obj = decodeJSON(body),
              let key = obj["key"] as? String,
              let provStr = obj["provider"] as? String,
              let prov = CloudBackupProvider(rawValue: provStr),
              let bucketOrRepo = obj["bucketOrRepo"] as? String else {
            return jsonResponse(["error": "Missing restore parameters"], status: "400 Bad Request")
        }
        let proj = (obj["projectPath"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? activeProjectPath()
        let pw = obj["password"] as? String
        let restoreWS = obj["restoreWorkspace"] as? Bool ?? true
        let remoteObj = RemoteCloudObject(key: key, sizeBytes: 0, lastModified: "", provider: prov, bucketOrRepo: bucketOrRepo)
        pmStore.restoreFromCloud(object: remoteObj, targetProjectPath: proj, password: pw, restoreWorkspace: restoreWS)
        return jsonResponse(["ok": true])
    }

    private func handleDeleteByID(idStr: String?, action: (UUID) -> Void) -> HTTPResponse {
        guard let idStr, let id = UUID(uuidString: idStr) else {
            return jsonResponse(["error": "Invalid UUID"], status: "400 Bad Request")
        }
        action(id)
        return jsonResponse(["ok": true])
    }

    // MARK: - Portable Portfolio & Cross-Device Sync Handlers

    private func handlePortfolioState() -> HTTPResponse {
        guard let pmStore else {
            return jsonResponse(["error": "PM store unavailable"], status: "503 Service Unavailable")
        }
        if let discovered = monitor?.discoveredProjects {
            pmStore.syncDiscoveredProjects(discovered)
        }
        let iso = ISO8601DateFormatter()
        let items: [[String: Any]] = pmStore.sortedManagedProjects.map { p in
            let tasks = pmStore.tasks(for: p.localPath)
            let doneTasks = tasks.filter { $0.status == .completed }.count
            return [
                "id": p.id.uuidString,
                "name": p.name,
                "localPath": p.localPath,
                "gitRemoteURL": p.gitRemoteURL,
                "browserURL": p.browserURL,
                "defaultBranch": p.defaultBranch,
                "state": p.state.rawValue,
                "stack": p.stack,
                "notes": p.notes,
                "isPinned": p.isPinned,
                "existsLocally": p.existsLocally,
                "lastOpenedAt": iso.string(from: p.lastOpenedAt),
                "lastSyncedSecretsCount": p.lastSyncedSecretsCount,
                "stagedSecretsCount": CloudBackupService.stagedSecretsCount(for: p.id),
                "tasksDone": doneTasks,
                "tasksTotal": tasks.count,
                "rndCount": pmStore.rndEntries(for: p.localPath).count,
                "meetingsCount": pmStore.meetings(for: p.localPath).count
            ]
        }

        return jsonResponse([
            "deviceName": Host.current().localizedName ?? "This Mac",
            "defaultCloneDirectory": pmStore.resolvedDefaultCloneDirectory,
            "lastPortfolioSyncAt": pmStore.data.lastPortfolioSyncAt.map { iso.string(from: $0) } ?? "",
            "lastSyncedDeviceName": pmStore.data.lastSyncedDeviceName,
            "cloudProvider": pmStore.data.cloudConfig.provider.rawValue,
            "isBusy": pmStore.portfolioIsBusy,
            "statusMessage": pmStore.portfolioStatusMessage,
            "projects": items
        ])
    }

    private func handlePortfolioRegister(body: Data) -> HTTPResponse {
        guard let pmStore, let obj = decodeJSON(body) else {
            return jsonResponse(["error": "Invalid JSON"], status: "400 Bad Request")
        }
        let name = obj["name"] as? String ?? ""
        let remote = obj["gitRemoteURL"] as? String ?? ""
        let localPath = obj["localPath"] as? String ?? ""
        guard !name.isEmpty || !remote.isEmpty || !localPath.isEmpty else {
            return jsonResponse(["error": "Provide a project name, Git URL, or local path"], status: "400 Bad Request")
        }
        pmStore.addRemoteProject(
            name: name,
            gitRemoteURL: remote,
            localPath: localPath,
            state: ManagedProjectState(rawValue: obj["state"] as? String ?? "") ?? .active,
            stack: obj["stack"] as? String ?? "Flutter",
            notes: obj["notes"] as? String ?? ""
        )
        return jsonResponse(["ok": true], status: "201 Created")
    }

    private func handlePortfolioUpdate(body: Data) -> HTTPResponse {
        guard let pmStore, let obj = decodeJSON(body),
              let id = (obj["id"] as? String).flatMap(UUID.init) else {
            return jsonResponse(["error": "Invalid project ID"], status: "400 Bad Request")
        }
        if let stStr = obj["state"] as? String, let st = ManagedProjectState(rawValue: stStr) {
            pmStore.updateProjectState(id, state: st)
        }
        if (obj["togglePin"] as? Bool) == true {
            pmStore.togglePinProject(id)
        }
        pmStore.updateProjectMetadata(
            id,
            gitRemoteURL: obj["gitRemoteURL"] as? String,
            stack: obj["stack"] as? String,
            notes: obj["notes"] as? String
        )
        return jsonResponse(["ok": true])
    }

    private func handlePortfolioClone(body: Data) -> HTTPResponse {
        guard let pmStore, let obj = decodeJSON(body),
              let id = (obj["id"] as? String).flatMap(UUID.init) else {
            return jsonResponse(["error": "Invalid project ID"], status: "400 Bad Request")
        }
        pmStore.cloneAndHydrateProject(id, cloneRoot: obj["cloneRoot"] as? String)
        return jsonResponse(["ok": true])
    }

    private func handlePortfolioCloneAll(body: Data) -> HTTPResponse {
        let obj = decodeJSON(body)
        pmStore?.cloneAllMissingActiveProjects(cloneRoot: obj?["cloneRoot"] as? String)
        return jsonResponse(["ok": true])
    }

    private func handlePortfolioRelink(body: Data) -> HTTPResponse {
        guard let pmStore, let obj = decodeJSON(body),
              let id = (obj["id"] as? String).flatMap(UUID.init),
              let newPath = obj["newPath"] as? String, !newPath.isEmpty else {
            return jsonResponse(["error": "id and newPath required"], status: "400 Bad Request")
        }
        pmStore.relinkProject(id, newPath: newPath)
        return jsonResponse(["ok": true])
    }

    private func handlePortfolioCloneRoot(body: Data) -> HTTPResponse {
        guard let pmStore, let obj = decodeJSON(body), let path = obj["path"] as? String, !path.isEmpty else {
            return jsonResponse(["error": "path required"], status: "400 Bad Request")
        }
        pmStore.setDefaultCloneDirectory(path)
        return jsonResponse(["ok": true])
    }

    private func handlePortfolioSync(body: Data) -> HTTPResponse {
        let obj = decodeJSON(body)
        pmStore?.syncPortfolioToCloud(password: obj?["password"] as? String)
        return jsonResponse(["ok": true])
    }

    private func handlePortfolioPull(body: Data) -> HTTPResponse {
        let obj = decodeJSON(body)
        pmStore?.pullPortfolioFromCloud(password: obj?["password"] as? String, remoteKey: obj?["remoteKey"] as? String)
        return jsonResponse(["ok": true])
    }

    // MARK: - Helpers

    private func decodeJSON(_ data: Data) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private func parseShortDate(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        if let d = df.date(from: raw) { return d }
        return ISO8601DateFormatter().date(from: raw)
    }

    private func jsonResponse(_ obj: Any, status: String = "200 OK") -> HTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data("{}".utf8)
        return HTTPResponse(status: status, contentType: "application/json; charset=utf-8", body: data)
    }
}
