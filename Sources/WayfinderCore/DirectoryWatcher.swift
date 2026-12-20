// 基于 DispatchSource (O_EVTONLY) 的轻量目录监听，带防抖刷新

import Dispatch
import Foundation

public final class DirectoryWatcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.wayfinder.directorywatcher", qos: .utility)
    private let debounceInterval: TimeInterval
    private let maxStormCoalesceInterval: TimeInterval

    // 以下所有可变状态均只在 `queue` 内串行访问，彻底消除跨线程数据竞争
    private var fileDescriptor: Int32 = -1
    private var source: DispatchSourceFileSystemObject?
    private var debounceWorkItem: DispatchWorkItem?
    private var burstStartTime: Date?
    private var watchedURL: URL?
    private var changeHandler: (@Sendable () -> Void)?

    public init(debounceInterval: TimeInterval = 0.28, maxStormCoalesceInterval: TimeInterval = 1.2) {
        self.debounceInterval = debounceInterval
        self.maxStormCoalesceInterval = maxStormCoalesceInterval
    }

    deinit {
        stop()
    }

    /// 开始监听指定目录的写入/重命名/删除事件（全状态串行化在私有队列，目录被重命名/重建后自动重挂）
    public func watch(url: URL, onChange: @escaping @Sendable () -> Void) {
        let stdURL = url.standardizedFileURL
        queue.async { [weak self] in
            guard let self else { return }
            self.stopOnQueue()
            self.watchedURL = stdURL
            self.changeHandler = onChange
            self.attachOnQueue(url: stdURL, onChange: onChange)
        }
    }

    /// 停止监听并释放文件描述符
    public func stop() {
        queue.async { [weak self] in
            self?.stopOnQueue()
        }
    }

    private func attachOnQueue(url: URL, onChange: @escaping @Sendable () -> Void) {
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        fileDescriptor = fd

        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend, .attrib],
            queue: queue
        )

        src.setEventHandler { [weak self, weak src] in
            guard let self, let src else { return }
            let flags = src.data
            let needsReattach = flags.contains(.rename) || flags.contains(.delete)
            let now = Date()

            if let start = self.burstStartTime, now.timeIntervalSince(start) >= self.maxStormCoalesceInterval {
                self.debounceWorkItem?.cancel()
                self.debounceWorkItem = nil
                self.burstStartTime = nil
                onChange()
                if needsReattach {
                    self.reattachIfNeededOnQueue()
                }
                return
            }

            if self.burstStartTime == nil {
                self.burstStartTime = now
            }
            self.debounceWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.burstStartTime = nil
                self.debounceWorkItem = nil
                onChange()
                if needsReattach {
                    self.reattachIfNeededOnQueue()
                }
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

    private func reattachIfNeededOnQueue() {
        guard let url = watchedURL, let handler = changeHandler else { return }
        if let src = source {
            source = nil
            fileDescriptor = -1
            src.cancel()
        }
        if SystemIntegrationService.pathExistsNoFollow(url) {
            attachOnQueue(url: url, onChange: handler)
        }
    }

    private func stopOnQueue() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        burstStartTime = nil
        watchedURL = nil
        changeHandler = nil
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
