import AppKit
import SwiftUI

// MARK: - Links & Git Hub

struct ProjectLinksAndGitView: View {
    @ObservedObject var pmStore: ProjectManagementStore
    let projectPath: String

    @State private var searchText = ""
    @State private var selectedCategory: ProjectLinkCategory? = nil
    @State private var showAddForm = false

    @State private var newTitle = ""
    @State private var newURLOrPath = ""
    @State private var newCategory: ProjectLinkCategory = .reference
    @State private var newNotes = ""
    @State private var newIsLocal = false

    private var links: [ProjectLinkItem] {
        pmStore.links(for: projectPath).filter { item in
            let catOK = selectedCategory == nil || item.category == selectedCategory
            let searchOK = searchText.isEmpty
                || item.title.localizedCaseInsensitiveContains(searchText)
                || item.urlOrPath.localizedCaseInsensitiveContains(searchText)
                || item.notes.localizedCaseInsensitiveContains(searchText)
            return catOK && searchOK
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                gitContextCard
                resourceLinksCard
            }
            .padding(18)
        }
    }

    // MARK: - Live Git Card

    private var gitContextCard: some View {
        let git = pmStore.gitStatus
        return GroupBox("Git Repository Context") {
            VStack(alignment: .leading, spacing: 10) {
                if !git.isGitRepo {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.triangle.branch")
                            .foregroundStyle(.secondary)
                        Text("This folder is not a Git repository (no .git detected). You can still save external Git repo links below.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Refresh") {
                            pmStore.refreshProjectContext(for: projectPath)
                        }
                        .controlSize(.small)
                    }
                } else {
                    HStack(spacing: 10) {
                        Label(git.currentBranch, systemImage: "arrow.triangle.branch")
                            .font(.callout.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.purple.opacity(0.15), in: Capsule())
                            .foregroundStyle(.purple)

                        if !git.aheadBehind.isEmpty {
                            Text(git.aheadBehind)
                                .font(.caption.monospaced())
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.blue.opacity(0.14), in: Capsule())
                                .foregroundStyle(.blue)
                        }

                        Label(
                            git.dirtyCount == 0 ? "Clean" : "\(git.dirtyCount) modified",
                            systemImage: git.dirtyCount == 0 ? "checkmark.circle.fill" : "pencil.circle.fill"
                        )
                        .font(.caption.weight(.medium))
                        .foregroundStyle(git.dirtyCount == 0 ? .green : .orange)

                        Spacer()

                        Button {
                            pmStore.gitFetch(for: projectPath)
                        } label: {
                            Label("Fetch", systemImage: "arrow.down.circle")
                        }
                        .controlSize(.small)
                        .disabled(pmStore.isBusy)

                        Button {
                            pmStore.refreshProjectContext(for: projectPath)
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .controlSize(.small)
                    }

                    if !git.lastCommitSummary.isEmpty {
                        HStack(spacing: 6) {
                            Text("Latest commit:")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(git.lastCommitSummary)
                                .font(.system(.caption, design: .monospaced))
                                .lineLimit(1)
                        }
                    }

                    if !git.remoteURL.isEmpty {
                        HStack(spacing: 8) {
                            Text("Origin:")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(git.remoteURL)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer()
                            Button("Copy URL") {
                                copyToClipboard(git.browserURL.isEmpty ? git.remoteURL : git.browserURL)
                            }
                            .controlSize(.small)

                            if !git.browserURL.isEmpty {
                                Button("Open Repo") {
                                    openExternalURL(git.browserURL)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)

                                if git.browserURL.contains("github.com") {
                                    Button("PRs") { openExternalURL(git.browserURL + "/pulls") }
                                        .controlSize(.small)
                                    Button("Issues") { openExternalURL(git.browserURL + "/issues") }
                                        .controlSize(.small)
                                } else if git.browserURL.contains("gitlab.com") {
                                    Button("MRs") { openExternalURL(git.browserURL + "/-/merge_requests") }
                                        .controlSize(.small)
                                    Button("Issues") { openExternalURL(git.browserURL + "/-/issues") }
                                        .controlSize(.small)
                                }
                            }
                        }
                    }
                }
            }
            .padding(6)
        }
    }

    // MARK: - Resource Links

    private var resourceLinksCard: some View {
        GroupBox("Project Resource Links (\(links.count))") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField("Search links...", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 220)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            FilterPill(title: "All", isSelected: selectedCategory == nil) {
                                selectedCategory = nil
                            }
                            ForEach(ProjectLinkCategory.allCases) { cat in
                                FilterPill(title: cat.rawValue, isSelected: selectedCategory == cat) {
                                    selectedCategory = (selectedCategory == cat) ? nil : cat
                                }
                            }
                        }
                    }

                    Button {
                        showAddForm.toggle()
                    } label: {
                        Label(showAddForm ? "Close" : "Add Link", systemImage: showAddForm ? "xmark" : "plus")
                    }
                    .buttonStyle(.borderedProminent)
                }

                if showAddForm {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            TextField("Title (e.g., Firebase Console, Swagger API, App Store Connect)", text: $newTitle)
                                .textFieldStyle(.roundedBorder)
                            Picker("Category", selection: $newCategory) {
                                ForEach(ProjectLinkCategory.allCases) { cat in
                                    Text(cat.rawValue).tag(cat)
                                }
                            }
                            .frame(width: 185)
                        }
                        HStack(spacing: 8) {
                            TextField(newIsLocal ? "/path/to/local/file-or-folder" : "https://...", text: $newURLOrPath)
                                .textFieldStyle(.roundedBorder)
                            Toggle("Local", isOn: $newIsLocal)
                                .toggleStyle(.checkbox)
                            if newIsLocal {
                                Button("Browse...") {
                                    pickLocalPath { path in
                                        newURLOrPath = path
                                        if newTitle.isEmpty {
                                            newTitle = URL(fileURLWithPath: path).lastPathComponent
                                        }
                                    }
                                }
                                .controlSize(.small)
                            }
                        }
                        HStack(spacing: 8) {
                            TextField("Notes (optional — credentials hint, branch, environment)", text: $newNotes)
                                .textFieldStyle(.roundedBorder)
                            Button("Save Link") {
                                let t = newTitle.trimmingCharacters(in: .whitespaces)
                                let u = newURLOrPath.trimmingCharacters(in: .whitespaces)
                                guard !t.isEmpty, !u.isEmpty else { return }
                                pmStore.addResourceLink(ProjectLinkItem(
                                    projectPath: projectPath,
                                    title: t,
                                    urlOrPath: u,
                                    category: newCategory,
                                    notes: newNotes.trimmingCharacters(in: .whitespaces),
                                    isLocalPath: newIsLocal
                                ))
                                newTitle = ""
                                newURLOrPath = ""
                                newNotes = ""
                                newIsLocal = false
                                showAddForm = false
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .padding(10)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                }

                if links.isEmpty {
                    Text("No resource links saved yet. Add links to your Git repos, Firebase/Supabase console, API docs, Play Console / App Store Connect, or local docs.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                } else {
                    ForEach(links) { item in
                        HStack(spacing: 10) {
                            Image(systemName: item.category.icon)
                                .foregroundStyle(item.category.color)
                                .frame(width: 22)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(item.title)
                                        .font(.callout.weight(.medium))
                                    Text(item.category.rawValue)
                                        .font(.caption2)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(item.category.color.opacity(0.14), in: Capsule())
                                        .foregroundStyle(item.category.color)
                                    if item.isLocalPath {
                                        Text("Local")
                                            .font(.caption2)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Color.secondary.opacity(0.15), in: Capsule())
                                    }
                                }
                                Text(item.urlOrPath)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                if !item.notes.isEmpty {
                                    Text(item.notes)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            Spacer()

                            Button("Copy") {
                                copyToClipboard(item.urlOrPath)
                            }
                            .controlSize(.small)

                            Button(item.isLocalPath ? "Reveal" : "Open") {
                                if item.isLocalPath {
                                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.urlOrPath)])
                                } else {
                                    openExternalURL(item.urlOrPath)
                                }
                            }
                            .controlSize(.small)

                            Button(role: .destructive) {
                                pmStore.deleteResourceLink(item.id)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(.vertical, 4)
                        Divider()
                    }
                }
            }
            .padding(6)
        }
    }
}

// MARK: - Assets Hub

struct ProjectAssetsView: View {
    @ObservedObject var pmStore: ProjectManagementStore
    let projectPath: String

    @State private var searchText = ""
    @State private var selectedKind: AssetSourceKind? = nil
    @State private var showAddForm = false

    @State private var newTitle = ""
    @State private var newLocation = ""
    @State private var newKind: AssetSourceKind = .figma
    @State private var newNotes = ""

    private var assetLinks: [ProjectAssetLink] {
        pmStore.assets(for: projectPath).filter { item in
            let kindOK = selectedKind == nil || item.kind == selectedKind
            let searchOK = searchText.isEmpty
                || item.title.localizedCaseInsensitiveContains(searchText)
                || item.location.localizedCaseInsensitiveContains(searchText)
                || item.notes.localizedCaseInsensitiveContains(searchText)
            return kindOK && searchOK
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                localAssetsCard
                externalAssetsCard
            }
            .padding(18)
        }
    }

    private var localAssetsCard: some View {
        GroupBox("Auto-Detected Local Asset Folders (\(pmStore.localAssetFolders.count))") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Scans assets/, images/, fonts/, icons/, animations/, Resources/, and Apple xcassets inside this project.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Rescan") {
                        pmStore.refreshProjectContext(for: projectPath)
                    }
                    .controlSize(.small)
                }

                if pmStore.localAssetFolders.isEmpty {
                    Text("No standard local asset directories detected in this project yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                } else {
                    ForEach(pmStore.localAssetFolders) { folder in
                        HStack(spacing: 10) {
                            Image(systemName: "folder.fill")
                                .foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(folder.relativePath)
                                    .font(.system(.callout, design: .monospaced).weight(.medium))
                                Text("\(folder.fileCount) file(s) · \(ByteCountFormatter.string(fromByteCount: folder.sizeBytes, countStyle: .file))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Copy Path") {
                                copyToClipboard(folder.absolutePath)
                            }
                            .controlSize(.small)
                            Button("Reveal in Finder") {
                                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder.absolutePath)
                            }
                            .controlSize(.small)
                        }
                        Divider()
                    }
                }
            }
            .padding(6)
        }
    }

    private var externalAssetsCard: some View {
        GroupBox("Design & Cloud Asset Links (\(assetLinks.count))") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField("Search assets...", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 220)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            FilterPill(title: "All", isSelected: selectedKind == nil) {
                                selectedKind = nil
                            }
                            ForEach(AssetSourceKind.allCases) { k in
                                FilterPill(title: k.rawValue, isSelected: selectedKind == k) {
                                    selectedKind = (selectedKind == k) ? nil : k
                                }
                            }
                        }
                    }

                    Button {
                        showAddForm.toggle()
                    } label: {
                        Label(showAddForm ? "Close" : "Add Asset", systemImage: showAddForm ? "xmark" : "plus")
                    }
                    .buttonStyle(.borderedProminent)
                }

                if showAddForm {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            TextField("Asset title (e.g., Main UI Figma, Brand Drive Folder, Lottie Pack)", text: $newTitle)
                                .textFieldStyle(.roundedBorder)
                            Picker("Type", selection: $newKind) {
                                ForEach(AssetSourceKind.allCases) { k in
                                    Text(k.rawValue).tag(k)
                                }
                            }
                            .frame(width: 170)
                        }
                        HStack(spacing: 8) {
                            TextField(newKind == .localFolder ? "/path/to/assets" : "https://figma.com/... or Google Drive URL", text: $newLocation)
                                .textFieldStyle(.roundedBorder)
                            if newKind == .localFolder {
                                Button("Browse...") {
                                    pickLocalPath { path in
                                        newLocation = path
                                        if newTitle.isEmpty {
                                            newTitle = URL(fileURLWithPath: path).lastPathComponent
                                        }
                                    }
                                }
                                .controlSize(.small)
                            }
                        }
                        HStack(spacing: 8) {
                            TextField("Notes (e.g., Design system v2, export @3x PNGs)", text: $newNotes)
                                .textFieldStyle(.roundedBorder)
                            Button("Save Asset") {
                                let t = newTitle.trimmingCharacters(in: .whitespaces)
                                let l = newLocation.trimmingCharacters(in: .whitespaces)
                                guard !t.isEmpty, !l.isEmpty else { return }
                                pmStore.addAssetLink(ProjectAssetLink(
                                    projectPath: projectPath,
                                    title: t,
                                    location: l,
                                    kind: newKind,
                                    notes: newNotes.trimmingCharacters(in: .whitespaces)
                                ))
                                newTitle = ""
                                newLocation = ""
                                newNotes = ""
                                showAddForm = false
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .padding(10)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                }

                if assetLinks.isEmpty {
                    Text("No external asset links yet. Save links to Figma boards, Google Drive media folders, Lottie animations, icon libraries, or external drives.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                } else {
                    ForEach(assetLinks) { asset in
                        HStack(spacing: 10) {
                            Image(systemName: asset.kind.icon)
                                .foregroundStyle(asset.kind.color)
                                .frame(width: 22)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(asset.title)
                                        .font(.callout.weight(.medium))
                                    Text(asset.kind.rawValue)
                                        .font(.caption2)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(asset.kind.color.opacity(0.14), in: Capsule())
                                        .foregroundStyle(asset.kind.color)
                                }
                                Text(asset.location)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                if !asset.notes.isEmpty {
                                    Text(asset.notes)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            Spacer()

                            Button("Copy") {
                                copyToClipboard(asset.location)
                            }
                            .controlSize(.small)

                            Button(asset.kind == .localFolder ? "Reveal" : "Open") {
                                if asset.kind == .localFolder || asset.location.hasPrefix("/") {
                                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: asset.location)])
                                } else {
                                    openExternalURL(asset.location)
                                }
                            }
                            .controlSize(.small)

                            Button(role: .destructive) {
                                pmStore.deleteAssetLink(asset.id)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(.vertical, 4)
                        Divider()
                    }
                }
            }
            .padding(6)
        }
    }
}

// MARK: - Shared UI & System Helpers

struct FilterPill: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    isSelected ? Color.accentColor : Color.secondary.opacity(0.14),
                    in: Capsule()
                )
                .foregroundStyle(isSelected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }
}

func copyToClipboard(_ text: String) {
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(text, forType: .string)
}

func openExternalURL(_ raw: String) {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    let normalized = (trimmed.contains("://")) ? trimmed : "https://\(trimmed)"
    if let url = URL(string: normalized) {
        NSWorkspace.shared.open(url)
    }
}

func pickLocalPath(completion: @escaping (String) -> Void) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    if panel.runModal() == .OK, let url = panel.url {
        completion(url.path)
    }
}
