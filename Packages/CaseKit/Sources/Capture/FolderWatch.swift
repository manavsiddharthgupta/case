import Foundation

/// Calls back soon after files are added to, renamed in or removed from a folder. macOS tells Case when it
/// happens, so nothing is checked while the folder is quiet; a burst of changes makes one call.
public final class FolderWatch: @unchecked Sendable {
    private let source: DispatchSourceFileSystemObject
    private var pending: DispatchWorkItem?
    private let queue = DispatchQueue(label: "com.manav.case.folder-watch")

    /// Nil when the folder can't be opened.
    public init?(_ folder: URL, after delay: TimeInterval = 1, onChange: @escaping @Sendable () -> Void) {
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename, .delete], queue: queue)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            pending?.cancel()
            let call = DispatchWorkItem(block: onChange)
            pending = call
            queue.asyncAfter(deadline: .now() + delay, execute: call)
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
    }

    deinit {
        source.cancel()
    }
}
