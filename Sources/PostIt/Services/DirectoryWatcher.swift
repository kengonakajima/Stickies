import Foundation

/// Watches a directory using both DispatchSource (for instant add/delete/rename)
/// and a lightweight 1-second timer (for in-place edits that don't trigger directory vnode events).
@MainActor
final class DirectoryWatcher {
    private var fileDescriptor: Int32 = -1
    private var source: DispatchSourceFileSystemObject?
    private var timer: Timer?
    private let onChange: @MainActor () -> Void

    init(onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
    }

    func start(watching url: URL) {
        stop()

        let fd = open(url.path, O_EVTONLY)
        if fd >= 0 {
            self.fileDescriptor = fd
            let src = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .delete, .rename, .extend, .attrib],
                queue: .main
            )
            src.setEventHandler { [weak self] in
                self?.onChange()
            }
            src.setCancelHandler {
                close(fd)
            }
            src.resume()
            self.source = src
        }

        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.onChange()
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil

        if let source {
            source.cancel()
            self.source = nil
            self.fileDescriptor = -1
        } else if fileDescriptor >= 0 {
            close(fileDescriptor)
            fileDescriptor = -1
        }
    }
}
