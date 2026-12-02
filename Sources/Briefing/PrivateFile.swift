// Author: JunyoungJung · 2026-12-02
import Foundation

/// 사용자만 열 수 있는 파일 쓰기(파일 0600, 폴더 0700, 백업 제외). 임시 파일에 쓴 뒤 rename 한
/// 번으로 바꾸므로 중간에 죽어도 반쪽짜리 파일이 남지 않는다. 감시 커서와 메모리가 쓴다.
enum PrivateFile {
    static func write(_ data: Data, to url: URL) throws {
        let fileManager = FileManager.default
        let directory = url.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let temporary = directory.appending(path: ".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        defer { try? fileManager.removeItem(at: temporary) }
        // 처음부터 0600으로 만들어, 다른 사용자가 열 수 있는 순간이 없게 한다. open(2)는 umask를
        // 적용하므로 모드를 다시 정한다.
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        guard fchmod(descriptor, 0o600) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        try handle.write(contentsOf: data)
        try handle.close()
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var backupExcluded = temporary
        try backupExcluded.setResourceValues(values)
        guard rename(temporary.path, url.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
