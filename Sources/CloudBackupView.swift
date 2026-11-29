import AppKit
import SwiftUI

struct CloudBackupSectionView: View {
    @ObservedObject var pmStore: ProjectManagementStore
    let projectPath: String

    @State private var config = CloudBackupConfig()
    @State private var creds = CloudBackupCredentials()
    @State private var loaded = false

    @State private var encryptCloud = true
    @State private var cloudPassword = ""

    @State private var restoreTarget: RemoteCloudObject? = nil
    @State private var restorePassword = ""
    @State private var restoreWorkspaceToo = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GroupBox("Free Cloud Hosting & Encrypted Backup (Cloudflare R2 / GitHub Vault / B2)") {
                VStack(alignment: .leading, spacing: 12) {
                    // Provider Picker + Quick Open Console
                    HStack(spacing: 10) {
                        Picker("Cloud Provider", selection: $config.provider) {
                            ForEach(CloudBackupProvider.allCases) { prov in
                                Label(prov.rawValue, systemImage: prov.icon).tag(prov)
                            }
                        }
                        .frame(maxWidth: 320)

                        Spacer()

                        if config.provider == .cloudflareR2 {
                            Button("Open Cloudflare R2") {
                                openExternalURL("https://dash.cloudflare.com/?to=/:account/r2/overview")
                            }
                            .controlSize(.small)
                        } else if config.provider == .backblazeB2 {
                            Button("Open Backblaze B2") {
                                openExternalURL("https://secure.backblaze.com/b2_buckets.htm")
                            }
                            .controlSize(.small)
                        } else if config.provider == .githubPrivate && !config.githubRepo.isEmpty {
                            Button("Open Vault Repo") {
                                openExternalURL("https://github.com/\(config.githubRepo)")
                            }
                            .controlSize(.small)
                        }
                    }

                    providerInfoBanner

                    Divider()

                    // Provider-Specific Fields
                    if config.provider == .githubPrivate {
                        githubConfigFields
                    } else {
                        s3ConfigFields
                    }

                    Divider()

                    // Backup Scope & Encryption
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 16) {
                            Toggle("Include PM Workspace (Tasks, R&D, Meetings, Links, Logs)", isOn: $config.includeWorkspaceData)
                            Toggle("Include Project Secret Files (\(pmStore.scannedSecrets.count))", isOn: $config.includeProjectSecrets)
                        }
                        .font(.callout)

                        HStack(spacing: 10) {
                            Toggle(
                                config.provider == .githubPrivate
                                    ? "AES-256 Encryption (Required for GitHub)"
                                    : "Encrypt archive with AES-256 password (Recommended)",
                                isOn: config.provider == .githubPrivate ? .constant(true) : $encryptCloud
                            )
                            .disabled(config.provider == .githubPrivate)

                            if encryptCloud || config.provider == .githubPrivate {
                                SecureField("Encryption password", text: $cloudPassword)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 220)
                            }
                        }
                    }

                    // Action Buttons
                    HStack(spacing: 10) {
                        Button("Save Settings") {
                            pmStore.saveCloudSettings(config: config, credentials: creds)
                        }

                        Button {
                            pmStore.saveCloudSettings(config: config, credentials: creds)
                            pmStore.testCloudConnection()
                        } label: {
                            Label("Test & List", systemImage: "antenna.radiowaves.left.and.right")
                        }
                        .disabled(pmStore.cloudIsBusy)

                        Spacer()

                        Button {
                            pmStore.saveCloudSettings(config: config, credentials: creds)
                            let useEncryption = encryptCloud || config.provider == .githubPrivate
                            pmStore.backupToCloud(
                                projectPath: projectPath,
                                password: useEncryption ? cloudPassword : nil
                            )
                        } label: {
                            Label(
                                pmStore.cloudIsBusy ? "Uploading..." : "Backup to \(config.provider.shortName)",
                                systemImage: "icloud.and.arrow.up.fill"
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(
                            pmStore.cloudIsBusy
                            || (!config.includeWorkspaceData && !config.includeProjectSecrets)
                            || ((encryptCloud || config.provider == .githubPrivate) && cloudPassword.isEmpty)
                        )
                    }

                    if !pmStore.cloudStatusMessage.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: pmStore.cloudStatusMessage.lowercased().contains("fail") || pmStore.cloudStatusMessage.lowercased().contains("error") || pmStore.cloudStatusMessage.lowercased().contains("refused")
                                  ? "exclamationmark.triangle.fill" : "info.circle.fill")
                                .foregroundStyle(pmStore.cloudStatusMessage.lowercased().contains("fail") ? .orange : .blue)
                            Text(pmStore.cloudStatusMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(6)
            }

            // Remote Cloud Snapshots
            GroupBox("Remote Cloud Backups (\(pmStore.remoteCloudBackups.count))") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Snapshots currently hosted in \(config.provider.shortName). Download & restore secrets or your entire PM workspace onto any Mac.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Refresh List") {
                            pmStore.saveCloudSettings(config: config, credentials: creds)
                            pmStore.refreshCloudBackupsList()
                        }
                        .controlSize(.small)
                        .disabled(pmStore.cloudIsBusy)
                    }

                    if pmStore.remoteCloudBackups.isEmpty {
                        Text("No remote backups loaded yet. Click 'Test & List' or upload your first backup above.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                    } else {
                        ForEach(pmStore.remoteCloudBackups.prefix(20)) { obj in
                            HStack(spacing: 10) {
                                Image(systemName: obj.key.hasSuffix(".enc") ? "lock.icloud.fill" : "icloud.fill")
                                    .foregroundStyle(obj.key.hasSuffix(".enc") ? .purple : .blue)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(obj.key)
                                        .font(.system(.callout, design: .monospaced))
                                        .lineLimit(1)
                                    Text("\(ByteCountFormatter.string(fromByteCount: obj.sizeBytes, countStyle: .file)) · \(obj.lastModified) · \(obj.bucketOrRepo)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Restore...") {
                                    restorePassword = cloudPassword
                                    restoreWorkspaceToo = true
                                    restoreTarget = obj
                                }
                                .controlSize(.small)
                                .disabled(pmStore.cloudIsBusy)
                            }
                            Divider()
                        }
                    }
                }
                .padding(6)
            }

            // Local Cloud Upload Log
            if !pmStore.data.cloudBackupRecords.isEmpty {
                GroupBox("Recent Cloud Upload History (\(pmStore.data.cloudBackupRecords.count))") {
                    VStack(spacing: 6) {
                        ForEach(pmStore.data.cloudBackupRecords.prefix(8)) { rec in
                            HStack(spacing: 8) {
                                Image(systemName: rec.provider.icon)
                                    .foregroundStyle(.teal)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("\(rec.projectName) → \(rec.provider.shortName) (\(rec.bucketOrRepo))")
                                        .font(.caption.weight(.semibold))
                                    Text("\(rec.remoteKey) · \(rec.fileCount) item(s) · \(ByteCountFormatter.string(fromByteCount: rec.totalBytes, countStyle: .file))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Text(rec.createdAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Divider()
                        }
                    }
                    .padding(6)
                }
            }
        }
        .onAppear {
            if !loaded {
                config = pmStore.data.cloudConfig
                creds = pmStore.cloudCredentials
                loaded = true
            }
        }
        .sheet(item: $restoreTarget) { obj in
            cloudRestoreSheet(object: obj)
        }
    }

    // MARK: - Subviews

    private var providerInfoBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: config.provider.icon)
                .foregroundStyle(Color.accentColor)
            Group {
                switch config.provider {
                case .cloudflareR2:
                    Text("Cloudflare R2 Free Tier: 10 GB storage/month, 1M writes & 10M reads, $0 egress. Create a bucket + R2 API Token (Object Read & Write) in Cloudflare Dashboard.")
                case .githubPrivate:
                    Text("GitHub Private Vault: 100% free unlimited private repos using your authenticated `gh` CLI" + (pmStore.detectedGitHubUser.isEmpty ? "" : " (signed in as @\(pmStore.detectedGitHubUser))") + ". Archives are always AES-256 encrypted before upload.")
                case .backblazeB2:
                    Text("Backblaze B2 Free Tier: 10 GB storage free, S3-compatible API. Create an Application Key and enter your bucket's S3 Endpoint URL.")
                case .customS3:
                    Text("Connect any S3-compatible free/self-hosted object storage (MinIO, Storj, Garage, Supabase S3) using native AWS SigV4 signing.")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }

    private var githubConfigFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                TextField("Private Repo (e.g., Ismail554/flutterpulse-backup-vault)", text: $config.githubRepo)
                    .textFieldStyle(.roundedBorder)
                TextField("Branch", text: $config.githubBranch)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 90)
                TextField("Folder Prefix", text: $config.keyPrefix)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 120)
                Button("Create / Verify Private Vault") {
                    pmStore.saveCloudSettings(config: config, credentials: creds)
                    pmStore.ensureGitHubPrivateVault()
                }
                .disabled(pmStore.cloudIsBusy || config.githubRepo.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Text("Safety guarantee: FlutterPulse verifies the repository is PRIVATE and refuses unencrypted uploads.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var s3ConfigFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if config.provider == .cloudflareR2 {
                    TextField("Cloudflare Account ID", text: $config.accountID)
                        .textFieldStyle(.roundedBorder)
                } else {
                    TextField("S3 Endpoint URL (https://...)", text: $config.customEndpoint)
                        .textFieldStyle(.roundedBorder)
                }
                TextField("Bucket Name", text: $config.bucketName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
                TextField("Prefix", text: $config.keyPrefix)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 110)
            }

            HStack(spacing: 10) {
                TextField("Access Key ID", text: $creds.accessKeyID)
                    .textFieldStyle(.roundedBorder)
                SecureField("Secret Access Key", text: $creds.secretAccessKey)
                    .textFieldStyle(.roundedBorder)
                if config.provider != .cloudflareR2 {
                    TextField("Region (e.g. us-west-004)", text: $config.region)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 150)
                }
            }

            if config.provider == .cloudflareR2 && !config.resolvedEndpointURL.isEmpty {
                Text("Endpoint: \(config.resolvedEndpointURL)/\(config.bucketName) · Credentials saved locally (chmod 600), excluded from backups.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text("Credentials are stored locally in a restricted chmod-600 file and never included in backups.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func cloudRestoreSheet(object: RemoteCloudObject) -> some View {
        let needsPassword = object.key.hasSuffix(".enc")
        return VStack(alignment: .leading, spacing: 14) {
            Text("Restore from \(object.provider.shortName)")
                .font(.headline)
            Text(object.key)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)

            if needsPassword {
                SecureField("Decryption password", text: $restorePassword)
                    .textFieldStyle(.roundedBorder)
            }

            Toggle("Also restore PM Workspace data (Tasks, R&D, Meetings, Links, Logs)", isOn: $restoreWorkspaceToo)
                .font(.callout)

            Text("Secret files inside the backup will be restored to: \(projectPath)")
                .font(.caption2)
                .foregroundStyle(.secondary)

            HStack {
                Spacer()
                Button("Cancel") { restoreTarget = nil }
                Button("Download & Restore") {
                    let target = object
                    let pw = restorePassword
                    let ws = restoreWorkspaceToo
                    restoreTarget = nil
                    pmStore.restoreFromCloud(
                        object: target,
                        targetProjectPath: projectPath,
                        password: needsPassword ? pw : nil,
                        restoreWorkspace: ws
                    )
                }
                .buttonStyle(.borderedProminent)
                .disabled(needsPassword && restorePassword.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}
