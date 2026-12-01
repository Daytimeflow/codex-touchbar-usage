import Foundation
import CoreServices

@MainActor
final class LogChangeMonitor {
    private var stream: FSEventStreamRef?
    private var pending: Set<String> = []
    private var rescan = false
    private var delivery: DispatchWorkItem?
    private let fileExtensions: Set<String>
    private let onChange: ([String], Bool) -> Void

    init(root: URL, fileExtensions: Set<String> = ["jsonl"], onChange: @escaping ([String], Bool) -> Void) {
        self.fileExtensions = fileExtensions
        self.onChange = onChange
        var context = FSEventStreamContext(version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, context, count, eventPaths, flags, _ in
            guard let context else { return }
            let monitor = Unmanaged<LogChangeMonitor>.fromOpaque(context).takeUnretainedValue()
            let pointers = eventPaths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
            var paths: [String] = []
            var rescan = false
            let dropped = UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
                | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagRootChanged)
            for index in 0..<count {
                if flags[index] & dropped != 0 { rescan = true }
                paths.append(String(cString: pointers[index]))
            }
            Task { @MainActor in monitor.receive(paths, rescan: rescan) }
        }
        let options = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot
            | kFSEventStreamCreateFlagNoDefer)
        stream = FSEventStreamCreate(nil, callback, &context, [root.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.2, options)
        if let stream {
            FSEventStreamSetDispatchQueue(stream, .main)
            if !FSEventStreamStart(stream) { stop() }
        }
    }

    func stop() {
        delivery?.cancel()
        delivery = nil
        pending.removeAll()
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
    }

    private func receive(_ paths: [String], rescan: Bool) {
        guard stream != nil else { return }
        pending.formUnion(paths.filter { fileExtensions.contains(($0 as NSString).pathExtension) })
        self.rescan = self.rescan || rescan
        if pending.count > 128 { pending.removeAll(); self.rescan = true }
        guard delivery == nil, !pending.isEmpty || self.rescan else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let paths = Array(self.pending)
            let rescan = self.rescan
            self.pending.removeAll()
            self.rescan = false
            self.delivery = nil
            self.onChange(paths, rescan)
        }
        delivery = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }
}
