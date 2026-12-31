import Foundation
import Darwin

/// Validates a private snapshot and installs exactly those bytes after protecting external edits.
enum ConfigurationStore {
    static func replace(
        data: Data,
        configURL: URL,
        backupName: String,
        expectedOriginal: Data? = nil,
        validate: (URL) throws -> Void
    ) throws {
        guard backupName == (backupName as NSString).lastPathComponent,
              !backupName.isEmpty, backupName != ".", backupName != "..",
              backupName != configURL.lastPathComponent else {
            throw PortSettingsError(message: "无效的配置备份文件名。")
        }
        let original = try existingData(at: configURL)
        if let expectedOriginal, original != expectedOriginal {
            throw configurationChanged()
        }

        let manager = FileManager.default
        let directory = configURL.deletingLastPathComponent()
        let staging = directory.appendingPathComponent(".config-validation-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: staging) }

        let candidateURL = staging.appendingPathComponent("candidate.json")
        try writePrivate(data, to: candidateURL)
        try validate(candidateURL)
        // A validator must not be able to change which bytes are ultimately installed.
        guard try Data(contentsOf: candidateURL) == data else {
            throw PortSettingsError(message: "待导入的配置在校验期间发生变化，原配置未修改。")
        }
        guard try existingData(at: configURL) == original else { throw configurationChanged() }

        if let original {
            let backupCandidate = staging.appendingPathComponent("backup.json")
            try writePrivate(original, to: backupCandidate)
            try install(backupCandidate, at: directory.appendingPathComponent(backupName))
        }
        guard try existingData(at: configURL) == original else { throw configurationChanged() }
        // The replacement already has mode 0600 before it becomes visible at the final path.
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: candidateURL.path)
        try install(candidateURL, at: configURL)
    }

    private static func existingData(at url: URL) throws -> Data? {
        do { return try Data(contentsOf: url) }
        catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
            return nil
        }
    }

    private static func writePrivate(_ data: Data, to url: URL) throws {
        // The enclosing staging directory is 0700 even before file permissions are applied.
        try data.write(to: url, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private static func install(_ source: URL, at target: URL) throws {
        // Both paths are on the same filesystem; rename preserves mode and is atomic.
        let result = source.withUnsafeFileSystemRepresentation { sourcePath in
            target.withUnsafeFileSystemRepresentation { targetPath in
                Darwin.rename(sourcePath!, targetPath!)
            }
        }
        guard result == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: target.path])
        }
    }

    private static func configurationChanged() -> PortSettingsError {
        PortSettingsError(message: "配置在校验期间被其他程序修改。未保存更改，请重试。")
    }
}
