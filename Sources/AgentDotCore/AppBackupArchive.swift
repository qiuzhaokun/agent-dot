import Foundation

/// 旧版本 App 的备份归档。
/// 不再把旧 App 以 `.app` / `.app.backup` 形式留在磁盘上，
/// 否则 Spotlight / Launchpad / 第三方启动器仍可能把它当成第二个 AgentDot。
public enum AppBackupArchive {
    /// 把 app 打包成 zip；失败时清理残留文件并返回 false。
    @discardableResult
    public static func createZip(appURL: URL, zipURL: URL) -> Bool {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: zipURL)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = [
            "-c", "-k", "--sequesterRsrc", "--keepParent",
            appURL.path, zipURL.path
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return false
        }
        process.waitUntilExit()

        guard process.terminationStatus == 0,
              fileManager.fileExists(atPath: zipURL.path) else {
            try? fileManager.removeItem(at: zipURL)
            return false
        }
        return true
    }
}
