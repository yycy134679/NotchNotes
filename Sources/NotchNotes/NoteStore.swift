import Combine
import Foundation
@_exported import NotchNotesCore

@MainActor
final class NoteStore: ObservableObject {
    @Published private(set) var tabs: [NoteTab]
    @Published private(set) var activeTabID: UUID
    @Published private(set) var trashedTabs: [TrashedNoteTab]
    @Published private(set) var storageDirectoryURL: URL?
    @Published private(set) var isUsingCustomStorageDirectory: Bool

    var onStorageDirectoryChanged: ((URL) -> Void)?

    private static let saveDelay: TimeInterval = 0.18

    private let defaults: UserDefaults
    private let now: () -> Date
    private(set) var archiveURL: URL?
    private let persistenceQueue = DispatchQueue(label: "io.github.oiloil.NotchNotes.persistence")
    private var pendingSave: DispatchWorkItem?
    private var isDirty = false

    init(
        defaults: UserDefaults = NoteStore.defaultUserDefaults(),
        archiveURL: URL? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        let resolvedArchiveURL = archiveURL ?? NoteStorage.activeArchiveURL(defaults: defaults)
        self.defaults = defaults
        self.now = now
        self.archiveURL = resolvedArchiveURL
        self.storageDirectoryURL = resolvedArchiveURL?.deletingLastPathComponent().standardizedFileURL
        self.isUsingCustomStorageDirectory = NoteStorage.customDataDirectoryURL(in: defaults) != nil

        let initialState = Self.loadStateSynchronized(
            defaults: defaults,
            archiveURL: resolvedArchiveURL,
            now: now()
        )
        tabs = initialState.tabs
        activeTabID = initialState.activeTabID
        trashedTabs = initialState.trashedTabs

        if initialState.didPruneExpiredTrash
            || resolvedArchiveURL == nil
            || !FileManager.default.fileExists(atPath: resolvedArchiveURL!.path) {
            persistNow()
        }
    }

    var displayStoragePath: String {
        guard let path = storageDirectoryURL?.path, !path.isEmpty else {
            return ""
        }
        return (path as NSString).abbreviatingWithTildeInPath
    }

    var text: String {
        tabs[activeIndex].text
    }

    func updateText(_ nextText: String) {
        guard tabs[activeIndex].text != nextText else { return }
        tabs[activeIndex].text = nextText
        clampSelection(for: tabs[activeIndex].id)
        scheduleSave()
    }

    @discardableResult
    func updateText(_ nextText: String, for id: UUID) -> NoteTab? {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return nil }
        if tabs[index].text != nextText {
            tabs[index].text = nextText
            clampSelection(for: id)
            scheduleSave()
        }
        return tabs[index]
    }

    @discardableResult
    func appendText(_ appendedText: String, to id: UUID, insertNewlineIfNeeded: Bool = true) -> NoteTab? {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return nil }
        let current = tabs[index].text
        let needsNewline = insertNewlineIfNeeded && !current.isEmpty && !current.hasSuffix("\n")
        let nextText = needsNewline ? current + "\n" + appendedText : current + appendedText
        return updateText(nextText, for: id)
    }

    func clear() {
        updateText("")
        updateSelection(for: activeTabID, range: NSRange(location: 0, length: 0))
    }

    func addTab() {
        _ = addTab(text: "", select: true)
    }

    @discardableResult
    func addTab(text: String, select: Bool) -> NoteTab {
        let tab = NoteTab(text: text)
        tabs.append(tab)
        if select {
            activeTabID = tab.id
        }
        scheduleSave()
        return tab
    }

    func removeActiveTab() {
        removeTab(activeTabID)
    }

    func removeTab(_ id: UUID) {
        guard tabs.count > 1,
              let removedIndex = tabs.firstIndex(where: { $0.id == id }) else {
            return
        }

        let wasActive = id == activeTabID
        let removedTab = tabs.remove(at: removedIndex)
        let currentDate = now()
        trashedTabs = NoteStorage.pruningExpiredTrash(trashedTabs, now: currentDate)
        if NoteStorage.shouldMoveToTrash(removedTab) {
            trashedTabs.removeAll { $0.id == removedTab.id }
            trashedTabs.insert(
                TrashedNoteTab(tab: removedTab, deletedAt: currentDate, originalIndex: removedIndex),
                at: 0
            )
        }
        if wasActive {
            let nextIndex = min(removedIndex, tabs.count - 1)
            activeTabID = tabs[nextIndex].id
        }
        scheduleSave()
    }

    func restoreLastDeletedTab() {
        pruneExpiredTrash()
        guard let latest = trashedTabs.first else { return }
        restoreTrashedTab(latest.id)
    }

    func restoreTrashedTab(_ id: UUID) {
        let currentDate = now()
        let pruned = NoteStorage.pruningExpiredTrash(trashedTabs, now: currentDate)
        let didPrune = pruned != trashedTabs
        if didPrune {
            trashedTabs = pruned
        }
        guard let trashIndex = trashedTabs.firstIndex(where: { $0.id == id }) else {
            if didPrune {
                scheduleSave()
            }
            return
        }
        let entry = trashedTabs.remove(at: trashIndex)
        let insertionIndex = min(max(entry.originalIndex, 0), tabs.count)
        tabs.insert(entry.tab, at: insertionIndex)
        activeTabID = entry.tab.id
        scheduleSave()
    }

    func permanentlyDeleteTrashedTab(_ id: UUID) {
        guard let trashIndex = trashedTabs.firstIndex(where: { $0.id == id }) else { return }
        trashedTabs.remove(at: trashIndex)
        scheduleSave()
    }

    func emptyTrash() {
        guard !trashedTabs.isEmpty else { return }
        trashedTabs.removeAll()
        scheduleSave()
    }

    func pruneExpiredTrash() {
        let pruned = NoteStorage.pruningExpiredTrash(trashedTabs, now: now())
        guard pruned != trashedTabs else { return }
        trashedTabs = pruned
        scheduleSave()
    }

    func selectTab(_ id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        guard activeTabID != id else { return }
        activeTabID = id
        scheduleSave()
    }

    func moveTab(id: UUID, toIndex destinationIndex: Int) {
        guard let sourceIndex = tabs.firstIndex(where: { $0.id == id }) else { return }
        let clampedDestination = min(max(destinationIndex, 0), tabs.count - 1)
        guard sourceIndex != clampedDestination else { return }
        let tab = tabs.remove(at: sourceIndex)
        tabs.insert(tab, at: clampedDestination)
        scheduleSave()
    }

    func updateSelection(for id: UUID, range: NSRange) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let clamped = clampedRange(range, text: tabs[index].text)
        guard tabs[index].selectionLocation != clamped.location
                || tabs[index].selectionLength != clamped.length else {
            return
        }
        tabs[index].selectionLocation = clamped.location
        tabs[index].selectionLength = clamped.length
        scheduleSave()
    }

    func selectionRange(for id: UUID) -> NSRange {
        guard let tab = tabs.first(where: { $0.id == id }) else {
            return NSRange(location: 0, length: 0)
        }

        return clampedRange(
            NSRange(location: tab.selectionLocation ?? 0, length: tab.selectionLength ?? 0),
            text: tab.text
        )
    }

    func title(for id: UUID, language: AppLanguage = .english) -> String {
        let untitled = AppStrings(language: language).untitledNote
        guard let index = tabs.firstIndex(where: { $0.id == id }) else {
            return untitled
        }

        return NoteTitleExtractor.title(
            for: tabs[index].text,
            index: index,
            untitledPrefix: untitled
        )
    }

    func trashedTitle(for item: TrashedNoteTab, language: AppLanguage = .english) -> String {
        let untitled = AppStrings(language: language).untitledNote
        return NoteTitleExtractor.title(
            for: item.tab.text,
            index: max(item.originalIndex, 0),
            untitledPrefix: untitled
        )
    }

    var canRestoreDeletedNote: Bool {
        !trashedTabs.isEmpty
    }

    func flush(waitForDisk: Bool = true) {
        pendingSave?.cancel()
        pendingSave = nil
        if isDirty {
            persistNow()
        }
        if waitForDisk {
            persistenceQueue.sync {}
        }
    }

    func flushAsync() async {
        pendingSave?.cancel()
        pendingSave = nil
        guard isDirty else {
            await withCheckedContinuation { continuation in
                persistenceQueue.async {
                    continuation.resume()
                }
            }
            return
        }

        let savedAt = now()
        trashedTabs = NoteStorage.pruningExpiredTrash(trashedTabs, now: savedAt)
        let snapshot = PersistedNotes(
            tabs: tabs,
            activeTabID: activeTabID,
            trashedTabs: trashedTabs,
            savedAt: savedAt
        )
        isDirty = false

        guard let archiveData = try? JSONEncoder().encode(snapshot) else { return }
        NoteStorage.writeDefaultsSnapshot(snapshot, archiveData: archiveData, defaults: defaults)

        guard let targetArchiveURL = archiveURL else { return }
        await withCheckedContinuation { continuation in
            persistenceQueue.async {
                do {
                    try NoteStorage.writeArchiveFileLocked(archiveData, to: targetArchiveURL)
                } catch {
                    // UserDefaults remains the compatible recovery copy.
                }
                continuation.resume()
            }
        }
    }

    @discardableResult
    func switchStorageDirectory(
        to destinationDirectoryURL: URL,
        persistAsCustom: Bool = true
    ) throws -> StorageDirectorySwitchResult {
        let standardizedDestination = destinationDirectoryURL.standardizedFileURL
        let builtInDefault = NoteStorage.builtInDefaultDataDirectoryURL()?.standardizedFileURL
        let resolvedDestination = standardizedDestination.resolvingSymlinksInPath().standardizedFileURL
        let resolvedBuiltInDefault = builtInDefault?.resolvingSymlinksInPath().standardizedFileURL
        let shouldPersistCustom = persistAsCustom && resolvedDestination != resolvedBuiltInDefault

        if let currentDirectory = storageDirectoryURL?.standardizedFileURL,
           currentDirectory.resolvingSymlinksInPath().standardizedFileURL == resolvedDestination {
            NoteStorage.setCustomDataDirectoryURL(
                shouldPersistCustom ? standardizedDestination : nil,
                in: defaults,
                synchronize: true
            )
            isUsingCustomStorageDirectory = shouldPersistCustom
            return .unchanged(directoryURL: standardizedDestination)
        }

        // Validate destination before flushing or mutating any state.
        let validatedDirectory = try NoteStorage.validateWritableDirectory(standardizedDestination)

        // Ensure the current directory has the latest notes persisted on disk
        // so previous data is never lost regardless of switch outcome.
        flush(waitForDisk: true)
        let previousDirectoryURL = storageDirectoryURL?.standardizedFileURL
        let targetArchiveURL = validatedDirectory.appendingPathComponent("notes.json")

        let switchResult: StorageDirectorySwitchResult = try NoteStorage.withExclusiveFileLock(
            for: targetArchiveURL
        ) {
            if FileManager.default.fileExists(atPath: targetArchiveURL.path) {
                let existingSnapshot = try NoteStorage.readArchiveSnapshot(at: targetArchiveURL)
                let resolvedActiveID = existingSnapshot.tabs.contains(where: { $0.id == existingSnapshot.activeTabID })
                    ? existingSnapshot.activeTabID
                    : existingSnapshot.tabs[0].id
                let prunedTrash = NoteStorage.pruningExpiredTrash(existingSnapshot.trashedTabs, now: now())
                let normalizedSnapshot = PersistedNotes(
                    tabs: existingSnapshot.tabs,
                    activeTabID: resolvedActiveID,
                    trashedTabs: prunedTrash,
                    savedAt: existingSnapshot.savedAt
                )
                let archiveData: Data
                do {
                    archiveData = try JSONEncoder().encode(normalizedSnapshot)
                } catch {
                    throw StorageDirectoryError.migrationFailed(error.localizedDescription)
                }

                pendingSave?.cancel()
                pendingSave = nil
                isDirty = false
                archiveURL = targetArchiveURL
                storageDirectoryURL = validatedDirectory
                tabs = normalizedSnapshot.tabs
                activeTabID = resolvedActiveID
                trashedTabs = normalizedSnapshot.trashedTabs

                NoteStorage.writeDefaultsSnapshot(
                    normalizedSnapshot,
                    archiveData: archiveData,
                    defaults: defaults,
                    synchronize: true
                )
                NoteStorage.setCustomDataDirectoryURL(
                    shouldPersistCustom ? validatedDirectory : nil,
                    in: defaults,
                    synchronize: true
                )
                isUsingCustomStorageDirectory = shouldPersistCustom
                return .loadedExistingNotes(
                    directoryURL: validatedDirectory,
                    noteCount: normalizedSnapshot.tabs.count,
                    previousDirectoryURL: previousDirectoryURL
                )
            } else {
                let currentDate = now()
                trashedTabs = NoteStorage.pruningExpiredTrash(trashedTabs, now: currentDate)
                let snapshot = PersistedNotes(
                    tabs: tabs,
                    activeTabID: activeTabID,
                    trashedTabs: trashedTabs,
                    savedAt: currentDate
                )
                let archiveData: Data
                do {
                    archiveData = try JSONEncoder().encode(snapshot)
                    try archiveData.write(to: targetArchiveURL, options: .atomic)
                } catch {
                    throw StorageDirectoryError.migrationFailed(error.localizedDescription)
                }

                pendingSave?.cancel()
                pendingSave = nil
                isDirty = false
                archiveURL = targetArchiveURL
                storageDirectoryURL = validatedDirectory

                Self.migrateImagesDirectoryIfNeeded(
                    from: previousDirectoryURL,
                    to: validatedDirectory
                )

                NoteStorage.writeDefaultsSnapshot(
                    snapshot,
                    archiveData: archiveData,
                    defaults: defaults,
                    synchronize: true
                )
                NoteStorage.setCustomDataDirectoryURL(
                    shouldPersistCustom ? validatedDirectory : nil,
                    in: defaults,
                    synchronize: true
                )
                isUsingCustomStorageDirectory = shouldPersistCustom
                return .migratedCurrentNotes(
                    directoryURL: validatedDirectory,
                    noteCount: tabs.count
                )
            }
        }

        onStorageDirectoryChanged?(validatedDirectory)
        return switchResult
    }

    private static func migrateImagesDirectoryIfNeeded(
        from sourceBaseURL: URL?,
        to destinationBaseURL: URL
    ) {
        guard let sourceBaseURL else { return }
        let fileManager = FileManager.default
        let sourceImagesURL = sourceBaseURL
            .appendingPathComponent("Images", isDirectory: true)
            .resolvingSymlinksInPath()
            .standardizedFileURL
        let destinationImagesURL = destinationBaseURL
            .appendingPathComponent("Images", isDirectory: true)
            .resolvingSymlinksInPath()
            .standardizedFileURL

        guard sourceImagesURL != destinationImagesURL else { return }
        // Guard against recursive nesting if destination lies inside source Images/.
        guard !destinationImagesURL.path.hasPrefix(sourceImagesURL.path + "/") else { return }

        var sourceIsDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: sourceImagesURL.path, isDirectory: &sourceIsDirectory),
              sourceIsDirectory.boolValue else {
            return
        }

        guard let contents = try? fileManager.contentsOfDirectory(
            at: sourceImagesURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ), !contents.isEmpty else {
            return
        }

        do {
            try fileManager.createDirectory(at: destinationImagesURL, withIntermediateDirectories: true)
        } catch {
            return
        }

        for itemURL in contents {
            let values = try? itemURL.resourceValues(forKeys: [.isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            let targetURL = destinationImagesURL.appendingPathComponent(itemURL.lastPathComponent)
            guard !fileManager.fileExists(atPath: targetURL.path) else { continue }
            try? fileManager.copyItem(at: itemURL, to: targetURL)
        }
    }

    @discardableResult
    func resetStorageDirectoryToDefault(
        defaultDirectoryURL: URL? = nil
    ) throws -> StorageDirectorySwitchResult {
        guard let target = defaultDirectoryURL ?? NoteStorage.defaultDataDirectoryURL() else {
            throw StorageDirectoryError.defaultDirectoryUnavailable
        }
        return try switchStorageDirectory(to: target, persistAsCustom: false)
    }

    func reloadFromDiskIfClean() {
        guard !isDirty, pendingSave == nil else { return }
        let latest = Self.loadStateSynchronized(defaults: defaults, archiveURL: archiveURL, now: now())
        if tabs != latest.tabs {
            tabs = latest.tabs
        }
        if activeTabID != latest.activeTabID {
            activeTabID = latest.activeTabID
        }
        if trashedTabs != latest.trashedTabs {
            trashedTabs = latest.trashedTabs
        }
        if latest.didPruneExpiredTrash {
            persistNow()
        }
    }

    private var activeIndex: Int {
        tabs.firstIndex { $0.id == activeTabID } ?? 0
    }

    private func clampSelection(for id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let range = NSRange(location: tabs[index].selectionLocation ?? 0, length: tabs[index].selectionLength ?? 0)
        let clamped = clampedRange(range, text: tabs[index].text)
        tabs[index].selectionLocation = clamped.location
        tabs[index].selectionLength = clamped.length
    }

    private func clampedRange(_ range: NSRange, text: String) -> NSRange {
        let clamped = NoteStorage.clampedSelection(
            location: range.location,
            length: range.length,
            for: text
        )
        return NSRange(location: clamped.0, length: clamped.1)
    }

    private func scheduleSave() {
        isDirty = true
        pendingSave?.cancel()
        let save = DispatchWorkItem { [weak self] in
            self?.pendingSave = nil
            self?.persistNow()
        }
        pendingSave = save
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.saveDelay, execute: save)
    }

    private func persistNow() {
        isDirty = false
        let savedAt = now()
        trashedTabs = NoteStorage.pruningExpiredTrash(trashedTabs, now: savedAt)
        let snapshot = PersistedNotes(
            tabs: tabs,
            activeTabID: activeTabID,
            trashedTabs: trashedTabs,
            savedAt: savedAt
        )

        guard let archiveData = try? JSONEncoder().encode(snapshot) else { return }
        NoteStorage.writeDefaultsSnapshot(snapshot, archiveData: archiveData, defaults: defaults)

        guard let targetArchiveURL = archiveURL else { return }
        persistenceQueue.async {
            do {
                try NoteStorage.writeArchiveFileLocked(archiveData, to: targetArchiveURL)
            } catch {
                // UserDefaults remains the compatible recovery copy.
            }
        }
    }

    private static func loadStateSynchronized(
        defaults: UserDefaults,
        archiveURL: URL?,
        now: Date = Date()
    ) -> LoadedNotesState {
        guard let archiveURL else {
            return NoteStorage.loadInitialNotesState(defaults: defaults, archiveURL: nil, now: now)
        }
        return (try? NoteStorage.withExclusiveFileLock(for: archiveURL) {
            NoteStorage.loadInitialNotesState(defaults: defaults, archiveURL: archiveURL, now: now)
        }) ?? NoteStorage.loadInitialNotesState(defaults: defaults, archiveURL: archiveURL, now: now)
    }

    static func defaultUserDefaults() -> UserDefaults {
        NoteStorage.resolveUserDefaults()
    }

    static func defaultArchiveURL(defaults: UserDefaults = defaultUserDefaults()) -> URL? {
        NoteStorage.activeArchiveURL(defaults: defaults)
    }
}
