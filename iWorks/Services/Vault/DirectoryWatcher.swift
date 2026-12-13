import Foundation
import CoreServices

/// 目录变更监听（FSEvents）。
///
/// 功能规格要求「文件系统事件 + 500ms 去抖」，而不是轮询：
/// 笔记软件写完、同步客户端落地，都能在一个去抖窗口内合并成一次增量扫描。
final class DirectoryWatcher {

    private let url: URL
    private let handler: () -> Void
    private var stream: FSEventStreamRef?
    private var debounce: DispatchWorkItem?

    init(url: URL, handler: @escaping () -> Void) {
        self.url = url
        self.handler = handler
    }

    deinit { stop() }

    func start() {
        guard stream == nil else { return }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let flags = UInt32(
            kFSEventStreamCreateFlagUseCFTypes
            | kFSEventStreamCreateFlagFileEvents
            | kFSEventStreamCreateFlagNoDefer
        )

        // FSEvents 不跟随软链：`/tmp`、外置盘挂载点、iCloud 软链都要先解成真实路径，
        // 否则监听会静默失效（表现为「改了文件但列表不刷新」）。
        let watchPath = url.resolvingSymlinksInPath().path

        let created = FSEventStreamCreate(
            kCFAllocatorDefault,
            { _, info, _, _, _, _ in
                guard let info else { return }
                Unmanaged<DirectoryWatcher>.fromOpaque(info).takeUnretainedValue().schedule()
            },
            &context,
            [watchPath] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.5,
            flags
        )

        guard let created else { return }
        stream = created
        FSEventStreamScheduleWithRunLoop(created, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        FSEventStreamStart(created)
    }

    func stop() {
        debounce?.cancel()
        debounce = nil
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    /// FSEvents 已按 latency 合并过一轮，这里再做一次 500ms 去抖，避免同步客户端连续写入触发多次扫描。
    private func schedule() {
        debounce?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.debounce = nil
            self.handler()
        }
        debounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }
}
