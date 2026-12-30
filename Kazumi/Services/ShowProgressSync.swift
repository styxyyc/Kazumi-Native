import Foundation
import KazumiCore

struct ShowProgressPreview: Identifiable, Sendable {
    let id = UUID()
    let plan: ShowProgressComparison
    fileprivate let snapshot: WebDAVSnapshot
    fileprivate let connectionID: UUID

    var exists: Bool { snapshot.exists }
    var canWrite: Bool { snapshot.canWrite }
}

extension AppModel {
    func readShowProgress(_ show: Show) async throws -> ShowProgressPreview {
        guard show.id > 0 else { throw MediaError.message("只能同步公开作品的观看进度。") }
        guard let id = services.davConnectionID, let store = services.webDAV else {
            throw MediaError.message("请先连接 WebDAV。")
        }
        try checkProgressConnection(id)
        let snapshot = try await store.read()
        try checkProgressConnection(id)
        let plan = try ShowProgressComparison(show: show, local: library, remote: snapshot.library)
        return ShowProgressPreview(plan: plan, snapshot: snapshot, connectionID: id)
    }

    func applyShowProgress(_ preview: ShowProgressPreview, publish: Bool) async throws {
        try checkProgressConnection(preview.connectionID)
        let plan = preview.plan
        let sending = publish && plan.sendCount > 0
        if sending {
            guard preview.canWrite, let store = services.webDAV else {
                throw MediaError.message("服务器未提供可核对的文件版本，只允许读取。")
            }
            let remote = try plan.remoteResult(current: library)
            try await store.write(remote, replacing: preview.snapshot)
        }

        // The PUT may have suspended while this device saved another episode.
        // Recheck this show's marks and merge into the latest local library.
        do {
            if sending { try checkProgressConnection(preview.connectionID) }
            let local = try plan.localResult(current: library)
            if plan.receiveCount > 0 { try await replaceLibrary(local) }
        } catch {
            guard sending else { throw error }
            throw MediaError.message("WebDAV 已保存本次上传的进度，本机保留原有记录。" + readableError(error))
        }
    }

    private func checkProgressConnection(_ id: UUID) throws {
        try Task.checkCancellation()
        guard services.davConnectionID == id else {
            throw MediaError.message("WebDAV 连接已更改，请重新读取本作进度。")
        }
        guard canSyncLibrary else { throw MediaError.message("媒体库无法保存，请先恢复数据。") }
    }
}
