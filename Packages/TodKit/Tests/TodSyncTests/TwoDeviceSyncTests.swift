import Foundation
import Synchronization
import Testing
@testable import TodCore
@testable import TodSync

// MARK: - Harness

/// A controllable clock shared by the simulated devices.
final class TestClock: Sendable {
    private let value = Mutex(Date(timeIntervalSince1970: 1_800_000_000))
    var now: Date { value.withLock { $0 } }
    func advance(_ seconds: TimeInterval) { value.withLock { $0 += seconds } }
}

/// One simulated device: its own local index and sync engine, pointed at a shared folder.
struct Device {
    let name: String
    let store = InMemoryRecordStore()
    let engine: SyncEngine
    let clock: TestClock

    init(_ name: String, folder: any FolderAccess, clock: TestClock) {
        self.name = name
        self.clock = clock
        engine = SyncEngine(folder: folder, store: store, now: { clock.now })
    }

    @discardableResult
    func sync() async throws -> SyncReport { try await engine.sync() }

    func save<R: TodRecord>(_ record: R) async {
        var r = record
        r.touch(clock.now)
        await store.put(r)
    }

    func get<R: TodRecord>(_ type: R.Type, _ id: String) async -> R? {
        await store.get(type, id)
    }
}

/// A temporary sync folder plus two devices sharing it (iCloud Drive, minus the delay).
struct TwoDevices {
    let root: URL
    let folder: LocalFolder
    let clock = TestClock()
    let mac: Device
    let phone: Device

    init(folder makeFolder: (LocalFolder) -> any FolderAccess = { $0 }) throws {
        root = FileManager.default.temporaryDirectory.appending(path: "tod-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        folder = LocalFolder(root: root)
        mac = Device("mac", folder: makeFolder(folder), clock: clock)
        phone = Device("phone", folder: makeFolder(folder), clock: clock)
    }

    func files(_ kind: RecordKind) throws -> [String] {
        let dir = root.appending(path: kind.directory)
        return (try? FileManager.default.contentsOfDirectory(atPath: dir.path(percentEncoded: false)).sorted()) ?? []
    }

    func fileText(_ path: RecordPath) throws -> String {
        try String(contentsOf: folder.url(path), encoding: .utf8)
    }

    func writeByHand(_ path: RecordPath, _ text: String) throws {
        try Data(text.utf8).write(to: folder.url(path))
    }
}

/// Counts what a folder watcher reports.
final class Reports: Sendable {
    private let value = Mutex(0)
    var count: Int { value.withLock { $0 } }
    func add() { value.withLock { $0 += 1 } }
    func reset() { value.withLock { $0 = 0 } }

    /// Waits until something was reported. They arrive a moment after the change.
    func arrive(within limit: Duration = .seconds(10)) async throws -> Bool {
        let end = ContinuousClock.now + limit
        while count == 0, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(50)) }
        return count > 0
    }
}

// MARK: - Scenarios

@Suite("Two devices sharing one folder")
struct TwoDeviceSyncTests {
    /// Each of the app's own writes would otherwise start another pass that finds nothing.
    @Test func watcherReportsOthersButNotTheAppItself() async throws {
        let d = try TwoDevices()
        try d.folder.ensureDirectories()
        let reports = Reports()
        let watcher = FolderWatcher(url: d.root) { reports.add() }
        watcher.start()
        defer { watcher.stop() }
        let mac = Device("mac", folder: LocalFolder(root: d.root, watcher: watcher), clock: d.clock)
        // Making the folder may still be reported.
        try await Task.sleep(for: .seconds(1.5))
        reports.reset()

        var note = Note(title: "Mine", body: "One\n")
        await mac.save(note)
        #expect(try await mac.sync().written == [note.path])
        note.body = "Two\n"
        await mac.save(note)
        #expect(try await mac.sync().written == [note.path])
        var gone = Note(title: "Gone")
        gone.deleted = d.clock.now
        await mac.save(gone)
        try await mac.sync()
        #expect(try await mac.engine.sync(purging: [gone.path]).purged == [gone.path])
        try await Task.sleep(for: .seconds(2))
        #expect(reports.count == 0)

        // The same file, changed by someone else.
        try await d.phone.sync()
        note.body = "Three\n"
        await d.phone.save(note)
        try await d.phone.sync()
        #expect(try await reports.arrive())
        #expect(try await mac.sync().applied == [note.path])
    }

    @Test func createOnOneAppearsOnOther() async throws {
        let d = try TwoDevices()
        let note = Note(title: "Hello", body: "From the Mac\n")
        await d.mac.save(note)
        let r = try await d.mac.sync()
        #expect(r.written == [note.path])
        #expect(try d.files(.note) == ["\(note.id).md"])

        try await d.phone.sync()
        let onPhone = await d.phone.get(Note.self, note.id)
        #expect(onPhone?.title == "Hello")
        #expect(onPhone?.body == "From the Mac\n")
    }

    @Test func editsTravelBothWays() async throws {
        let d = try TwoDevices()
        var todo = Todo(title: "Buy milk")
        await d.mac.save(todo)
        try await d.mac.sync()
        try await d.phone.sync()

        todo = try #require(await d.phone.get(Todo.self, todo.id))
        todo.setStatus(.done, now: d.clock.now)
        d.clock.advance(5)
        await d.phone.save(todo)
        try await d.phone.sync()

        try await d.mac.sync()
        #expect(await d.mac.get(Todo.self, todo.id)?.status == .done)
    }

    /// Locked on the Mac while the iPhone, offline, went on writing: the note stays locked, the other text is kept.
    @Test func lockingBeatsAnEditMadeMeanwhile() async throws {
        let d = try TwoDevices()
        let key = NoteKeyMaterial.random()
        var note = Note(title: "Bank", body: "PIN\n")
        await d.mac.save(note)
        try await d.mac.sync()
        try await d.phone.sync()

        note.body = try LockedText.seal("PIN\n", with: key)
        await d.mac.save(note)
        await d.mac.save(try NoteKey(key, password: "pw", iterations: 1000))
        d.clock.advance(5)
        var edited = try #require(await d.phone.get(Note.self, note.id))
        edited.body = "PIN 4711\n"
        await d.phone.save(edited)

        try await d.mac.sync()
        #expect(try d.files(.key) == ["\(key.id).json"])
        let report = try await d.phone.sync()
        try await d.mac.sync()
        #expect(report.conflicts == [note.path])
        #expect(try !d.fileText(note.path).contains("4711"))
        for device in [d.mac, d.phone] {
            let body = try #require(await device.get(Note.self, note.id)).body
            #expect(try LockedText.open(body, with: key) == "PIN\n")
            #expect(try await device.get(NoteKey.self, key.id)?.open(password: "pw") == key)
        }
        #expect(await d.phone.store.versions.map(\.content.body) == ["PIN 4711\n"])
    }

    @Test func secondPassIsANoOp() async throws {
        let d = try TwoDevices()
        await d.mac.save(Note(title: "x"))
        try await d.mac.sync()
        try await d.phone.sync()
        let again = try await d.mac.sync()
        let phoneAgain = try await d.phone.sync()
        #expect(again == SyncReport())
        #expect(phoneAgain == SyncReport())
    }

    @Test func deleteIsATombstoneThenPurged() async throws {
        let d = try TwoDevices()
        var note = Note(title: "Temporary")
        await d.mac.save(note)
        try await d.mac.sync()
        try await d.phone.sync()

        note.deleted = d.clock.now
        await d.mac.save(note)
        try await d.mac.sync()
        try await d.phone.sync()
        // In the trash on both devices, file still present.
        #expect(await d.phone.get(Note.self, note.id)?.isDeleted == true)
        #expect(try d.files(.note).count == 1)

        d.clock.advance(31 * 24 * 3600)
        let r = try await d.mac.sync()
        #expect(r.purged == [note.path])
        #expect(try d.files(.note).isEmpty)

        let pr = try await d.phone.sync()
        #expect(pr.removed == [note.path])
        #expect(await d.phone.get(Note.self, note.id) == nil)
    }

    @Test func differentFieldsEditedOfflineBothSurvive() async throws {
        let d = try TwoDevices()
        let todo = Todo(title: "Call the bank")
        await d.mac.save(todo)
        try await d.mac.sync()
        try await d.phone.sync()

        // Both offline: Mac sets a deadline, phone renames.
        var onMac = try #require(await d.mac.get(Todo.self, todo.id))
        onMac.deadline = PlanDate("2026-12-24T17:00")
        d.clock.advance(10)
        await d.mac.save(onMac)

        var onPhone = try #require(await d.phone.get(Todo.self, todo.id))
        onPhone.title = "Call the bank about the limit"
        d.clock.advance(10)
        await d.phone.save(onPhone)

        try await d.mac.sync()
        let r = try await d.phone.sync()
        #expect(r.conflicts.isEmpty)
        try await d.mac.sync()

        for device in [d.mac, d.phone] {
            let t = try #require(await device.get(Todo.self, todo.id))
            #expect(t.title == "Call the bank about the limit", "on \(device.name)")
            #expect(t.deadline == PlanDate("2026-12-24T17:00"), "on \(device.name)")
        }
    }

    @Test func boardSectionsTravelAndMergeWithOtherEdits() async throws {
        let d = try TwoDevices()
        let section = BoardSection(name: "Work")
        let todo = Todo(title: "Call the bank")
        await d.mac.save(section)
        await d.mac.save(todo)
        try await d.mac.sync()
        try await d.phone.sync()
        #expect(await d.phone.get(BoardSection.self, section.id)?.name == "Work")
        #expect(try d.files(.section) == ["\(section.id).json"])
        // A todo outside any section has no key for it.
        #expect(try !d.fileText(todo.path).contains("section"))

        var onMac = try #require(await d.mac.get(Todo.self, todo.id))
        onMac.section = section.id
        d.clock.advance(10)
        await d.mac.save(onMac)
        var onPhone = try #require(await d.phone.get(Todo.self, todo.id))
        onPhone.priority = .high
        d.clock.advance(10)
        await d.phone.save(onPhone)

        try await d.mac.sync()
        try await d.phone.sync()
        try await d.mac.sync()
        for device in [d.mac, d.phone] {
            let t = try #require(await device.get(Todo.self, todo.id))
            #expect(t.section == section.id && t.priority == .high, "on \(device.name)")
        }

        // Taken out on one device, it is out on both.
        var out = try #require(await d.phone.get(Todo.self, todo.id))
        out.section = nil
        d.clock.advance(10)
        await d.phone.save(out)
        try await d.phone.sync()
        try await d.mac.sync()
        #expect(await d.mac.get(Todo.self, todo.id)?.section == nil)
    }

    @Test func commentsWrittenOfflineOnBothSurvive() async throws {
        let d = try TwoDevices()
        let todo = Todo(title: "Call the bank")
        await d.mac.save(todo)
        try await d.mac.sync()
        try await d.phone.sync()

        for device in [d.mac, d.phone] {
            var t = try #require(await device.get(Todo.self, todo.id))
            d.clock.advance(10)
            t.addComment("From the \(device.name)", now: d.clock.now)
            await device.save(t)
        }
        try await d.mac.sync()
        #expect(try await d.phone.sync().conflicts.isEmpty)
        try await d.mac.sync()

        for device in [d.mac, d.phone] {
            #expect(await device.get(Todo.self, todo.id)?.comments.map(\.text) == ["From the mac", "From the phone"], "on \(device.name)")
        }
    }

    @Test func sameNoteEditedOnBothKeepsLoserInHistory() async throws {
        let d = try TwoDevices()
        let note = Note(title: "Plan", body: "v1\n")
        await d.mac.save(note)
        try await d.mac.sync()
        try await d.phone.sync()

        var a = try #require(await d.mac.get(Note.self, note.id))
        a.body = "Mac version\n"
        d.clock.advance(10)
        await d.mac.save(a)

        var b = try #require(await d.phone.get(Note.self, note.id))
        b.body = "Phone version (newer)\n"
        d.clock.advance(10)
        await d.phone.save(b)

        try await d.mac.sync()
        let r = try await d.phone.sync()
        #expect(r.conflicts == [note.path])
        try await d.mac.sync()

        #expect(await d.mac.get(Note.self, note.id)?.body == "Phone version (newer)\n")
        #expect(await d.phone.get(Note.self, note.id)?.body == "Phone version (newer)\n")
        let history = await d.phone.store.versions
        #expect(history.count == 1)
        #expect(history.first?.reason == .conflict)
        #expect(history.first?.content.body == "Mac version\n")
    }

    @Test func rebuildIndexFromFolder() async throws {
        let d = try TwoDevices()
        let note = Note(title: "N")
        let todo = Todo(title: "T", tags: ["x"])
        let folder = Folder(name: "Work")
        let project = Project(title: "Launch")
        let area = Area(name: "Personal")
        await d.mac.save(note); await d.mac.save(todo); await d.mac.save(folder)
        await d.mac.save(project); await d.mac.save(area)
        try await d.mac.sync()

        await d.mac.store.reset()
        let r = try await d.mac.sync()
        #expect(r.applied.count == 5)
        #expect(await d.mac.get(Todo.self, todo.id)?.tags == ["x"])
        #expect(await d.mac.get(Folder.self, folder.id)?.name == "Work")
        #expect(await d.mac.get(Area.self, area.id)?.name == "Personal")
    }

    @Test func handEditedFileIsPickedUp() async throws {
        let d = try TwoDevices()
        let note = Note(title: "Draft", body: "short\n")
        await d.mac.save(note)
        try await d.mac.sync()

        var text = try d.fileText(note.path)
        text = text.replacingOccurrences(of: "title: Draft", with: "title: Edited in a text editor")
        text += "Added by hand, plus a custom key survives.\n"
        text = text.replacingOccurrences(of: "pinned: false", with: "pinned: false\nsource-app: vim")
        try d.writeByHand(note.path, text)

        let r = try await d.mac.sync()
        #expect(r.applied == [note.path])
        let n = try #require(await d.mac.get(Note.self, note.id))
        #expect(n.title == "Edited in a text editor")
        #expect(n.body.hasSuffix("Added by hand, plus a custom key survives.\n"))
        #expect(n.extra["source-app"] == "vim")

        // And the custom key survives the app's next save.
        var edited = n
        edited.pinned = true
        d.clock.advance(1)
        await d.mac.save(edited)
        try await d.mac.sync()
        #expect(try d.fileText(note.path).contains("source-app: vim"))
    }

    @Test func newMarkdownFileDroppedIntoFolderBecomesANote() async throws {
        let d = try TwoDevices()
        try await d.mac.sync() // creates the folder structure
        try d.writeByHand(RecordPath(.note, "from-another-tool"), "# Ideas\n\n- one\n")
        try await d.mac.sync()
        let n = try #require(await d.mac.get(Note.self, "from-another-tool"))
        #expect(n.title == "Ideas")
    }

    @Test func copiedFileDoesNotStealIdentity() async throws {
        let d = try TwoDevices()
        let note = Note(title: "Original")
        await d.mac.save(note)
        try await d.mac.sync()
        try FileManager.default.copyItem(at: d.folder.url(note.path), to: d.folder.url(RecordPath(.note, "copy-of-it")))
        try await d.mac.sync()
        #expect(await d.mac.get(Note.self, "copy-of-it")?.id == "copy-of-it")
        #expect(await d.mac.get(Note.self, note.id)?.title == "Original")
    }

    @Test func externalDeleteRemovesCleanRecordButNotDirtyOne() async throws {
        let d = try TwoDevices()
        let a = Note(title: "A"), b = Note(title: "B")
        await d.mac.save(a); await d.mac.save(b)
        try await d.mac.sync()

        try FileManager.default.removeItem(at: d.folder.url(a.path))
        try FileManager.default.removeItem(at: d.folder.url(b.path))
        var bEdited = b
        bEdited.title = "B edited locally"
        d.clock.advance(1)
        await d.mac.save(bEdited)

        let r = try await d.mac.sync()
        #expect(r.removed == [a.path])
        #expect(r.written == [b.path], "a local edit resurrects the file")
        #expect(try d.fileText(b.path).contains("B edited locally"))
    }

    @Test func editDuringSyncIsNotLost() async throws {
        // The compare-and-set contract: committing a write fails if the content moved on.
        let store = InMemoryRecordStore()
        let path = RecordPath(.note, "N")
        let v1 = Note(id: "N", title: "v1").file
        let v2 = Note(id: "N", title: "v2").file
        await store.put(path, v1)
        await store.put(path, v2)
        let ok = await store.commitWrite(path, expected: v1, content: v1, sync: SyncState(hash: "h"))
        #expect(!ok)
        #expect(await store.record(path)?.isDirty == true)
        #expect(await store.record(path)?.content == v2)
    }
}

// MARK: - Safety

@Suite("Safety rails")
struct SafetyTests {
    @Test func refusesFolderWithoutManifestWhenIndexHasData() async throws {
        let d = try TwoDevices()
        await d.mac.save(Note(title: "x"))
        try await d.mac.sync()
        try FileManager.default.removeItem(at: d.root.appending(path: TodManifest.fileName))
        await #expect(throws: SyncError.manifestMissing) { try await d.mac.sync() }
    }

    @Test func refusesNewerFormat() async throws {
        let d = try TwoDevices()
        try Data(#"{"format": 99, "created": "2026-01-01T00:00:00Z"}"#.utf8)
            .write(to: d.root.appending(path: TodManifest.fileName))
        await #expect(throws: SyncError.unsupportedFormat(99)) { try await d.mac.sync() }
    }

    /// A folder from before the app's rename: its manifest gets the new name, whichever device comes first.
    @Test func manifestIsRenamed() async throws {
        let d = try TwoDevices()
        let new = d.root.appending(path: TodManifest.fileName), old = d.root.appending(path: FormerName.manifest)
        func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) }
        let note = Note(title: "x")
        await d.mac.save(note)
        try await d.mac.sync()
        try await d.phone.sync()
        let content = Data(#"{"created" : "2026-01-01T00:00:00Z", "format" : 2}"#.utf8)
        try FileManager.default.removeItem(at: new)
        try content.write(to: old)

        try await d.mac.sync()
        #expect(try Data(contentsOf: new) == content)
        #expect(!exists(old))
        try await d.phone.sync()
        #expect(await d.phone.get(Note.self, note.id) != nil)

        // Interrupted between the two steps, or made again by an old version: the higher format counts.
        try Data(#"{"created" : "2026-02-02T00:00:00Z", "format" : 1}"#.utf8).write(to: old)
        try await d.phone.sync()
        #expect(try Data(contentsOf: new) == content)
        #expect(!exists(old))
    }

    @Test func newerFormatUnderTheFormerNameIsRefusedAndLeftAlone() async throws {
        let d = try TwoDevices()
        let old = d.root.appending(path: FormerName.manifest)
        try Data(#"{"format": 99, "created": "2026-01-01T00:00:00Z"}"#.utf8).write(to: old)
        await #expect(throws: SyncError.unsupportedFormat(99)) { try await d.mac.sync() }
        #expect(FileManager.default.fileExists(atPath: old.path(percentEncoded: false)))
        #expect(!FileManager.default.fileExists(atPath: d.root.appending(path: TodManifest.fileName).path(percentEncoded: false)))
    }

    /// So that a version of the app that doesn't know locked notes refuses the folder.
    @Test func lockingRaisesTheFormat() async throws {
        let d = try TwoDevices()
        func manifest() throws -> TodManifest {
            try JSONDecoder().decode(TodManifest.self, from: Data(contentsOf: d.root.appending(path: TodManifest.fileName)))
        }
        var note = Note(title: "Bank", body: "PIN 4711\n")
        await d.mac.save(note)
        try await d.mac.sync()
        let before = try manifest()
        #expect(before.format == 1)

        note.body = try LockedText.seal(note.body, with: .random())
        await d.mac.save(note)
        try await d.mac.sync()
        #expect(try manifest() == TodManifest(format: 2, created: d.clock.now))
        #expect(try manifest().created == before.created)

        // This version goes on working with it, and never lowers the number.
        try await d.phone.sync()
        await d.phone.save(Note(title: "Other"))
        try await d.phone.sync()
        #expect(await d.phone.get(Note.self, note.id)?.isLocked == true)
        #expect(try manifest().format == 2)

        // A new password alone is enough: the key comes before the first locked note.
        let e = try TwoDevices()
        await e.mac.save(try NoteKey(.random(), password: "pw", iterations: 1000, now: e.clock.now))
        try await e.mac.sync()
        #expect(String(decoding: try Data(contentsOf: e.root.appending(path: TodManifest.fileName)), as: UTF8.self).contains("\"format\" : 2"))
    }

    @Test func refusesMassDeletion() async throws {
        let d = try TwoDevices()
        for i in 0..<30 { await d.mac.save(Note(title: "n\(i)")) }
        try await d.mac.sync()
        try FileManager.default.removeItem(at: d.root.appending(path: "notes"))
        try FileManager.default.createDirectory(at: d.root.appending(path: "notes"), withIntermediateDirectories: true)
        await #expect(throws: SyncError.massDeletion(30)) { try await d.mac.sync() }
        #expect(await d.mac.store.allPaths.count == 30)
        // Explicitly allowed, it proceeds.
        let r = try await d.mac.engine.sync(allowMassDeletion: true)
        #expect(r.removed.count == 30)
    }
}

// MARK: - iCloud behaviour (simulated)

/// Wraps the real folder to simulate what iCloud does: placeholders for files not yet
/// downloaded, and conflicting versions of a file.
final class SimulatedICloudFolder: FolderAccess {
    let base: LocalFolder
    private let state = Mutex<(notDownloaded: Set<RecordPath>, conflicts: [RecordPath: [Data]], downloadRequests: [RecordPath])>(([], [:], []))

    init(_ base: LocalFolder) { self.base = base }

    func evict(_ p: RecordPath) { state.withLock { _ = $0.notDownloaded.insert(p) } }
    func download(_ p: RecordPath) { state.withLock { _ = $0.notDownloaded.remove(p) } }
    func addConflictVersion(_ p: RecordPath, _ data: Data) { state.withLock { $0.conflicts[p, default: []].append(data) } }
    var downloadRequests: [RecordPath] { state.withLock { $0.downloadRequests } }
    var unresolved: [RecordPath: [Data]] { state.withLock { $0.conflicts } }

    func ensureDirectories() throws { try base.ensureDirectories() }
    func readRootFile(_ name: String) throws -> Data? { try base.readRootFile(name) }
    func writeRootFile(_ name: String, data: Data) throws { try base.writeRootFile(name, data: data) }
    func removeRootFile(_ name: String) throws { try base.removeRootFile(name) }

    func list(_ kind: RecordKind) throws -> [FolderEntry] {
        let (evicted, conflicts) = state.withLock { ($0.notDownloaded, $0.conflicts) }
        return try base.list(kind).map { e in
            var e = e
            if evicted.contains(e.path) { e.isDownloaded = false; e.stamp = nil }
            if conflicts[e.path]?.isEmpty == false { e.hasConflicts = true }
            return e
        }
    }

    func read(_ path: RecordPath) throws -> (data: Data, stamp: FileStamp) {
        precondition(!state.withLock { $0.notDownloaded.contains(path) }, "engine read a placeholder")
        return try base.read(path)
    }

    func write(_ path: RecordPath, data: Data) throws -> FileStamp { try base.write(path, data: data) }
    func remove(_ path: RecordPath) throws { try base.remove(path) }
    func removeAttachment(_ name: String) throws { try base.removeAttachment(name) }
    func requestDownload(_ path: RecordPath) { state.withLock { $0.downloadRequests.append(path) } }
    func conflictVersions(_ path: RecordPath) throws -> [Data] { state.withLock { $0.conflicts[path] ?? [] } }
    func resolveConflicts(_ path: RecordPath) throws { state.withLock { $0.conflicts[path] = nil } }
}

@Suite("Simulated iCloud behaviour")
struct ICloudBehaviourTests {
    @Test func placeholderIsNeverTreatedAsDeleted() async throws {
        var sim: SimulatedICloudFolder!
        let d = try TwoDevices(folder: { base in
            if sim == nil { sim = SimulatedICloudFolder(base) }
            return sim
        })
        let note = Note(title: "Big note")
        await d.mac.save(note)
        try await d.mac.sync()
        try await d.phone.sync()

        // iPhone "Optimise Storage" evicts the file.
        sim.evict(note.path)
        let r = try await d.phone.sync()
        #expect(r.removed.isEmpty)
        #expect(r.pendingDownloads == [note.path])
        #expect(sim.downloadRequests.contains(note.path))
        #expect(await d.phone.get(Note.self, note.id) != nil)
    }

    @Test func attachmentsWaitUntilEveryRecordIsHere() async throws {
        var sim: SimulatedICloudFolder!
        let d = try TwoDevices(folder: { base in
            if sim == nil { sim = SimulatedICloudFolder(base) }
            return sim
        })
        let file = d.root.appending(path: "attachments/A.png")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1]).write(to: file)
        func exists() -> Bool { FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) }
        var gone = Note(title: "Gone", body: "![](../attachments/A.png)\n")
        await d.mac.save(gone)
        try await d.mac.sync()

        // The phone put the picture in another note, which the Mac sees only as a placeholder.
        let copy = Note(title: "Copy", body: gone.body)
        await d.phone.save(copy)
        try await d.phone.sync()
        sim.evict(copy.path)
        gone.deleted = d.clock.now
        await d.mac.save(gone)
        let r = try await d.mac.engine.sync(purging: [gone.path])
        #expect(r.purged == [gone.path])
        #expect(r.uncheckedAttachments == ["A.png"])
        #expect(exists())

        sim.download(copy.path)
        let again = try await d.mac.engine.sync(checking: r.uncheckedAttachments)
        #expect(again.uncheckedAttachments.isEmpty && again.removedAttachments.isEmpty)
        #expect(exists())
    }

    @Test func dirtyRecordWaitsForPlaceholderDownload() async throws {
        var sim: SimulatedICloudFolder!
        let d = try TwoDevices(folder: { base in
            if sim == nil { sim = SimulatedICloudFolder(base) }
            return sim
        })
        let note = Note(title: "Shared", body: "base\n")
        await d.mac.save(note)
        try await d.mac.sync()
        try await d.phone.sync()

        // Mac changes the title; phone edits the body while its copy is still a placeholder.
        var m = try #require(await d.mac.get(Note.self, note.id))
        m.title = "Retitled on Mac"
        d.clock.advance(5)
        await d.mac.save(m)
        try await d.mac.sync()

        sim.evict(note.path)
        var p = try #require(await d.phone.get(Note.self, note.id))
        p.body = "phone body\n"
        d.clock.advance(5)
        await d.phone.save(p)
        let r1 = try await d.phone.sync()
        #expect(r1.written.isEmpty, "must not overwrite a version it has not seen")
        #expect(r1.pendingDownloads == [note.path])

        sim.download(note.path)
        try await d.phone.sync()
        let merged = try #require(await d.phone.get(Note.self, note.id))
        #expect(merged.title == "Retitled on Mac")
        #expect(merged.body == "phone body\n")
    }

    @Test func iCloudConflictVersionsAreMerged() async throws {
        var sim: SimulatedICloudFolder!
        let d = try TwoDevices(folder: { base in
            if sim == nil { sim = SimulatedICloudFolder(base) }
            return sim
        })
        let todo = Todo(title: "Shared")
        await d.mac.save(todo)
        try await d.mac.sync()
        try await d.phone.sync()

        // Both devices wrote the file while offline; iCloud kept the Mac's as current
        // and the phone's as a conflict version.
        var macVersion = todo; macVersion.priority = .high; macVersion.touch(d.clock.now + 10)
        var phoneVersion = todo; phoneVersion.tags = ["errand"]; phoneVersion.touch(d.clock.now + 20)
        try d.folder.write(todo.path, data: macVersion.encoded())
        sim.addConflictVersion(todo.path, phoneVersion.encoded())

        let r = try await d.phone.sync()
        #expect(r.conflicts.contains(todo.path))
        #expect(sim.unresolved.isEmpty)
        let t = try #require(await d.phone.get(Todo.self, todo.id))
        #expect(t.priority == .high)
        #expect(t.tags == ["errand"])
    }

    @Test func duplicateFileFromNameCollisionIsMergedAndRemoved() async throws {
        let d = try TwoDevices()
        let note = Note(title: "Dup", body: "one\n")
        await d.mac.save(note)
        try await d.mac.sync()

        var other = note; other.pinned = true; other.touch(d.clock.now + 5)
        try d.writeByHand(RecordPath(.note, "\(note.id) 2"), String(decoding: other.encoded(), as: UTF8.self))
        #expect(try d.files(.note).count == 2)

        try await d.phone.sync()
        #expect(try d.files(.note) == ["\(note.id).md"])
        #expect(await d.phone.get(Note.self, note.id)?.pinned == true)
        #expect(await d.phone.store.allPaths == [note.path])
    }
}
