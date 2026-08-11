import Foundation

public final class OpenCodeFileWatcher: @unchecked Sendable {
    public var onChange: (() -> Void)?
    public var debounceInterval: TimeInterval = 0.3

    private let queue: DispatchQueue
    private var dbSource: DispatchSourceFileSystemObject?
    private var walSource: DispatchSourceFileSystemObject?
    private var dbDirSource: DispatchSourceFileSystemObject?
    private var dbDirFD: Int32?
    private var dbFD: Int32?
    private var walFD: Int32?
    private var lastFire: Date = .distantPast
    private var pendingWork: DispatchWorkItem?
    private var watchedDBPath: String?
    private var watchedWALPath: String?

    public init(queue: DispatchQueue = DispatchQueue(label: "opencode.filewatch", qos: .utility)) {
        self.queue = queue
    }

    public func startWatching(databaseURL: URL) {
        stopWatching()
        let dbPath = databaseURL.path
        let walPath = databaseURL.path + "-wal"
        let dirPath = databaseURL.deletingLastPathComponent().path
        watchedDBPath = dbPath
        watchedWALPath = walPath

        // Watch the parent directory for WAL creation/deletion/rename events.
        let dirFD = open(dirPath, O_EVTONLY)
        guard dirFD >= 0 else { return }
        dbDirFD = dirFD
        let dirSrc = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: dirFD,
            eventMask: [.write, .rename, .delete, .extend],
            queue: queue
        )
        dirSrc.setEventHandler { [weak self] in
            self?.handleChange()
        }
        dirSrc.setCancelHandler { [weak self] in
            if let fd = self?.dbDirFD { close(fd) }
            self?.dbDirFD = nil
        }
        dirSrc.resume()
        dbDirSource = dirSrc

        // Watch DB file for writes
        let fd = open(dbPath, O_EVTONLY)
        if fd >= 0 {
            dbFD = fd
            let src = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .extend],
                queue: queue
            )
            src.setEventHandler { [weak self] in
                self?.handleChange()
            }
            src.setCancelHandler { [weak self] in
                if let fd = self?.dbFD { close(fd) }
                self?.dbFD = nil
            }
            src.resume()
            dbSource = src
        }

        // Watch WAL file for writes (WAL mode writes mainly here)
        let wfd = open(walPath, O_EVTONLY)
        if wfd >= 0 {
            walFD = wfd
            let src = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: wfd,
                eventMask: [.write, .extend, .rename, .delete],
                queue: queue
            )
            src.setEventHandler { [weak self] in
                self?.handleChange()
            }
            src.setCancelHandler { [weak self] in
                if let fd = self?.walFD { close(fd) }
                self?.walFD = nil
            }
            src.resume()
            walSource = src
        }
    }

    public func stopWatching() {
        dbSource?.cancel()
        dbSource = nil
        walSource?.cancel()
        walSource = nil
        dbDirSource?.cancel()
        dbDirSource = nil
        pendingWork?.cancel()
        pendingWork = nil
    }

    public func fileDidChange(databaseURL: URL) -> Bool {
        let dbPath = databaseURL.path
        let walPath = databaseURL.path + "-wal"
        let fm = FileManager.default
        if let attrs = try? fm.attributesOfItem(atPath: walPath),
           let mtime = attrs[.modificationDate] as? Date {
            return Date().timeIntervalSince(mtime) < 2
        }
        if let attrs = try? fm.attributesOfItem(atPath: dbPath),
           let mtime = attrs[.modificationDate] as? Date {
            return Date().timeIntervalSince(mtime) < 2
        }
        return false
    }

    private func handleChange() {
        pendingWork?.cancel()
        let now = Date()
        let elapsed = now.timeIntervalSince(lastFire)
        let remaining = debounceInterval - elapsed
        if remaining <= 0 {
            lastFire = now
            onChange?()
        } else {
            let work = DispatchWorkItem { [weak self] in
                self?.lastFire = Date()
                self?.onChange?()
            }
            pendingWork = work
            queue.asyncAfter(deadline: .now() + remaining, execute: work)
        }
    }

    deinit {
        stopWatching()
    }
}
