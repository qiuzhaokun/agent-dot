import Foundation
import AppKit
import AgentDotCore

enum AppInstallerError: Error, CustomStringConvertible {
    case newerVersionInstalled(String)
    case sameVersionInstalled(String)

    var description: String {
        switch self {
        case .newerVersionInstalled(let version):
            return "~/Applications 已安装更新的 \(version)，请直接打开它，避免降级"
        case .sameVersionInstalled(let version):
            return "~/Applications 已安装相同版本 \(version)，请直接打开它"
        }
    }
}

enum AppInstaller {
    static var userApplicationsTarget: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications/AgentDot.app")
    }

    static var backupsDirectory: URL {
        AgentDotPaths.stateDirectory
            .appendingPathComponent("Backups", isDirectory: true)
    }

    static func shouldOfferInstall(bundleURL: URL = Bundle.main.bundleURL) -> Bool {
        guard bundleURL.pathExtension == "app" else { return false }
        guard !isInsideUserApplications(bundleURL) else { return false }

        guard let targetVersion = appVersion(at: userApplicationsTarget),
              let runningVersion = appVersion(at: bundleURL),
              let target = SemanticVersion(targetVersion),
              let running = SemanticVersion(runningVersion) else {
            return true
        }
        // 已经装了相同或更新的版本时，不要再用当前副本覆盖，避免降级和重复备份。
        return target < running
    }

    static func installToUserApplications() throws -> URL {
        let fileManager = FileManager.default
        let target = userApplicationsTarget
        let parent = target.deletingLastPathComponent()
        try fileManager.createDirectory(
            at: parent,
            withIntermediateDirectories: true
        )
        cleanupLegacyBackups()

        let runningVersion = appVersion(at: Bundle.main.bundleURL)
        if let targetVersion = appVersion(at: target),
           let runningVersion {
            if let target = SemanticVersion(targetVersion),
               let running = SemanticVersion(runningVersion) {
                if target > running {
                    throw AppInstallerError.newerVersionInstalled(targetVersion)
                }
                if target == running {
                    throw AppInstallerError.sameVersionInstalled(targetVersion)
                }
            } else if targetVersion == runningVersion {
                throw AppInstallerError.sameVersionInstalled(targetVersion)
            }
        }

        var pendingBackup: (app: URL, zip: URL)?
        if fileManager.fileExists(atPath: target.path) {
            let backups = backupsDirectory
            try fileManager.createDirectory(
                at: backups,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            let version = appVersion(at: target) ?? "unknown"
            let baseName = "AgentDot-\(version)-\(Int(Date().timeIntervalSince1970))"
            let temporary = backups.appendingPathComponent(".\(baseName).app")
            let zip = backups.appendingPathComponent("\(baseName).zip")
            try? fileManager.removeItem(at: temporary)
            try? fileManager.removeItem(at: zip)
            try fileManager.moveItem(at: target, to: temporary)
            pendingBackup = (temporary, zip)
        }

        do {
            try fileManager.copyItem(at: Bundle.main.bundleURL, to: target)
        } catch {
            if let pendingBackup {
                try? fileManager.moveItem(at: pendingBackup.app, to: target)
            }
            throw error
        }
        if let pendingBackup {
            AppBackupArchive.createZip(appURL: pendingBackup.app, zipURL: pendingBackup.zip)
            try? fileManager.removeItem(at: pendingBackup.app)
        }
        removeQuarantine(at: target)
        return target
    }

    /// 把历史遗留的 App 备份迁移成 zip 归档。
    /// 不再在磁盘上保留 `.app` / `.app.backup`，避免被 Spotlight/Launchpad
    /// 或第三方启动器识别成第二个 AgentDot。
    static func cleanupLegacyBackups() {
        let fileManager = FileManager.default
        let backups = backupsDirectory
        try? fileManager.createDirectory(
            at: backups,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        let appsParent = userApplicationsTarget.deletingLastPathComponent()
        let appItems = (try? fileManager.contentsOfDirectory(
            at: appsParent,
            includingPropertiesForKeys: nil
        )) ?? []
        for url in appItems
        where url.lastPathComponent.hasPrefix("AgentDot.previous-")
            && url.pathExtension == "app" {
            archiveLegacyBackup(url, in: backups)
        }

        let backupItems = (try? fileManager.contentsOfDirectory(
            at: backups,
            includingPropertiesForKeys: nil
        )) ?? []
        for url in backupItems {
            let name = url.lastPathComponent
            if name.hasPrefix(".AgentDot-") && url.pathExtension == "app" {
                // 更新中途崩溃留下的隐藏临时副本。
                try? fileManager.removeItem(at: url)
            } else if url.pathExtension == "app"
                || name.hasSuffix(".app.backup") {
                archiveLegacyBackup(url, in: backups)
            }
        }
    }

    /// 清理解压更新包留下的 App 副本（现在解压到隐藏目录，旧版本用的是 Extracted）。
    static func cleanupLegacyUpdateExtractions() {
        let fileManager = FileManager.default
        let updates = AgentDotPaths.stateDirectory
            .appendingPathComponent("Updates", isDirectory: true)
        let items = (try? fileManager.contentsOfDirectory(
            at: updates,
            includingPropertiesForKeys: nil
        )) ?? []
        for item in items {
            try? fileManager.removeItem(
                at: item.appendingPathComponent("Extracted", isDirectory: true)
            )
            try? fileManager.removeItem(
                at: item.appendingPathComponent(".Extracted", isDirectory: true)
            )
        }
    }

    private static func archiveLegacyBackup(_ url: URL, in backups: URL) {
        let name = url.lastPathComponent
        let baseName: String
        if name.hasSuffix(".app.backup") {
            baseName = String(name.dropLast(".app.backup".count))
        } else if name.hasSuffix(".app") {
            baseName = String(name.dropLast(".app".count))
        } else {
            baseName = name
        }
        let zip = backups.appendingPathComponent("\(baseName).zip")
        AppBackupArchive.createZip(appURL: url, zipURL: zip)
        try? FileManager.default.removeItem(at: url)
    }

    static func removeQuarantine(at url: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        process.arguments = ["-dr", "com.apple.quarantine", url.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }

    static func relaunch(_ url: URL) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(
            at: url,
            configuration: configuration
        ) { _, _ in }
    }

    private static func appVersion(at url: URL) -> String? {
        let plist = url.appendingPathComponent("Contents/Info.plist")
        let info = NSDictionary(contentsOf: plist)
        return info?["CFBundleShortVersionString"] as? String
    }

    private static func isInsideUserApplications(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser
            .standardizedFileURL.path
        return path.hasPrefix(home + "/Applications/")
    }
}
