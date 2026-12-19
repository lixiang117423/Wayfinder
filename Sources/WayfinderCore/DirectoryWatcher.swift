// 基于 DispatchSource (O_EVTONLY) 的轻量目录监听，带防抖刷新

import Dispatch
import Foundation

public final class DirectoryWatcher {
    private var fileDescriptor: Int32 = -1
    private var source: DispatchSourceFileSystemObject?
    private var debounceWorkItem: DispatchWorkItem?
    private let queue = DispatchQueue(label: "com.wayfinder.directorywatcher", qos: .utility)
    private let debounceInterval: TimeInterval
    private let maxStormCoalesceInterval: TimeInterval
    private var burstStartTime: Date?

    public init(debounceInterval: TimeInterval = 0.28, maxStormCoalesceInterval: TimeInterval = 1.2) {
        self.debounceInterval = debounceInterval
        self.maxStormCoalesceInterval = maxStormCoalesceInterval
    }

    deinit {
        stop()
    }

    /// 开始监听指定目录的写入/重命名/删除事件（内置事件风暴防抖与最长合并窗口）
    public func watch(url: URL, onChange: @escaping @Sendable () -> Void) {
        stop()

        let fd = open(url.standardizedFileURL.path, O_EVTONLY)
        guard fd >= 0 else { return }
        fileDescriptor = fd

        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend, .attrib],
            queue: queue
        )

        src.setEventHandler { [weak self] in
            guard let self else { return }
            let now = Date()
            if let start = self.burstStartTime, now.timeIntervalSince(start) >= self.maxStormCoalesceInterval {
                // 持续高并发写入风暴（如 rsync/构建）期间，按上限周期性刷一次避免永远饥饿
                self.debounceWorkItem?.cancel()
                self.debounceWorkItem = nil
                self.burstStartTime = nil
                onChange()
                return
            }
            if self.burstStartTime == nil {
                self.burstStartTime = now
            }
            self.debounceWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.burstStartTime = nil
                onChange()
            }
            self.debounceWorkItem = work
            self.queue.asyncAfter(deadline: .now() + self.debounceInterval, execute: work)
        }

        src.setCancelHandler {
            close(fd)
        }

        source = src
        src.resume()
    }

    /// 停止监听并释放文件描述符
    public func stop() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        if let src = source {
            source = nil
            fileDescriptor = -1
            src.cancel()
        } else if fileDescriptor >= 0 {
            close(fileDescriptor)
            fileDescriptor = -1
        }
    }
}
