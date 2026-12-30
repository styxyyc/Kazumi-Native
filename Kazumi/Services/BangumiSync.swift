import Foundation
import KazumiCore
import Observation

/// One coordinator per local library. The server token stays with Integrations.
/// A cancelled request can never publish results into another account.
@MainActor @Observable
final class BangumiSync {
    private(set) var journal = TrackingJournal(accountID: 0)
    private(set) var busy = false
    private(set) var issue: String?
    private(set) var status = ""
    private(set) var unavailableCount = 0
    var enabled: Bool { journal.enabled && profile?.id == journal.accountID }
    var episodes: Bool { enabled && journal.episodes }
    var accountID: Int? { profile?.id }

    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var client: (any BangumiTracking)?
    @ObservationIgnored private var profile: BangumiProfile?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var changes = 0
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var refreshAgain = false
    @ObservationIgnored private var verifyProgress = false
    @ObservationIgnored private var requests: Set<Int> = []
    @ObservationIgnored private var remoteShows: [Int: Show] = [:]
    @ObservationIgnored private let libraryURL: URL
    @ObservationIgnored private var damaged = false

    init(libraryURL: URL) { self.libraryURL = libraryURL }

    private var file: URL {
        libraryURL.deletingPathExtension().appendingPathExtension("bangumi-\(journal.accountID).json")
    }

    func attach(_ service: (any BangumiTracking)?, profile: BangumiProfile?, to model: AppModel) {
        stop()
        if self.profile?.id != profile?.id, journal.accountID > 0 {
            journal.enabled = false
            save()
        }
        self.model = model
        self.profile = profile
        client = service
        remoteShows = [:]
        requests = []
        unavailableCount = 0
        status = ""
        issue = nil
        damaged = false
        journal = TrackingJournal(accountID: profile?.id ?? 0)
        guard let profile, profile.id > 0, service != nil else { return }
        if FileManager.default.fileExists(atPath: file.path) {
            do {
                let stored = try JSONDecoder().decode(TrackingJournal.self, from: Data(contentsOf: file))
                guard stored.accountID == profile.id else { throw MediaError.unexpectedData }
                journal = stored
            } catch {
                damaged = true
                issue = "本机同步记录无法读取，已保留原文件并暂停同步。"
                return
            }
        }
        if enabled { request() }
    }

    private func stop() {
        generation = UUID()
        worker?.cancel()
        worker = nil
        busy = false
        refreshAgain = false
        verifyProgress = false
    }

    private func save() {
        guard !damaged, journal.accountID > 0 else { return }
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(journal).write(to: file, options: .atomic)
        } catch {
            issue = "本机同步记录保存失败，已暂停线上写入。请检查可用空间后重试。"
            journal.enabled = false
            stop()
        }
    }

    func enable(episodes: Bool) {
        guard !damaged, let profile, profile.id == journal.accountID, client != nil else { return }
        stop()
        journal.enabled = true
        if episodes { journal.episodes = true } else { journal.stopEpisodes() }
        save()
        request()
    }

    func pause() {
        stop()
        journal.enabled = false
        status = ""
        save()
    }

    func setEpisodes(_ value: Bool) {
        guard enabled else { return }
        stop()
        if value { journal.episodes = true } else { journal.stopEpisodes() }
        save()
        request()
    }

    /// Only a local action can enqueue a write. Reading a different account,
    /// importing a backup or clearing history must not look like an edit.
    func changed(_ id: Int, before: LibraryEntry?, after: LibraryEntry?, episode: Episode? = nil) {
        guard enabled, id > 0 else { return }
        var dirty = false
        if before?.shelf != after?.shelf {
            if after == nil { remoteShows[id] = before?.show }
            journal.edited(id, shelf: after?.shelf)
            dirty = true
        }
        if episodes, let after, after.shelf != nil {
            if let episode {
                journal.mark(
                    id, number: episode.number, episodeID: episode.id,
                    watched: after.progress[episode.number]?.completed == true)
                dirty = true
            } else if after.progress != before?.progress {
                for (number, mark) in after.progress
                where mark.completed && before?.progress[number]?.completed != true {
                    let request = model?.playback?.request
                    let episodeID =
                        request?.show.id == id ? request?.episodes.first { $0.number == number }?.id : nil
                    journal.mark(id, number: number, episodeID: episodeID, watched: true)
                    dirty = true
                }
            }
        }
        if dirty { edited() }
    }

    private func edited() {
        changes &+= 1
        save()
        request(after: .milliseconds(850))
    }

    func includeExisting(_ ids: Set<Int>, withEpisodes: Bool) {
        guard enabled, let model else { return }
        for id in ids where id > 0 && journal.conflicts[id] == nil && !journal.suppressed.contains(id) {
            guard let entry = model.library.entries[id], let shelf = entry.shelf else { continue }
            if journal.base[id] == nil { journal.edited(id, shelf: shelf) }
            if withEpisodes && episodes {
                for (number, mark) in entry.progress where mark.completed {
                    journal.mark(id, number: number, episodeID: nil, watched: true)
                }
            }
        }
        edited()
    }

    func displayTitle(for id: Int) -> String? {
        guard enabled, id > 0 else { return nil }
        return model?.library.entries[id]?.show.title.nonEmpty ?? remoteShows[id]?.title.nonEmpty
    }

    func restoreHidden() {
        restoreHidden(journal.suppressed, accountID: journal.accountID)
    }

    func restoreHidden(_ ids: Set<Int>, accountID: Int) {
        guard enabled, journal.accountID == accountID, !journal.suppressed.isDisjoint(with: ids) else { return }
        journal.restoreSuppressed(ids)
        edited()
    }

    func resolve(_ id: Int, conflict: TrackingJournal.Conflict, useLocal: Bool) {
        guard enabled, journal.conflicts[id] == conflict, let model,
            model.library.entries[id]?.shelf == conflict.local,
            let show = model.library.entries[id]?.show ?? remoteShows[id]
        else { return }
        journal.resolve(id, conflict: conflict, useLocal: useLocal)
        if !useLocal { model.receiveShelves([(show, conflict.remote)]) }
        edited()
    }

    func confirmRating(_ show: Show, shelf: Shelf, accountID: Int) {
        guard enabled, journal.accountID == accountID, let model else { return }
        model.receiveShelves([(show, shelf)])
        journal.acknowledge(show.id, shelf: shelf)
        edited()
    }

    func refreshEpisodes(_ id: Int) {
        guard episodes, id > 0, journal.base[id] != nil, !journal.suppressed.contains(id),
            Date().timeIntervalSince(journal.histories[id]?.checked ?? .distantPast) > 30
        else { return }
        requests.insert(id)
        request(after: .milliseconds(400))
    }

    /// Explicit refresh also catches edits that exchanged two watched
    /// chapters without changing the server's timestamp or watched count.
    @discardableResult
    func refreshNow() -> Task<Void, Never>? {
        verifyProgress = episodes
        return request()
    }

    /// Owned by the active scene. An inactive window cannot start a poll.
    func whileActive() async {
        while !Task.isCancelled {
            if enabled, !busy, Date().timeIntervalSince(journal.lastSync ?? .distantPast) >= 30 { request() }
            do { try await Task.sleep(for: .seconds(180)) } catch { return }
        }
    }

    @discardableResult
    func request(after delay: Duration = .zero) -> Task<Void, Never>? {
        guard enabled, let client, let profile, let model else { return nil }
        if busy {
            refreshAgain = true
            return worker
        }
        worker?.cancel()
        let token = generation
        let job = Task { [weak self, weak model] in
            if delay > .zero {
                do { try await Task.sleep(for: delay) } catch { return }
            }
            guard let self, let model, !Task.isCancelled, self.generation == token, self.enabled else { return }
            self.busy = true
            repeat {
                self.refreshAgain = false
                let revision = self.changes
                do {
                    try await self.synchronize(
                        client, profile: profile, model: model,
                        token: token, revision: revision)
                } catch {
                    guard token == self.generation, !Task.isCancelled else { return }
                    if !(error is CancellationError) { self.issue = readableError(error) }
                }
                guard token == self.generation, !Task.isCancelled else { return }
            } while self.refreshAgain
            self.busy = false
            self.worker = nil
        }
        worker = job
        return job
    }

    private func check(_ token: UUID, _ revision: Int) throws {
        try Task.checkCancellation()
        guard enabled, token == generation, revision == changes else { throw CancellationError() }
    }
}

extension BangumiSync {
    private func synchronize(
        _ api: any BangumiTracking, profile: BangumiProfile, model: AppModel,
        token: UUID, revision: Int
    ) async throws {
        guard model.canSyncLibrary else { throw MediaError.message("媒体库无法保存，已停止同步。") }
        issue = nil
        status = "正在核对追番"
        let current = try await api.profile()
        try check(token, revision)
        guard current.id == profile.id else {
            throw MediaError.message("当前授权与已连接的账号不符，未改动追番。请重新连接。")
        }
        let rows = try await api.trackedSubjects(current)
        try check(token, revision)
        var online: [Int: TrackedSubject] = [:]
        for row in rows {
            guard row.id > 0, online[row.id] == nil, row.show.map({ $0.id == row.id }) ?? true
            else { throw MediaError.unexpectedData }
            online[row.id] = row
        }
        // A missing page, a private item and an actual removal are different.
        // Recheck each formerly tracked ID before clearing only its shelf.
        for id in journal.base.keys.sorted() where online[id] == nil {
            let previous = try await api.rating(id, profile: current)
            try check(token, revision)
            guard previous == nil else { throw MediaError.message("线上列表暂不完整，已保留本机追番，请稍后重试。") }
        }
        var plan = journal
        var receive: [(Show, Shelf?)] = []
        var send: [(Int, BangumiRating)] = []
        remoteShows = [:]
        unavailableCount = 0
        let ids = Set(online.keys).union(plan.base.keys).union(plan.pending.keys)
            .union(plan.suppressed).union(plan.conflicts.keys)
        for id in ids.sorted() {
            let remote = online[id]
            let entry = model.library.entries[id]
            guard let show = entry?.show ?? remote?.show else {
                if remote == nil { plan.acknowledge(id, shelf: nil) } else { unavailableCount += 1 }
                continue
            }
            switch plan.reconcile(id, local: entry?.shelf, remote: remote?.rating.shelf) {
            case .skip:
                if plan.suppressed.contains(id) { remoteShows[id] = remote?.show }
            case .accept(let shelf): receive.append((show, shelf))
            case .conflict: remoteShows[id] = show
            case .send(let shelf):
                var rating = remote?.rating ?? BangumiRating(shelf: shelf)
                rating.shelf = shelf
                send.append((id, rating))
            }
        }
        try check(token, revision)
        model.receiveShelves(receive)
        journal = plan
        save()
        for (index, item) in send.enumerated() {
            if index > 0 { try await Task.sleep(for: .milliseconds(250)) }
            try check(token, revision)
            let (id, rating) = item
            guard model.library.entries[id]?.shelf == rating.shelf else { throw CancellationError() }
            status = "正在提交追番 \(index + 1)/\(send.count)"
            try await api.update(id, profile: current, from: online[id]?.rating, to: rating)
            guard generation == token, !Task.isCancelled else { throw CancellationError() }
            journal.sent(id, shelf: rating.shelf)
            save()
            try check(token, revision)
        }
        try check(token, revision)
        if episodes {
            try await synchronizeEpisodes(
                api, profile: current, model: model, rows: rows,
                token: token, revision: revision)
        }
        try check(token, revision)
        journal.lastSync = Date()
        status = "已拉取 \(receive.count) 部，已提交 \(send.count) 部"
        save()
    }
}

extension BangumiSync {
    private func synchronizeEpisodes(
        _ api: any BangumiTracking, profile: BangumiProfile, model: AppModel,
        rows: [TrackedSubject], token: UUID, revision: Int
    ) async throws {
        let online = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        let force = verifyProgress
        verifyProgress = false
        let now = Date()
        var visited = Set<Int>()
        let urgent = journal.changes.keys.sorted() + requests.sorted()
        let changed = rows.filter { row in
            let history = journal.histories[row.id]
            let tracked = row.watchedCount > 0 || history?.watched.isEmpty == false || row.rating.shelf == .watching
            guard tracked else { return false }
            // The API doesn't guarantee a changed date for chapter edits.
            // Count, date, detail visits and periodic reads all invalidate it.
            return force || history?.stamp != row.updatedAt || history?.count != row.watchedCount
                || now.timeIntervalSince(history?.checked ?? .distantPast) >= 6 * 3600
        }.map(\.id)
        let work = (urgent + changed).filter { id in
            visited.insert(id).inserted && journal.base[id] != nil && journal.conflicts[id] == nil
                && !journal.suppressed.contains(id) && model.library.entries[id]?.shelf != nil
        }
        guard !work.isEmpty else { return }
        var problem: String?
        for (index, id) in work.enumerated() {
            if index > 0 { try await Task.sleep(for: .milliseconds(275)) }
            try check(token, revision)
            status = "正在核对分集 \(index + 1)/\(work.count)"
            do {
                let remote = try await api.trackedEpisodes(id)
                try check(token, revision)
                try await reconcileEpisodes(
                    remote, id: id, row: online[id], api: api,
                    profile: profile, model: model, token: token, revision: revision)
                requests.remove(id)
            } catch MediaError.status(404) {
                try check(token, revision)
                if journal.changes[id] != nil { problem = "部分分集暂时无法读取，未提交的修改已保留。" }
            } catch MediaError.message(let message) {
                try check(token, revision)
                problem = message
            }
        }
        if let problem { throw MediaError.message(problem) }
    }

    private func reconcileEpisodes(
        _ remote: [TrackedEpisode], id: Int, row: TrackedSubject?,
        api: any BangumiTracking, profile: BangumiProfile, model: AppModel,
        token: UUID, revision: Int
    ) async throws {
        var history = journal.histories[id] ?? .init()
        let pending = journal.changes[id] ?? [:]
        var writes: [Bool: [(Int, TrackedEpisode)]] = [:]
        var accepted: [(Int, TrackingJournal.EpisodeChange)] = []
        var updates: [Int: TrackedEpisode] = [:]
        var next = history.watched
        var unresolved = pending.count
        for (offset, ep) in remote.enumerated() {
            let number = offset + 1
            guard ep.id > 0, (0...3).contains(ep.state) else { throw MediaError.unexpectedData }
            if let previous = history.watched[number], previous != ep.id {
                throw MediaError.message("线上集号发生变化，已保留本机进度。请核对番剧分集。")
            }
            if let change = pending[number] {
                // Preserve Bangumi's distinct wish/dropped states, and never
                // address a different chapter after a catalogue renumbering.
                guard change.episodeID == nil || change.episodeID == ep.id,
                    ep.state == 0 || ep.state == 2
                else { continue }
                if change.watched != (ep.state == 2) {
                    writes[change.watched, default: []].append((number, ep))
                }
                accepted.append((number, change))
                next[number] = change.watched ? ep.id : nil
                unresolved -= 1
            } else {
                let wasWatched = history.watched[number] == ep.id
                if (ep.state == 2) != wasWatched { updates[number] = ep }
                next[number] = ep.state == 2 ? ep.id : nil
            }
        }
        for value in [true, false] {
            let group = writes[value] ?? []
            for start in stride(from: 0, to: group.count, by: 50) {
                try check(token, revision)
                let batch = group[start..<min(start + 50, group.count)].map { $0.1 }
                try await api.updateEpisodes(id, profile: profile, from: batch, watched: value)
                try check(token, revision)
            }
        }
        try check(token, revision)
        guard model.library.entries[id]?.shelf != nil else { throw CancellationError() }
        model.receiveEpisodes(id, updates: updates)
        for (number, change) in accepted { journal.acknowledgeEpisode(id, number: number, change: change) }
        history.watched = next
        history.count = row?.watchedCount ?? next.count
        history.stamp = row?.updatedAt ?? ""
        history.checked = Date()
        journal.histories[id] = history
        save()
        if unresolved > 0 {
            throw MediaError.message("部分分集无法核对，或在线上标为想看、抛弃。已保留两边记录，未强制覆盖。")
        }
    }
}

extension AppModel {
    /// Apply only remote fields on top of the current library. Never replace
    /// unrelated changes made while a network request was in flight.
    func receiveShelves(_ updates: [(Show, Shelf?)]) {
        guard canSyncLibrary, !updates.isEmpty else { return }
        var next = library
        for (show, shelf) in updates where show.id > 0 && next.entries[show.id]?.shelf != shelf {
            next.edit(next.entries[show.id]?.show ?? show) { $0.shelf = shelf }
        }
        library = next
        persist()
    }

    func receiveEpisodes(_ id: Int, updates: [Int: TrackedEpisode]) {
        guard canSyncLibrary, id > 0, var entry = library.entries[id], !updates.isEmpty else { return }
        let now = Date()
        for (number, remote) in updates {
            let old = entry.progress[number]
            if remote.state == 2, old?.completed != true {
                let date = Date(
                    timeIntervalSince1970: TimeInterval(remote.updatedAt > 0 ? remote.updatedAt : number))
                entry.progress[number] = PlaybackMark(
                    episode: number, elapsed: old?.elapsed ?? 0,
                    duration: old?.duration ?? 0, completed: true,
                    updated: min(now, date))
            } else if remote.state != 2, old?.completed == true {
                // Preserve a device's own partial resume time.
                if let old, old.elapsed > 0, old.duration == 0 || old.elapsed < old.duration * 0.9 {
                    var mark = old
                    mark.completed = false
                    entry.progress[number] = mark
                } else {
                    entry.progress[number] = nil
                }
            }
        }
        if entry.progress != library.entries[id]?.progress {
            library.entries[id] = entry
            persist()
        }
    }
}
