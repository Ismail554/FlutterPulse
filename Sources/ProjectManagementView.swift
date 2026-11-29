import AppKit
import SwiftUI

enum PMSubTab: String, CaseIterable, Identifiable {
    case portfolio = "Portfolio & Sync"
    case progress = "Progress"
    case tasks = "Tasks"
    case timeline = "Timeline"
    case dailyLog = "Daily Log"
    case rnd = "R&D"
    case meetings = "Meetings"
    case links = "Links & Git"
    case assets = "Assets"
    case secrets = "Secrets & Cloud"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .portfolio: return "laptopcomputer.and.iphone"
        case .progress: return "chart.pie"
        case .tasks: return "checklist"
        case .timeline: return "calendar.day.timeline.left"
        case .dailyLog: return "book"
        case .rnd: return "flask"
        case .meetings: return "person.2"
        case .links: return "link"
        case .assets: return "photo.on.rectangle.angled"
        case .secrets: return "lock.icloud"
        }
    }
}

enum PMTaskViewMode: String, CaseIterable, Identifiable {
    case list = "List"
    case board = "Kanban"
    var id: String { rawValue }
}

enum PMTaskFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case pending = "Pending"
    case upcoming = "Upcoming"
    case inProgress = "In Progress"
    case completed = "Completed"
    case overdue = "Overdue"

    var id: String { rawValue }
}

struct ProjectManagementView: View {
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var pmStore: ProjectManagementStore

    @AppStorage("selectedProjectPath") private var selectedProjectPath = ""
    @State private var subTab: PMSubTab = .portfolio

    // Task form state
    @State private var taskViewMode: PMTaskViewMode = .list
    @State private var taskFilter: PMTaskFilter = .all
    @State private var taskSearch = ""
    @State private var newTaskTitle = ""
    @State private var newTaskNotes = ""
    @State private var newTaskStatus: PMTaskStatus = .pending
    @State private var newTaskPriority: PMTaskPriority = .medium
    @State private var newTaskCategory = "Feature"
    @State private var newTaskStart = Date()
    @State private var newTaskDue = Calendar.current.date(byAdding: .day, value: 3, to: Date()) ?? Date()
    @State private var showAddTask = false

    // Daily log form state
    @State private var logDate = Date()
    @State private var logSummary = ""
    @State private var logBlockers = ""
    @State private var logNextSteps = ""
    @State private var logHours: Double = 2.0
    @State private var logTag = "Development"

    // Secrets & backup state
    @State private var encryptBackup = false
    @State private var backupPassword = ""
    @State private var restoreTarget: SecretBackupRecord? = nil
    @State private var restorePassword = ""

    private var activeProjectPath: String {
        if !selectedProjectPath.isEmpty { return selectedProjectPath }
        return monitor.discoveredProjects.first?.path ?? ""
    }

    private var activeProjectName: String {
        if activeProjectPath.isEmpty { return "No Project Selected" }
        return URL(fileURLWithPath: activeProjectPath).lastPathComponent
    }

    private var projectTasks: [PMTask] {
        pmStore.tasks(for: activeProjectPath)
    }

    private var projectLogs: [DailyLogEntry] {
        pmStore.logs(for: activeProjectPath)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top project & sub-tab bar
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text("Project: \(activeProjectName)")
                                .font(.headline)
                            if pmStore.gitStatus.isGitRepo {
                                Label(pmStore.gitStatus.currentBranch, systemImage: "arrow.triangle.branch")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.purple.opacity(0.14), in: Capsule())
                                    .foregroundStyle(.purple)
                                if pmStore.gitStatus.dirtyCount > 0 {
                                    Text("\(pmStore.gitStatus.dirtyCount) dirty")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                }
                            }
                        }
                        Text(activeProjectPath.isEmpty ? "Pick any project folder (Flutter or general) to manage tasks, R&D, meetings, links, assets & cloud backups." : activeProjectPath)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()

                    if !monitor.discoveredProjects.isEmpty {
                        Menu("Switch Project") {
                            ForEach(monitor.discoveredProjects) { proj in
                                Button(proj.name) {
                                    selectedProjectPath = proj.path
                                    pmStore.registerOrTouchProject(path: proj.path)
                                    pmStore.scanSecrets(for: proj.path)
                                    pmStore.refreshProjectContext(for: proj.path)
                                }
                            }
                        }
                    }

                    Button("Choose Folder...") {
                        pickFolder { url in
                            selectedProjectPath = url.path
                            monitor.refreshEnvironment(customProjectPath: url.path)
                            pmStore.registerOrTouchProject(path: url.path)
                            pmStore.scanSecrets(for: url.path)
                            pmStore.refreshProjectContext(for: url.path)
                        }
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(PMSubTab.allCases) { tab in
                            Button {
                                subTab = tab
                            } label: {
                                Label(tab.rawValue, systemImage: tab.icon)
                                    .font(.caption.weight(subTab == tab ? .semibold : .medium))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        subTab == tab ? Color.accentColor : Color.secondary.opacity(0.12),
                                        in: Capsule()
                                    )
                                    .foregroundStyle(subTab == tab ? Color.white : Color.primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)

            Divider()

            if subTab == .portfolio {
                ProjectPortfolioView(
                    monitor: monitor,
                    pmStore: pmStore,
                    selectedProjectPath: $selectedProjectPath,
                    subTab: $subTab
                )
            } else if subTab == .secrets {
                secretsView
            } else if activeProjectPath.isEmpty {
                emptyProjectState
            } else {
                Group {
                    switch subTab {
                    case .portfolio: EmptyView()
                    case .progress: progressView
                    case .tasks: tasksView
                    case .timeline: timelineView
                    case .dailyLog: dailyLogView
                    case .rnd: ProjectRnDView(pmStore: pmStore, projectPath: activeProjectPath)
                    case .meetings: ProjectMeetingsView(pmStore: pmStore, projectPath: activeProjectPath)
                    case .links: ProjectLinksAndGitView(pmStore: pmStore, projectPath: activeProjectPath)
                    case .assets: ProjectAssetsView(pmStore: pmStore, projectPath: activeProjectPath)
                    case .secrets: secretsView
                    }
                }
                .onAppear {
                    pmStore.registerOrTouchProject(path: activeProjectPath)
                    pmStore.scanSecrets(for: activeProjectPath)
                    pmStore.refreshProjectContext(for: activeProjectPath)
                }
                .onChange(of: activeProjectPath) { _, newVal in
                    pmStore.registerOrTouchProject(path: newVal)
                    pmStore.scanSecrets(for: newVal)
                    pmStore.refreshProjectContext(for: newVal)
                }
            }
        }
        .sheet(item: $restoreTarget) { record in
            restoreSheet(record: record)
        }
    }

    private var emptyProjectState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "folder.badge.plus")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("No Project Selected")
                .font(.title3.weight(.semibold))
            Text("Choose your Flutter project folder to track pending/upcoming tasks, timeline, daily logs, progress, and secret file backups.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Button("Choose Project Folder...") {
                pickFolder { url in
                    selectedProjectPath = url.path
                    monitor.refreshEnvironment(customProjectPath: url.path)
                    pmStore.scanSecrets(for: url.path)
                    pmStore.refreshProjectContext(for: url.path)
                }
            }
            .buttonStyle(.borderedProminent)
            Spacer()
        }
        .padding()
    }

    // MARK: - 1. Progress & Dashboard

    private var progressView: some View {
        let total = projectTasks.count
        let done = projectTasks.filter { $0.status == .completed }.count
        let pending = projectTasks.filter { $0.status == .pending }.count
        let upcoming = projectTasks.filter { $0.status == .upcoming }.count
        let inProg = projectTasks.filter { $0.status == .inProgress }.count
        let overdue = projectTasks.filter { $0.isOverdue }.count
        let pct = total > 0 ? Double(done) / Double(total) : 0.0
        let rndCount = pmStore.rndEntries(for: activeProjectPath).count
        let meetingCount = pmStore.meetings(for: activeProjectPath).count
        let linksAndAssetsCount = pmStore.links(for: activeProjectPath).count + pmStore.assets(for: activeProjectPath).count
        let cloudBackupsCount = pmStore.data.cloudBackupRecords.filter { $0.projectPath == activeProjectPath }.count

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("Overall Completion") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(String(format: "%.0f%% Complete", pct * 100))
                                .font(.title3.weight(.semibold))
                            Spacer()
                            Text("\(done) of \(total) tasks done")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        ProgressView(value: pct)
                            .tint(.green)
                    }
                    .padding(6)
                }

                // Flutter pubspec.yaml Daily-Driver Health Card
                if pmStore.pubspec.exists {
                    GroupBox("Flutter Project (pubspec.yaml)") {
                        HStack(spacing: 12) {
                            Image(systemName: "swift") // Flutter/App metadata icon
                                .foregroundStyle(.blue)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 8) {
                                    Text(pmStore.pubspec.packageName.isEmpty ? activeProjectName : pmStore.pubspec.packageName)
                                        .font(.callout.weight(.semibold))
                                    if !pmStore.pubspec.version.isEmpty {
                                        Text("v\(pmStore.pubspec.version)")
                                            .font(.caption.monospaced().weight(.semibold))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(Color.blue.opacity(0.14), in: Capsule())
                                            .foregroundStyle(.blue)
                                    }
                                    if pmStore.pubspec.usesBuildRunner {
                                        Text("build_runner")
                                            .font(.caption2)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(Color.purple.opacity(0.14), in: Capsule())
                                            .foregroundStyle(.purple)
                                    }
                                }
                                Text("Dependencies: \(pmStore.pubspec.dependencyCount) · Dev: \(pmStore.pubspec.devDependencyCount)" + (pmStore.pubspec.sdkConstraint.isEmpty ? "" : " · Dart SDK \(pmStore.pubspec.sdkConstraint)"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("+Build") {
                                pmStore.bumpPubspecVersion(for: activeProjectPath, mode: "build")
                            }
                            .controlSize(.small)
                            Button("+Patch") {
                                pmStore.bumpPubspecVersion(for: activeProjectPath, mode: "patch")
                            }
                            .controlSize(.small)
                        }
                        .padding(6)
                    }
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 12)], spacing: 12) {
                    PMStatCard(title: "Pending", value: "\(pending)", color: .orange, icon: "clock")
                    PMStatCard(title: "Upcoming", value: "\(upcoming)", color: .blue, icon: "calendar")
                    PMStatCard(title: "In Progress", value: "\(inProg)", color: .purple, icon: "play.circle")
                    PMStatCard(title: "Overdue", value: "\(overdue)", color: overdue > 0 ? .red : .green, icon: "exclamationmark.triangle")
                    PMStatCard(title: "Daily Logs", value: "\(projectLogs.count)", color: .teal, icon: "book")
                    PMStatCard(title: "R&D Notes", value: "\(rndCount)", color: .indigo, icon: "flask")
                    PMStatCard(title: "Meetings", value: "\(meetingCount)", color: .cyan, icon: "person.2")
                    PMStatCard(title: "Links & Assets", value: "\(linksAndAssetsCount)", color: .pink, icon: "link")
                    PMStatCard(title: "Secret Files", value: "\(pmStore.scannedSecrets.count)", color: pmStore.missingGitIgnoreRules.isEmpty ? .green : .orange, icon: "lock.shield")
                    PMStatCard(title: "Cloud Backups", value: "\(cloudBackupsCount)", color: cloudBackupsCount > 0 ? .green : .secondary, icon: "icloud.and.arrow.up")
                }

                HStack(alignment: .top, spacing: 12) {
                    GroupBox("Next Due & Pending Tasks") {
                        let nextTasks = projectTasks.filter { $0.status != .completed }.prefix(5)
                        if nextTasks.isEmpty {
                            Text("No active tasks yet. Switch to Tasks to add pending or upcoming work.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(6)
                        } else {
                            VStack(spacing: 8) {
                                ForEach(Array(nextTasks)) { task in
                                    HStack {
                                        Circle().fill(task.status.color).frame(width: 8, height: 8)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(task.title).font(.callout.weight(.medium))
                                            Text("\(task.status.rawValue) · Due \(task.dueDate.formatted(date: .abbreviated, time: .omitted))")
                                                .font(.caption2)
                                                .foregroundStyle(task.isOverdue ? .red : .secondary)
                                        }
                                        Spacer()
                                        Button("Done") {
                                            pmStore.updateTaskStatus(task.id, status: .completed)
                                        }
                                        .controlSize(.small)
                                    }
                                    Divider()
                                }
                            }
                            .padding(6)
                        }
                    }

                    GroupBox("Latest Daily Log & Backup Status") {
                        VStack(alignment: .leading, spacing: 10) {
                            if let latestLog = projectLogs.first {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(latestLog.date.formatted(date: .abbreviated, time: .omitted) + " · \(latestLog.tag)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    Text(latestLog.summary).font(.callout)
                                    if !latestLog.nextSteps.isEmpty {
                                        Text("Next: \(latestLog.nextSteps)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            } else {
                                Text("No daily logs recorded yet.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Divider()

                            if let latestBackup = pmStore.data.backupRecords.first(where: { $0.projectPath == activeProjectPath }) {
                                HStack {
                                    Image(systemName: "checkmark.shield.fill").foregroundStyle(.green)
                                    Text("Local backup: \(latestBackup.createdAt.formatted(date: .abbreviated, time: .shortened)) (\(latestBackup.fileCount) files)")
                                        .font(.caption)
                                }
                            } else {
                                HStack {
                                    Image(systemName: "exclamationmark.shield").foregroundStyle(.orange)
                                    Text("No local secret backup recorded yet.")
                                        .font(.caption)
                                }
                            }

                            if let latestCloud = pmStore.data.cloudBackupRecords.first(where: { $0.projectPath == activeProjectPath }) {
                                HStack {
                                    Image(systemName: "checkmark.icloud.fill").foregroundStyle(.blue)
                                    Text("Cloud (\(latestCloud.provider.shortName)): \(latestCloud.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption)
                                }
                            } else {
                                HStack {
                                    Image(systemName: "icloud.slash").foregroundStyle(.secondary)
                                    Text("No cloud backup yet — configure Cloudflare R2 or GitHub Vault in Secrets & Cloud.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                    }
                }
            }
            .padding(18)
        }
    }

    // MARK: - 2. Tasks (Pending / Upcoming / In Progress / Completed)

    private var filteredTasks: [PMTask] {
        projectTasks.filter { t in
            let matchesFilter: Bool
            switch taskFilter {
            case .all: matchesFilter = true
            case .pending: matchesFilter = t.status == .pending
            case .upcoming: matchesFilter = t.status == .upcoming
            case .inProgress: matchesFilter = t.status == .inProgress
            case .completed: matchesFilter = t.status == .completed
            case .overdue: matchesFilter = t.isOverdue
            }
            let matchesSearch = taskSearch.isEmpty
                || t.title.localizedCaseInsensitiveContains(taskSearch)
                || t.category.localizedCaseInsensitiveContains(taskSearch)
                || t.notes.localizedCaseInsensitiveContains(taskSearch)
            return matchesFilter && matchesSearch
        }
    }

    private var tasksView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                TextField("Search tasks...", text: $taskSearch)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 220)

                Picker("Filter", selection: $taskFilter) {
                    ForEach(PMTaskFilter.allCases) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .frame(maxWidth: 160)

                Picker("View", selection: $taskViewMode) {
                    ForEach(PMTaskViewMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 140)

                Spacer()

                Button {
                    showAddTask.toggle()
                } label: {
                    Label(showAddTask ? "Close Form" : "New Task", systemImage: showAddTask ? "xmark" : "plus")
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(14)

            if showAddTask {
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        TextField("Task title (e.g., Integrate Push Notifications)", text: $newTaskTitle)
                            .textFieldStyle(.roundedBorder)
                        TextField("Category", text: $newTaskCategory)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 120)
                    }
                    HStack(spacing: 12) {
                        Picker("Status", selection: $newTaskStatus) {
                            ForEach(PMTaskStatus.allCases) { st in
                                Text(st.rawValue).tag(st)
                            }
                        }.frame(width: 170)

                        Picker("Priority", selection: $newTaskPriority) {
                            ForEach(PMTaskPriority.allCases) { pr in
                                Text(pr.rawValue).tag(pr)
                            }
                        }.frame(width: 160)

                        DatePicker("Start", selection: $newTaskStart, displayedComponents: .date)
                        DatePicker("Due", selection: $newTaskDue, displayedComponents: .date)
                    }
                    HStack(spacing: 10) {
                        TextField("Notes (optional)", text: $newTaskNotes)
                            .textFieldStyle(.roundedBorder)
                        Button("Add Task") {
                            guard !newTaskTitle.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                            pmStore.addTask(PMTask(
                                projectPath: activeProjectPath,
                                title: newTaskTitle.trimmingCharacters(in: .whitespaces),
                                notes: newTaskNotes,
                                status: newTaskStatus,
                                priority: newTaskPriority,
                                category: newTaskCategory.isEmpty ? "Feature" : newTaskCategory,
                                startDate: newTaskStart,
                                dueDate: max(newTaskStart, newTaskDue)
                            ))
                            newTaskTitle = ""
                            newTaskNotes = ""
                            showAddTask = false
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(14)
                .background(Color(nsColor: .controlBackgroundColor))
            }

            Divider()

            if filteredTasks.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Text("No tasks match this filter.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            } else if taskViewMode == .board {
                ScrollView(.horizontal, showsIndicators: true) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(PMTaskStatus.allCases) { status in
                            let colTasks = filteredTasks.filter { $0.status == status }
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Label(status.rawValue, systemImage: status.icon)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(status.color)
                                    Spacer()
                                    Text("\(colTasks.count)")
                                        .font(.caption2.monospacedDigit())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(status.color.opacity(0.15), in: Capsule())
                                        .foregroundStyle(status.color)
                                }
                                Divider()
                                ScrollView {
                                    VStack(alignment: .leading, spacing: 8) {
                                        ForEach(colTasks) { task in
                                            VStack(alignment: .leading, spacing: 5) {
                                                Text(task.title)
                                                    .font(.callout.weight(.medium))
                                                    .strikethrough(task.status == .completed)
                                                HStack(spacing: 5) {
                                                    Text(task.category)
                                                        .font(.caption2)
                                                        .padding(.horizontal, 5)
                                                        .padding(.vertical, 1)
                                                        .background(Color.secondary.opacity(0.15), in: Capsule())
                                                    Text(task.priority.rawValue)
                                                        .font(.caption2.weight(.semibold))
                                                        .foregroundStyle(task.priority.color)
                                                }
                                                if !task.notes.isEmpty {
                                                    Text(task.notes)
                                                        .font(.caption2)
                                                        .foregroundStyle(.secondary)
                                                        .lineLimit(2)
                                                }
                                                HStack {
                                                    Text("Due \(task.dueDate.formatted(date: .abbreviated, time: .omitted))")
                                                        .font(.caption2)
                                                        .foregroundStyle(task.isOverdue ? .red : .secondary)
                                                    Spacer()
                                                    Menu("Move") {
                                                        ForEach(PMTaskStatus.allCases) { nextStatus in
                                                            Button(nextStatus.rawValue) {
                                                                pmStore.updateTaskStatus(task.id, status: nextStatus)
                                                            }
                                                        }
                                                        Divider()
                                                        Button("Delete", role: .destructive) {
                                                            pmStore.deleteTask(task.id)
                                                        }
                                                    }
                                                    .controlSize(.mini)
                                                    .fixedSize()
                                                }
                                            }
                                            .padding(8)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
                                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.secondary.opacity(0.2)))
                                        }
                                    }
                                }
                            }
                            .padding(10)
                            .frame(width: 235)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    .padding(14)
                }
            } else {
                List {
                    ForEach(filteredTasks) { task in
                        HStack(spacing: 12) {
                            Menu {
                                ForEach(PMTaskStatus.allCases) { st in
                                    Button {
                                        pmStore.updateTaskStatus(task.id, status: st)
                                    } label: {
                                        Label(st.rawValue, systemImage: st.icon)
                                    }
                                }
                            } label: {
                                Image(systemName: task.status.icon)
                                    .foregroundStyle(task.status.color)
                            }
                            .menuStyle(.borderlessButton)
                            .frame(width: 24)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(task.title)
                                        .font(.callout.weight(.medium))
                                        .strikethrough(task.status == .completed)
                                    Text(task.category)
                                        .font(.caption2)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(Color.secondary.opacity(0.15), in: Capsule())
                                    Text(task.priority.rawValue)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(task.priority.color)
                                }
                                if !task.notes.isEmpty {
                                    Text(task.notes).font(.caption).foregroundStyle(.secondary)
                                }
                            }

                            Spacer()

                            VStack(alignment: .trailing, spacing: 2) {
                                Text(task.status.rawValue)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(task.status.color)
                                Text("Due \(task.dueDate.formatted(date: .abbreviated, time: .omitted))")
                                    .font(.caption2)
                                    .foregroundStyle(task.isOverdue ? .red : .secondary)
                            }

                            Button(role: .destructive) {
                                pmStore.deleteTask(task.id)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
    }

    // MARK: - 3. Timeline View

    private var timelineView: some View {
        let sorted = projectTasks.sorted { $0.startDate < $1.startDate }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let minDate = sorted.map { cal.startOfDay(for: $0.startDate) }.min() ?? today
        let maxDateRaw = sorted.map { cal.startOfDay(for: $0.dueDate) }.max() ?? (cal.date(byAdding: .day, value: 14, to: today) ?? today)
        let maxDate = max(maxDateRaw, cal.date(byAdding: .day, value: 7, to: minDate) ?? minDate)
        let totalDays = max(7, (cal.dateComponents([.day], from: minDate, to: maxDate).day ?? 7) + 1)

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("Schedule Timeline (\(minDate.formatted(date: .abbreviated, time: .omitted)) – \(maxDate.formatted(date: .abbreviated, time: .omitted)))") {
                    if sorted.isEmpty {
                        Text("Add tasks with Start and Due dates to visualize them on the timeline.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(sorted) { task in
                                let startOffset = max(0, cal.dateComponents([.day], from: minDate, to: cal.startOfDay(for: task.startDate)).day ?? 0)
                                let span = max(1, (cal.dateComponents([.day], from: cal.startOfDay(for: task.startDate), to: cal.startOfDay(for: task.dueDate)).day ?? 0) + 1)

                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(task.title).font(.caption.weight(.medium)).lineLimit(1)
                                        Text("\(task.startDate.formatted(date: .numeric, time: .omitted)) → \(task.dueDate.formatted(date: .numeric, time: .omitted))")
                                            .font(.caption2)
                                            .foregroundStyle(task.isOverdue ? .red : .secondary)
                                    }
                                    .frame(width: 190, alignment: .leading)

                                    GeometryReader { geo in
                                        let w = geo.size.width
                                        let x = w * (CGFloat(startOffset) / CGFloat(totalDays))
                                        let barW = max(16, w * (CGFloat(span) / CGFloat(totalDays)))
                                        let todayOffset = cal.dateComponents([.day], from: minDate, to: today).day ?? 0

                                        ZStack(alignment: .leading) {
                                            RoundedRectangle(cornerRadius: 4)
                                                .fill(Color.secondary.opacity(0.12))

                                            if todayOffset >= 0 && todayOffset <= totalDays {
                                                let tx = w * (CGFloat(todayOffset) / CGFloat(totalDays))
                                                Rectangle()
                                                    .fill(Color.red.opacity(0.5))
                                                    .frame(width: 1.5)
                                                    .offset(x: tx)
                                            }

                                            RoundedRectangle(cornerRadius: 4)
                                                .fill(task.status.color.opacity(0.85))
                                                .frame(width: min(barW, max(16, w - x)), height: 18)
                                                .offset(x: x)
                                                .overlay(alignment: .leading) {
                                                    Text(task.status.rawValue)
                                                        .font(.system(size: 10, weight: .semibold))
                                                        .foregroundStyle(.white)
                                                        .padding(.leading, 6)
                                                        .offset(x: x)
                                                        .lineLimit(1)
                                                }
                                        }
                                    }
                                    .frame(height: 22)
                                }
                            }

                            HStack(spacing: 14) {
                                LegendTag(color: .red.opacity(0.7), text: "Today marker")
                                LegendTag(color: .orange, text: "Pending")
                                LegendTag(color: .blue, text: "Upcoming")
                                LegendTag(color: .purple, text: "In Progress")
                                LegendTag(color: .green, text: "Completed")
                            }
                            .font(.caption2)
                            .padding(.top, 4)
                        }
                        .padding(6)
                    }
                }
            }
            .padding(18)
        }
    }

    // MARK: - 4. Daily Log

    private var dailyLogView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("Add Daily Engineering Log") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            DatePicker("Date", selection: $logDate, displayedComponents: .date)
                            TextField("Tag (e.g. UI, Auth, Fix)", text: $logTag)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 150)
                            Stepper(String(format: "%.1f hrs", logHours), value: $logHours, in: 0.5...16, step: 0.5)
                                .frame(width: 140)
                        }
                        TextField("What did you complete today?", text: $logSummary)
                            .textFieldStyle(.roundedBorder)
                        HStack(spacing: 10) {
                            TextField("Blockers (optional)", text: $logBlockers)
                                .textFieldStyle(.roundedBorder)
                            TextField("Next steps (optional)", text: $logNextSteps)
                                .textFieldStyle(.roundedBorder)
                            Button("Save Log") {
                                guard !logSummary.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                                pmStore.addDailyLog(DailyLogEntry(
                                    projectPath: activeProjectPath,
                                    date: logDate,
                                    summary: logSummary.trimmingCharacters(in: .whitespaces),
                                    blockers: logBlockers,
                                    nextSteps: logNextSteps,
                                    hoursWorked: logHours,
                                    tag: logTag.isEmpty ? "Development" : logTag
                                ))
                                logSummary = ""
                                logBlockers = ""
                                logNextSteps = ""
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .padding(6)
                }

                GroupBox("Daily Log History (\(projectLogs.count))") {
                    if projectLogs.isEmpty {
                        Text("No daily logs yet for \(activeProjectName).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        VStack(spacing: 10) {
                            ForEach(projectLogs) { entry in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(entry.date.formatted(date: .abbreviated, time: .omitted))
                                            .font(.caption.weight(.semibold))
                                        Text(entry.tag)
                                            .font(.caption2)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(Color.accentColor.opacity(0.15), in: Capsule())
                                        Text(String(format: "%.1f hrs", entry.hoursWorked))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        Button(role: .destructive) {
                                            pmStore.deleteDailyLog(entry.id)
                                        } label: {
                                            Image(systemName: "trash")
                                        }
                                        .buttonStyle(.borderless)
                                    }
                                    Text(entry.summary).font(.callout)
                                    if !entry.blockers.isEmpty {
                                        Text("Blockers: \(entry.blockers)").font(.caption).foregroundStyle(.orange)
                                    }
                                    if !entry.nextSteps.isEmpty {
                                        Text("Next: \(entry.nextSteps)").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                .padding(8)
                                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                        .padding(4)
                    }
                }
            }
            .padding(18)
        }
    }

    // MARK: - 5. Secret Files, Cloud Hosting & Drive Backup

    private var secretsView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Free Cloud Hosting & Encrypted Backup (Cloudflare R2 / GitHub Private Vault / Backblaze B2)
                CloudBackupSectionView(pmStore: pmStore, projectPath: activeProjectPath)

                // Backup Drive Location Card
                GroupBox("Local / External Drive / iCloud Folder Backup") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Image(systemName: "externaldrive.connected.to.line.below")
                                .foregroundStyle(Color.accentColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(pmStore.data.backupDrivePath.isEmpty ? "No backup drive or folder selected" : pmStore.data.backupDrivePath)
                                    .font(.callout.weight(.medium))
                                Text("Choose an external USB/SSD drive (/Volumes/...), iCloud Drive, Google Drive, or local vault folder.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if !pmStore.data.backupDrivePath.isEmpty {
                                Button("Open in Finder") {
                                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: pmStore.data.backupDrivePath)
                                }
                            }
                            Button("Select Drive / Folder...") {
                                pickFolder { url in
                                    pmStore.setBackupDrivePath(url.path)
                                }
                            }
                        }

                        Divider()

                        HStack(spacing: 12) {
                            Toggle("Encrypt backup with AES-256 password (.tar.gz.enc)", isOn: $encryptBackup)
                            if encryptBackup {
                                SecureField("Backup password", text: $backupPassword)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 200)
                            }
                            Spacer()
                            Button {
                                pmStore.backupSecrets(projectPath: activeProjectPath, encryptPassword: encryptBackup ? backupPassword : nil)
                            } label: {
                                Label(pmStore.isBusy ? "Backing up..." : "Backup Secrets Now", systemImage: "lock.arrow.trianglepath")
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(pmStore.isBusy || pmStore.data.backupDrivePath.isEmpty || pmStore.scannedSecrets.isEmpty || (encryptBackup && backupPassword.isEmpty))
                        }

                        if !pmStore.statusMessage.isEmpty {
                            Text(pmStore.statusMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(6)
                }

                // .gitignore protection warning
                if !pmStore.missingGitIgnoreRules.isEmpty {
                    GroupBox(".gitignore Secret Protection Alert") {
                        HStack(spacing: 12) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Missing \(pmStore.missingGitIgnoreRules.count) recommended secret patterns in .gitignore")
                                    .font(.callout.weight(.medium))
                                Text(pmStore.missingGitIgnoreRules.joined(separator: ", "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Protect .gitignore") {
                                pmStore.addMissingGitIgnoreRules(for: activeProjectPath)
                            }
                        }
                        .padding(6)
                    }
                }

                // Discovered Secret Files
                GroupBox("Detected Secret & Signing Files (\(pmStore.scannedSecrets.count))") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Auto-detects .env*, GoogleService-Info.plist, google-services.json, *.p12, *.jks, *.keystore, key.properties, *.p8, and custom files.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Rescan") {
                                pmStore.scanSecrets(for: activeProjectPath)
                            }
                            Button("Add Secret File...") {
                                pickFile { url in
                                    pmStore.addCustomSecretFile(projectPath: activeProjectPath, filePath: url.path)
                                }
                            }
                        }

                        if pmStore.scannedSecrets.isEmpty {
                            Text("No secret files found in \(activeProjectName) yet.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 6)
                        } else {
                            ForEach(pmStore.scannedSecrets) { sec in
                                HStack(spacing: 10) {
                                    Image(systemName: sec.isGitIgnored ? "lock.shield.fill" : "exclamationmark.shield.fill")
                                        .foregroundStyle(sec.isGitIgnored ? .green : .orange)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(sec.relativePath).font(.system(.callout, design: .monospaced))
                                        Text(sec.isGitIgnored ? "Git-ignored" : "NOT ignored by Git!")
                                            .font(.caption2)
                                            .foregroundStyle(sec.isGitIgnored ? Color.secondary : Color.orange)
                                    }
                                    Spacer()
                                    Text(ByteCountFormatter.string(fromByteCount: sec.sizeBytes, countStyle: .file))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Button("Reveal") {
                                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: sec.absolutePath)])
                                    }
                                    .controlSize(.small)
                                    if sec.isCustomAdded {
                                        Button(role: .destructive) {
                                            pmStore.removeCustomSecretFile(projectPath: activeProjectPath, filePath: sec.absolutePath)
                                        } label: {
                                            Image(systemName: "xmark.circle")
                                        }
                                        .buttonStyle(.borderless)
                                    }
                                }
                                Divider()
                            }
                        }
                    }
                    .padding(6)
                }

                // Backup History
                let projectBackups = pmStore.data.backupRecords.filter { $0.projectPath == activeProjectPath }
                GroupBox("Backup Snapshots (\(projectBackups.count))") {
                    if projectBackups.isEmpty {
                        Text("No snapshots created yet for \(activeProjectName).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(projectBackups) { rec in
                                HStack(spacing: 10) {
                                    Image(systemName: rec.encrypted ? "lock.doc.fill" : "folder.fill")
                                        .foregroundStyle(rec.encrypted ? .purple : .blue)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text("\(rec.createdAt.formatted(date: .abbreviated, time: .shortened)) · \(rec.fileCount) file(s)" + (rec.encrypted ? " · AES-256 Encrypted" : ""))
                                            .font(.callout.weight(.medium))
                                        Text(rec.snapshotPath)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Button("Reveal") {
                                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: rec.snapshotPath)])
                                    }
                                    .controlSize(.small)
                                    Button("Restore") {
                                        if rec.encrypted {
                                            restorePassword = ""
                                            restoreTarget = rec
                                        } else {
                                            pmStore.restoreBackup(rec, password: nil)
                                        }
                                    }
                                    .controlSize(.small)
                                    .disabled(pmStore.isBusy)
                                }
                                Divider()
                            }
                        }
                        .padding(6)
                    }
                }
            }
            .padding(18)
        }
    }

    private func restoreSheet(record: SecretBackupRecord) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Restore Encrypted Backup")
                .font(.headline)
            Text("Enter the password used to encrypt \(record.projectName) on \(record.createdAt.formatted(date: .abbreviated, time: .shortened)).")
                .font(.caption)
                .foregroundStyle(.secondary)
            SecureField("Decryption password", text: $restorePassword)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") { restoreTarget = nil }
                Button("Restore Files") {
                    let pw = restorePassword
                    restoreTarget = nil
                    pmStore.restoreBackup(record, password: pw)
                }
                .buttonStyle(.borderedProminent)
                .disabled(restorePassword.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    // MARK: - Pickers

    private func pickFolder(onPick: (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            onPick(url)
        }
    }

    private func pickFile(onPick: (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        if panel.runModal() == .OK, let url = panel.url {
            onPick(url)
        }
    }
}

private struct PMStatCard: View {
    let title: String
    let value: String
    let color: Color
    let icon: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(title, systemImage: icon)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Circle().fill(color).frame(width: 7, height: 7)
            }
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.18), lineWidth: 1))
    }
}

private struct LegendTag: View {
    let color: Color
    let text: String
    var body: some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 8)
            Text(text).foregroundStyle(.secondary)
        }
    }
}
