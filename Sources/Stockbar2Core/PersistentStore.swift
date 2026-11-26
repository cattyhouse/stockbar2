import Foundation

/// 持久化通用常量与目录准备（finding 3/7）。
public enum PersistentLimits {
    public static let maxConfigBytes = 64 * 1024
    public static let maxWatches = 100

    /// 返回应用配置目录，并确保 0700 权限。失败抛 ConfigError。
    public static func configDirectory() throws -> URL {
        let fm = FileManager.default
        let dir = fm.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/stockbar2", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            } catch {
                throw ConfigError.writeFailed(error.localizedDescription)
            }
        }
        do {
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        } catch {
            throw ConfigError.permissionDenied(dir.path)
        }
        return dir
    }

    /// 读取文件并校验大小；区分 missing / tooLarge / corrupt。
    public static func readData(at url: URL) throws -> Data {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { throw ConfigError.missing }
        let attrs = try? fm.attributesOfItem(atPath: url.path)
        if let size = attrs?[.size] as? NSNumber, size.intValue > maxConfigBytes {
            throw ConfigError.tooLarge(size.intValue)
        }
        do {
            return try Data(contentsOf: url)
        } catch {
            throw ConfigError.corrupt
        }
    }

    /// 原子写 + 0600 权限。失败抛 ConfigError。
    public static func writeData(_ data: Data, to url: URL) throws {
        guard data.count <= maxConfigBytes else { throw ConfigError.tooLarge(data.count) }
        do {
            try data.write(to: url, options: [.atomic])
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            throw ConfigError.writeFailed(error.localizedDescription)
        }
    }
}
