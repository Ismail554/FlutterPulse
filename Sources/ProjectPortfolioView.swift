import AppKit
import SwiftUI

enum PortfolioFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case active = "Active"
    case recent = "Recent"
    case onHold = "On Hold"
    case archived = "Archived"
    case missing = "Missing Locally"

    var id: String { rawValue }
}

struct ProjectPortfolioView: View {
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var pmStore: ProjectManagementStore
    @Binding var selectedProjectPath: String
    @Binding var subTab: PMSubTab

    @State private var searchText = ""
    @State private var filter: PortfolioFilter = .all
    @State private var syncPassword = ""
    @State private var showRegisterForm = false

    @State private var newName = ""
    @State private var newRemoteURL = ""
    @State private var newLocalPath = ""
    @State private var newState: ManagedProjectState = .active
    @State private var newStack = "Flutter"
    @State private var newNotes = ""

    private var filteredProjects: [ManagedProject] {
        pmStore.sortedManagedProjects.filter { p in
            let matchesFilter: Bool
            switch filter {
            case .all: matchesFilter = true
            case .active: matchesFilter = p.state == .active
            case .recent: matchesFilter = p.state == .recent
            case .onHold: matchesFilter = p.state == .onHold
            case .archived: matchesFilter = p.state == .archived
            case .missing: matchesFilter = !p.existsLocally
            }
            let matchesSearch = searchText.isEmpty
                || p.name.localizedCaseInsensitiveContains(searchText)
                || p.stack.localizedCaseInsensitiveContains(searchText)
                || p.gitRemoteURL.localizedCaseInsensitiveContains(searchText)
                || p.notes.localizedCaseInsensitiveContains(searchText)
            return matchesFilter && matchesSearch
        }
    }

    private var missingActiveCount: Int {
        pmStore.data.managedProjects.filter {
            ($0.state == .active || $0.isPinned) && !$0.existsLocally && !$0.gitRemoteURL.isEmpty
        }.count
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                crossDeviceSyncCard
                portfolioToolbar
                if showRegisterForm {
                    registerProjectCard
                }
                projectListSection
            }
            .padding(18)
        }
        .onAppear {
            pmStore.syncDiscoveredProjects(monitor.discoveredProjects)
        }
    }

    // MARK: - Cross-Device Sync & New Mac Bootstrap Card

    private var crossDeviceSyncCard: some View {
        let cfg = pmStore.data.cloudConfig
        let currentHost = Host.current().localizedName ?? "This Mac"
        let activeCount = pmStore.data.managedProjects.filter { $0.state == .active }.count
        let recentCount = pmStore.data.managedProjects.filter { $0.state == .recent }.count

        return GroupBox("Cross-Device Portfolio Sync & New Mac Bootstrap") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Image(systemName: "laptopcomputer.and.iphone")
                        .font(.title2)
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text("Portable Workspace: \(activeCount) Active · \(recentCount) Recent")
                                .font(.callout.weight(.semibold))
                            Text(cfg.provider.shortName)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.blue.opacity(0.14), in: Capsule())
                                .foregroundStyle(.blue)
                        }
                        if let syncedAt = pmStore.data.lastPortfolioSyncAt {
                            Text("Last synced \(syncedAt.formatted(date: .abbreviated, time: .shortened)) from \(pmStore.data.lastSyncedDeviceName.isEmpty ? currentHost : pmStore.data.lastSyncedDeviceName) · Current device: \(currentHost)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Sync all active/recent projects, Git URLs, tasks, R&D, meetings & encrypted secrets so any new Mac is ready in 1 click.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Cloud Settings") {
                        subTab = .secrets
                    }
                    .controlSize(.small)
                }

                Divider()

                // Default Clone Folder
                HStack(spacing: 10) {
                    Label("New-Device Clone Folder:", systemImage: "folder.badge.gearshape")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(pmStore.resolvedDefaultCloneDirectory)
                        .font(.system(.caption, design: .monospaced))
                        .lineLimit(1)
                    Spacer()
                    Button("Change Folder...") {
                        pickDirectory { path in
                            pmStore.setDefaultCloneDirectory(path)
                        }
                    }
                    .controlSize(.small)
                }

                // Password + Sync / Pull / Clone All Actions
                HStack(spacing: 10) {
                    SecureField("Portfolio AES-256 encryption password", text: $syncPassword)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 260)

                    Button {
                        pmStore.syncPortfolioToCloud(password: syncPassword.isEmpty ? nil : syncPassword)
                    } label: {
                        Label(pmStore.portfolioIsBusy ? "Working..." : "Sync All to Cloud", systemImage: "icloud.and.arrow.up.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(pmStore.portfolioIsBusy || (cfg.provider == .githubPrivate && syncPassword.isEmpty))

                    Button {
                        pmStore.pullPortfolioFromCloud(password: syncPassword.isEmpty ? nil : syncPassword)
                    } label: {
                        Label("Pull on New Mac", systemImage: "icloud.and.arrow.down.fill")
                    }
                    .disabled(pmStore.portfolioIsBusy || (cfg.provider == .githubPrivate && syncPassword.isEmpty))

                    if missingActiveCount > 0 {
                        Button {
                            pmStore.cloneAllMissingActiveProjects()
                        } label: {
                            Label("Clone All Active (\(missingActiveCount))", systemImage: "arrow.down.circle.fill")
                        }
                        .tint(.green)
                        .disabled(pmStore.portfolioIsBusy)
                    }
                }

                if !pmStore.portfolioStatusMessage.isEmpty {
                    Text(pmStore.portfolioStatusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(6)
        }
    }

    // MARK: - Filter & Register Bar

    private var portfolioToolbar: some View {
        HStack(spacing: 8) {
            TextField("Search active or recent projects...", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 230)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(PortfolioFilter.allCases) { f in
                        FilterPill(title: f.rawValue, isSelected: filter == f) {
                            filter = f
                        }
                    }
                }
            }

            Button {
                showRegisterForm.toggle()
            } label: {
                Label(showRegisterForm ? "Close" : "Add Project", systemImage: showRegisterForm ? "xmark" : "plus")
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var registerProjectCard: some View {
        GroupBox("Register Local or Remote Git Project") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    TextField("Project name (auto-filled from folder or Git URL)", text: $newName)
                        .textFieldStyle(.roundedBorder)
                    TextField("Stack (Flutter, Swift, Node)", text: $newStack)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 140)
                    Picker("State", selection: $newState) {
                        ForEach(ManagedProjectState.allCases) { st in
                            Text(st.rawValue).tag(st)
                        }
                    }
                    .frame(width: 140)
                }
                HStack(spacing: 8) {
                    TextField("Git Clone URL (https://github.com/... or git@...)", text: $newRemoteURL)
                        .textFieldStyle(.roundedBorder)
                    TextField("Local folder path (optional)", text: $newLocalPath)
                        .textFieldStyle(.roundedBorder)
                    Button("Browse...") {
                        pickDirectory { path in
                            newLocalPath = path
                            if newName.isEmpty {
                                newName = URL(fileURLWithPath: path).lastPathComponent
                            }
                        }
                    }
                    .controlSize(.small)
                }
                HStack(spacing: 8) {
                    TextField("Notes (client, purpose, deployment target)", text: $newNotes)
                        .textFieldStyle(.roundedBorder)
                    Button("Save Project") {
                        pmStore.addRemoteProject(
                            name: newName,
                            gitRemoteURL: newRemoteURL,
                            localPath: newLocalPath,
                            state: newState,
                            stack: newStack,
                            notes: newNotes
                        )
                        newName = ""
                        newRemoteURL = ""
                        newLocalPath = ""
                        newNotes = ""
                        showRegisterForm = false
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(newName.isEmpty && newRemoteURL.isEmpty && newLocalPath.isEmpty)
                }
            }
            .padding(6)
        }
    }

    // MARK: - Project Cards

    private var projectListSection: some View {
        Group {
            if filteredProjects.isEmpty {
                GroupBox {
                    VStack(spacing: 8) {
                        Image(systemName: "square.stack.3d.up")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        Text("No projects match this filter yet.")
                            .font(.callout.weight(.medium))
                        Text("Open any project folder, register a Git repo above, or pull your synced portfolio from Cloudflare R2 / GitHub Private Vault.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 460)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(20)
                }
            } else {
                ForEach(filteredProjects) { proj in
                    projectCard(proj)
                }
            }
        }
    }

    private func projectCard(_ proj: ManagedProject) -> some View {
        let tasks = pmStore.tasks(for: proj.localPath)
        let doneTasks = tasks.filter { $0.status == .completed }.count
        let rndCount = pmStore.rndEntries(for: proj.localPath).count
        let meetCount = pmStore.meetings(for: proj.localPath).count
        let stagedSec = CloudBackupService.stagedSecretsCount(for: proj.id)
        let isLocal = proj.existsLocally
        let isSelected = proj.localPath == selectedProjectPath && !proj.localPath.isEmpty

        return GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        pmStore.togglePinProject(proj.id)
                    } label: {
                        Image(systemName: proj.isPinned ? "star.fill" : "star")
                            .foregroundStyle(proj.isPinned ? .yellow : .secondary)
                    }
                    .buttonStyle(.borderless)

                    Text(proj.name)
                        .font(.headline)

                    Text(proj.stack)
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.14), in: Capsule())

                    Menu {
                        ForEach(ManagedProjectState.allCases) { st in
                            Button {
                                pmStore.updateProjectState(proj.id, state: st)
                            } label: {
                                Label(st.rawValue, systemImage: st.icon)
                            }
                        }
                    } label: {
                        Label(proj.state.rawValue, systemImage: proj.state.icon)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(proj.state.color.opacity(0.15), in: Capsule())
                            .foregroundStyle(proj.state.color)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()

                    Label(
                        isLocal ? "On This Mac" : "Clone Needed",
                        systemImage: isLocal ? "checkmark.circle.fill" : "icloud.and.arrow.down"
                    )
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background((isLocal ? Color.green : Color.orange).opacity(0.14), in: Capsule())
                    .foregroundStyle(isLocal ? .green : .orange)

                    if stagedSec > 0 {
                        Label("\(stagedSec) staged secret(s)", systemImage: "lock.shield.fill")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.purple.opacity(0.15), in: Capsule())
                            .foregroundStyle(.purple)
                    }

                    if isSelected {
                        Text("CURRENT")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.2), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                    }

                    Spacer()

                    Text("Last opened \(proj.lastOpenedAt.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if !proj.gitRemoteURL.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.caption2)
                            .foregroundStyle(.purple)
                        Text("\(proj.defaultBranch) · \(proj.gitRemoteURL)")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                if !proj.localPath.isEmpty {
                    Text(proj.localPath)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if !proj.notes.isEmpty {
                    Text(proj.notes)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 12) {
                    Text("Tasks: \(doneTasks)/\(tasks.count)")
                    Text("R&D: \(rndCount)")
                    Text("Meetings: \(meetCount)")
                    if proj.lastSyncedSecretsCount > 0 {
                        Text("Synced Secrets: \(proj.lastSyncedSecretsCount)")
                    }
                    Spacer()

                    if isLocal {
                        Button("Open Workspace") {
                            selectedProjectPath = proj.localPath
                            pmStore.registerOrTouchProject(path: proj.localPath)
                            pmStore.scanSecrets(for: proj.localPath)
                            pmStore.refreshProjectContext(for: proj.localPath)
                            subTab = .progress
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button("Finder") {
                            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: proj.localPath)
                        }
                        .controlSize(.small)
                    } else {
                        if !proj.gitRemoteURL.isEmpty {
                            Button {
                                pmStore.cloneAndHydrateProject(proj.id)
                            } label: {
                                Label(stagedSec > 0 ? "Clone & Restore Secrets" : "Clone to This Mac", systemImage: "arrow.down.circle.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(pmStore.portfolioIsBusy)
                        }

                        Button("Relink Folder...") {
                            pickDirectory { path in
                                pmStore.relinkProject(proj.id, newPath: path)
                                selectedProjectPath = path
                            }
                        }
                        .controlSize(.small)
                    }

                    if !proj.browserURL.isEmpty {
                        Button("Repo ↗") {
                            openExternalURL(proj.browserURL)
                        }
                        .controlSize(.small)
                    }

                    Button(role: .destructive) {
                        pmStore.deleteManagedProject(proj.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(6)
        }
    }

    private func pickDirectory(onPick: (String) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            onPick(url.path)
        }
    }
}
