import AppKit
import SwiftUI

// MARK: - R&D Hub (Research & Development Notes)

struct ProjectRnDView: View {
    @ObservedObject var pmStore: ProjectManagementStore
    let projectPath: String

    @State private var searchText = ""
    @State private var statusFilter: RnDStatus? = nil
    @State private var showForm = false
    @State private var editingID: UUID? = nil

    @State private var title = ""
    @State private var topic = "Architecture"
    @State private var status: RnDStatus = .exploring
    @State private var hypothesis = ""
    @State private var findings = ""
    @State private var decision = ""
    @State private var refsText = ""

    private var entries: [RnDEntry] {
        pmStore.rndEntries(for: projectPath).filter { entry in
            let stOK = statusFilter == nil || entry.status == statusFilter
            let qOK = searchText.isEmpty
                || entry.title.localizedCaseInsensitiveContains(searchText)
                || entry.topic.localizedCaseInsensitiveContains(searchText)
                || entry.hypothesis.localizedCaseInsensitiveContains(searchText)
                || entry.findings.localizedCaseInsensitiveContains(searchText)
                || entry.decision.localizedCaseInsensitiveContains(searchText)
            return stOK && qOK
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Toolbar
                HStack(spacing: 8) {
                    TextField("Search R&D notes...", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 220)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            FilterPill(title: "All", isSelected: statusFilter == nil) { statusFilter = nil }
                            ForEach(RnDStatus.allCases) { st in
                                FilterPill(title: st.rawValue, isSelected: statusFilter == st) {
                                    statusFilter = (statusFilter == st) ? nil : st
                                }
                            }
                        }
                    }

                    Button {
                        if showForm {
                            resetForm()
                        } else {
                            editingID = nil
                            showForm = true
                        }
                    } label: {
                        Label(showForm ? "Close Form" : "New R&D Note", systemImage: showForm ? "xmark" : "plus")
                    }
                    .buttonStyle(.borderedProminent)
                }

                if showForm {
                    rndFormCard
                }

                if !pmStore.statusMessage.isEmpty {
                    Text(pmStore.statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if entries.isEmpty {
                    GroupBox {
                        VStack(spacing: 8) {
                            Image(systemName: "flask")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                            Text("No R&D notes yet.")
                                .font(.callout.weight(.medium))
                            Text("Document technical spikes, package comparisons (e.g., Riverpod vs Bloc), performance benchmarks, and architecture decisions — then convert decided items straight into tasks.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 460)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(20)
                    }
                } else {
                    ForEach(entries) { entry in
                        rndEntryCard(entry)
                    }
                }
            }
            .padding(18)
        }
    }

    private var rndFormCard: some View {
        GroupBox(editingID == nil ? "Create R&D Investigation" : "Edit R&D Investigation") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    TextField("Title (e.g., Evaluate Drift vs Isar for offline cache)", text: $title)
                        .textFieldStyle(.roundedBorder)
                    TextField("Topic (e.g., State, Storage, Perf)", text: $topic)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 170)
                    Picker("Status", selection: $status) {
                        ForEach(RnDStatus.allCases) { st in
                            Text(st.rawValue).tag(st)
                        }
                    }
                    .frame(width: 165)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Hypothesis / Problem Statement").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    TextEditor(text: $hypothesis)
                        .font(.callout)
                        .frame(height: 54)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Findings & Benchmarks").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    TextEditor(text: $findings)
                        .font(.callout)
                        .frame(height: 70)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
                }

                HStack(spacing: 10) {
                    TextField("Decision / Recommendation (e.g., Adopt Drift with sqlite3_flutter_libs)", text: $decision)
                        .textFieldStyle(.roundedBorder)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Reference Links (one URL per line)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    TextEditor(text: $refsText)
                        .font(.system(.caption, design: .monospaced))
                        .frame(height: 46)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
                }

                HStack {
                    Spacer()
                    Button("Cancel") { resetForm() }
                    Button(editingID == nil ? "Save R&D Note" : "Update R&D Note") {
                        saveForm()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(6)
        }
    }

    private func rndEntryCard(_ entry: RnDEntry) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: entry.status.icon)
                        .foregroundStyle(entry.status.color)
                        .padding(.top, 2)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(entry.title).font(.headline)
                            Text(entry.topic)
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color.secondary.opacity(0.15), in: Capsule())
                        }
                        Text("Updated \(entry.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Menu {
                        ForEach(RnDStatus.allCases) { st in
                            Button {
                                pmStore.updateRnDStatus(entry.id, status: st)
                            } label: {
                                Label(st.rawValue, systemImage: st.icon)
                            }
                        }
                    } label: {
                        Text(entry.status.rawValue)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(entry.status.color.opacity(0.15), in: Capsule())
                            .foregroundStyle(entry.status.color)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }

                if !entry.hypothesis.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("HYPOTHESIS").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                        Text(entry.hypothesis).font(.callout)
                    }
                }

                if !entry.findings.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("FINDINGS & BENCHMARKS").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                        Text(entry.findings).font(.callout)
                    }
                }

                if !entry.decision.isEmpty {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                        Text("Decision: \(entry.decision)")
                            .font(.callout.weight(.medium))
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                }

                if !entry.referenceLinks.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("REFERENCES").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                        ForEach(entry.referenceLinks, id: \.self) { urlStr in
                            Button {
                                openExternalURL(urlStr)
                            } label: {
                                Label(urlStr, systemImage: "link")
                                    .font(.caption)
                                    .lineLimit(1)
                            }
                            .buttonStyle(.link)
                        }
                    }
                }

                Divider()

                HStack(spacing: 8) {
                    Button {
                        pmStore.convertRnDToTask(entry)
                    } label: {
                        Label("Convert to Task", systemImage: "checklist")
                    }
                    .controlSize(.small)

                    Button {
                        copyToClipboard(pmStore.markdown(for: entry))
                        pmStore.statusMessage = "Copied R&D Markdown to clipboard."
                    } label: {
                        Label("Copy MD", systemImage: "doc.on.doc")
                    }
                    .controlSize(.small)

                    Button {
                        let slug = entry.title.lowercased().replacingOccurrences(of: " ", with: "-")
                        pmStore.exportMarkdownToFile(
                            markdown: pmStore.markdown(for: entry),
                            suggestedName: "rnd-\(slug).md",
                            projectPath: projectPath
                        )
                    } label: {
                        Label("Export .md", systemImage: "square.and.arrow.up")
                    }
                    .controlSize(.small)

                    Spacer()

                    Button("Edit") {
                        loadForEditing(entry)
                    }
                    .controlSize(.small)

                    Button(role: .destructive) {
                        pmStore.deleteRnDEntry(entry.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(6)
        }
    }

    private func loadForEditing(_ entry: RnDEntry) {
        editingID = entry.id
        title = entry.title
        topic = entry.topic
        status = entry.status
        hypothesis = entry.hypothesis
        findings = entry.findings
        decision = entry.decision
        refsText = entry.referenceLinks.joined(separator: "\n")
        showForm = true
    }

    private func saveForm() {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return }
        let refs = refsText
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if let editingID {
            pmStore.updateRnDEntry(RnDEntry(
                id: editingID,
                projectPath: projectPath,
                title: cleanTitle,
                topic: topic.isEmpty ? "Architecture" : topic,
                status: status,
                hypothesis: hypothesis.trimmingCharacters(in: .whitespacesAndNewlines),
                findings: findings.trimmingCharacters(in: .whitespacesAndNewlines),
                decision: decision.trimmingCharacters(in: .whitespacesAndNewlines),
                referenceLinks: refs,
                updatedAt: Date()
            ))
        } else {
            pmStore.addRnDEntry(RnDEntry(
                projectPath: projectPath,
                title: cleanTitle,
                topic: topic.isEmpty ? "Architecture" : topic,
                status: status,
                hypothesis: hypothesis.trimmingCharacters(in: .whitespacesAndNewlines),
                findings: findings.trimmingCharacters(in: .whitespacesAndNewlines),
                decision: decision.trimmingCharacters(in: .whitespacesAndNewlines),
                referenceLinks: refs
            ))
        }
        resetForm()
    }

    private func resetForm() {
        editingID = nil
        title = ""
        topic = "Architecture"
        status = .exploring
        hypothesis = ""
        findings = ""
        decision = ""
        refsText = ""
        showForm = false
    }
}

// MARK: - Meeting Notes Hub

struct ProjectMeetingsView: View {
    @ObservedObject var pmStore: ProjectManagementStore
    let projectPath: String

    @State private var searchText = ""
    @State private var typeFilter: MeetingType? = nil
    @State private var showForm = false

    @State private var title = ""
    @State private var meetingType: MeetingType = .standup
    @State private var date = Date()
    @State private var attendees = ""
    @State private var notes = ""
    @State private var decisions = ""
    @State private var draftActionTitle = ""
    @State private var draftActionOwner = ""
    @State private var draftActionItems: [MeetingActionItem] = []

    private var meetings: [MeetingNote] {
        pmStore.meetings(for: projectPath).filter { m in
            let typeOK = typeFilter == nil || m.meetingType == typeFilter
            let qOK = searchText.isEmpty
                || m.title.localizedCaseInsensitiveContains(searchText)
                || m.attendees.localizedCaseInsensitiveContains(searchText)
                || m.notes.localizedCaseInsensitiveContains(searchText)
                || m.decisions.localizedCaseInsensitiveContains(searchText)
            return typeOK && qOK
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    TextField("Search meetings...", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 220)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            FilterPill(title: "All", isSelected: typeFilter == nil) { typeFilter = nil }
                            ForEach(MeetingType.allCases) { t in
                                FilterPill(title: t.rawValue, isSelected: typeFilter == t) {
                                    typeFilter = (typeFilter == t) ? nil : t
                                }
                            }
                        }
                    }

                    Button {
                        showForm.toggle()
                    } label: {
                        Label(showForm ? "Close Form" : "New Meeting", systemImage: showForm ? "xmark" : "plus")
                    }
                    .buttonStyle(.borderedProminent)
                }

                if showForm {
                    meetingFormCard
                }

                if !pmStore.statusMessage.isEmpty {
                    Text(pmStore.statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if meetings.isEmpty {
                    GroupBox {
                        VStack(spacing: 8) {
                            Image(systemName: "person.2.wave.2")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                            Text("No meeting notes recorded yet.")
                                .font(.callout.weight(.medium))
                            Text("Capture standups, sprint planning, architecture reviews, and client feedback — then turn action items directly into tasks.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 460)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(20)
                    }
                } else {
                    ForEach(meetings) { meeting in
                        meetingCard(meeting)
                    }
                }
            }
            .padding(18)
        }
    }

    private var meetingFormCard: some View {
        GroupBox("Record Meeting Notes") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    TextField("Meeting title (e.g., Sprint 4 Kickoff / Client Demo)", text: $title)
                        .textFieldStyle(.roundedBorder)
                    Picker("Type", selection: $meetingType) {
                        ForEach(MeetingType.allCases) { t in
                            Text(t.rawValue).tag(t)
                        }
                    }
                    .frame(width: 170)
                    DatePicker("Date", selection: $date, displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden()
                }

                TextField("Attendees (e.g., Ismail, Backend Lead, Client PM)", text: $attendees)
                    .textFieldStyle(.roundedBorder)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Discussion Notes").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    TextEditor(text: $notes)
                        .font(.callout)
                        .frame(height: 68)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
                }

                TextField("Key Decisions (optional)", text: $decisions)
                    .textFieldStyle(.roundedBorder)

                // Dynamic Action Items Builder
                VStack(alignment: .leading, spacing: 6) {
                    Text("Action Items").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        TextField("Action item title", text: $draftActionTitle)
                            .textFieldStyle(.roundedBorder)
                        TextField("Owner (optional)", text: $draftActionOwner)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 140)
                        Button("Add Item") {
                            let clean = draftActionTitle.trimmingCharacters(in: .whitespaces)
                            guard !clean.isEmpty else { return }
                            draftActionItems.append(MeetingActionItem(
                                title: clean,
                                owner: draftActionOwner.trimmingCharacters(in: .whitespaces)
                            ))
                            draftActionTitle = ""
                            draftActionOwner = ""
                        }
                    }

                    ForEach(draftActionItems) { item in
                        HStack(spacing: 6) {
                            Image(systemName: "circle")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(item.title).font(.caption)
                            if !item.owner.isEmpty {
                                Text("@\(item.owner)").font(.caption2).foregroundStyle(.blue)
                            }
                            Spacer()
                            Button {
                                draftActionItems.removeAll { $0.id == item.id }
                            } label: {
                                Image(systemName: "xmark.circle").font(.caption)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }

                HStack {
                    Spacer()
                    Button("Cancel") { resetForm() }
                    Button("Save Meeting") {
                        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !cleanTitle.isEmpty else { return }
                        var items = draftActionItems
                        let trailing = draftActionTitle.trimmingCharacters(in: .whitespaces)
                        if !trailing.isEmpty {
                            items.append(MeetingActionItem(title: trailing, owner: draftActionOwner.trimmingCharacters(in: .whitespaces)))
                        }
                        pmStore.addMeetingNote(MeetingNote(
                            projectPath: projectPath,
                            title: cleanTitle,
                            meetingType: meetingType,
                            date: date,
                            attendees: attendees.trimmingCharacters(in: .whitespaces),
                            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
                            decisions: decisions.trimmingCharacters(in: .whitespacesAndNewlines),
                            actionItems: items
                        ))
                        resetForm()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(6)
        }
    }

    private func meetingCard(_ meeting: MeetingNote) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: meeting.meetingType.icon)
                        .foregroundStyle(meeting.meetingType.color)
                        .padding(.top, 2)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(meeting.title).font(.headline)
                            Text(meeting.meetingType.rawValue)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(meeting.meetingType.color.opacity(0.15), in: Capsule())
                                .foregroundStyle(meeting.meetingType.color)
                        }
                        HStack(spacing: 8) {
                            Text(meeting.date.formatted(date: .abbreviated, time: .shortened))
                            if !meeting.attendees.isEmpty {
                                Text("· Attendees: \(meeting.attendees)")
                            }
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }

                    Spacer()
                }

                if !meeting.notes.isEmpty {
                    Text(meeting.notes).font(.callout)
                }

                if !meeting.decisions.isEmpty {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.teal)
                        Text("Decisions: \(meeting.decisions)").font(.callout.weight(.medium))
                    }
                    .padding(7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.teal.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                }

                if !meeting.actionItems.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("ACTION ITEMS").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                        ForEach(meeting.actionItems) { item in
                            HStack(spacing: 8) {
                                Image(systemName: item.convertedToTask ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(item.convertedToTask ? .green : .secondary)
                                Text(item.title)
                                    .font(.callout)
                                if !item.owner.isEmpty {
                                    Text("@\(item.owner)")
                                        .font(.caption2)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.blue.opacity(0.12), in: Capsule())
                                        .foregroundStyle(.blue)
                                }
                                Spacer()
                                if item.convertedToTask {
                                    Text("Task Created")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.green)
                                } else {
                                    Button("Create Task") {
                                        pmStore.convertActionItemToTask(meetingID: meeting.id, itemID: item.id)
                                    }
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                    .padding(8)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                }

                Divider()

                HStack(spacing: 8) {
                    Button {
                        copyToClipboard(pmStore.markdown(for: meeting))
                        pmStore.statusMessage = "Copied Meeting Notes Markdown to clipboard."
                    } label: {
                        Label("Copy MD", systemImage: "doc.on.doc")
                    }
                    .controlSize(.small)

                    Button {
                        let slug = meeting.title.lowercased().replacingOccurrences(of: " ", with: "-")
                        pmStore.exportMarkdownToFile(
                            markdown: pmStore.markdown(for: meeting),
                            suggestedName: "meeting-\(slug).md",
                            projectPath: projectPath
                        )
                    } label: {
                        Label("Export .md", systemImage: "square.and.arrow.up")
                    }
                    .controlSize(.small)

                    Spacer()

                    Button(role: .destructive) {
                        pmStore.deleteMeetingNote(meeting.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(6)
        }
    }

    private func resetForm() {
        title = ""
        meetingType = .standup
        date = Date()
        attendees = ""
        notes = ""
        decisions = ""
        draftActionTitle = ""
        draftActionOwner = ""
        draftActionItems = []
        showForm = false
    }
}
