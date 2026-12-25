import Foundation
import SwiftUI
import UIKit

@MainActor final class Pairing: NSObject, ObservableObject, @preconcurrency NetServiceDelegate {
    @Published private(set) var running = false
    @Published private(set) var message = ""
    private var service: NetService?
    private var background: UIBackgroundTaskIdentifier = .invalid
    private var attempt: UUID?
    private var worker: Task<Data, Error>?
    private var timeout: Task<Void, Never>?

    func start(phone: Phone) {
        guard !running, !phone.paired else { return }
        let id = UUID()
        attempt = id
        running = true
        message = "正在准备配对，请允许访问本地网络。"
        background = UIApplication.shared.beginBackgroundTask(withName: "本机配对") { [weak self] in
            Task { @MainActor in
                guard self?.attempt == id else { return }
                self?.finish("后台时间已到，请回到 PinDrop 重试。")
            }
        }
        timeout = Task {
            try? await Task.sleep(for: .seconds(90))
            if attempt == id { finish("配对超时，请检查 Wi-Fi 和本地网络权限后重试。") }
        }
        Task {
            guard attempt == id else { return }
            #if targetEnvironment(simulator)
            finish("请在 iOS 27 或更新版本的真机上配对。")
            #else
            do {
                let job = Task.detached(priority: .userInitiated) {
                    try await LocalHost().pair { [weak self] name, port, txt in
                        guard let self, self.attempt == id else { throw CancellationError() }
                        let service = NetService(domain: "", type: "_remotepairing-pairable-host._tcp.", name: name, port: port)
                        self.service = service
                        service.delegate = self
                        service.setTXTRecord(NetService.data(fromTXTRecord: txt))
                        service.publish(options: .noAutoRename)
                    }
                }
                worker = job
                let data = try await job.value
                guard attempt == id else { return }
                service?.stop()
                timeout?.cancel()
                attempt = nil
                message = "正在保存本机配对记录…"
                _ = try await phone.run(.pair(data))
                finish("配对成功，可直接测试连接。")
            } catch {
                if attempt == id || (running && attempt == nil) { finish(error.localizedDescription) }
            }
            #endif
        }
    }

    func netServiceDidPublish(_ sender: NetService) {
        guard service === sender else { return }
        message = "打开系统设置 → 隐私与安全性 → 开发者模式，选择与 PinDrop 配对。确认后返回这里。"
    }

    func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) {
        if service === sender { finish("无法发布配对服务，请允许本地网络访问并开启 Wi-Fi。") }
    }

    func cancel() {
        if attempt != nil { finish("已取消配对。") }
    }

    private func finish(_ text: String) {
        attempt = nil
        timeout?.cancel()
        worker?.cancel()
        worker = nil
        service?.stop()
        service = nil
        if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
        background = .invalid
        message = text
        running = false
    }
}

#if !targetEnvironment(simulator)
private final class LocalHost {
    private func check(_ error: UnsafeMutablePointer<IdeviceFfiError>?) throws {
        if let error {
            defer { idevice_error_free(error) }
            throw Problem("本机配对失败（\(error.pointee.code)），请检查开发者模式后重试。")
        }
    }

    private func address(_ fd: Int32, peer: Bool = false) throws -> sockaddr_in {
        var address = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let result = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                peer ? getpeername(fd, $0, &length) : getsockname(fd, $0, &length)
            }
        }
        guard result == 0 else { throw Problem("无法读取本机网络地址。") }
        return address
    }

    func pair(publish: @MainActor (String, Int32, [String: Data]) throws -> Void) async throws -> Data {
        var host: OpaquePointer?
        var id: UnsafeMutablePointer<CChar>?
        var bytes: UnsafeMutablePointer<UInt8>?
        var count: UInt = 0
        try check(pairable_host_prepare("PinDrop", nil, true, &host, &id, &bytes, &count, nil))
        defer {
            pairable_host_free(host)
            idevice_string_free(id)
            idevice_data_free(bytes, count)
        }
        guard let host, let id, let bytes else { throw Problem("无法准备配对服务。") }
        let plist = try PropertyListSerialization.propertyList(from: Data(bytes: bytes, count: Int(count)), format: nil)
        guard let fields = plist as? [String: Any] else { throw Problem("配对服务信息无效。") }
        let txt = fields.mapValues { $0 as? Data ?? Data(String(describing: $0).utf8) }
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        guard listener >= 0 else { throw Problem("无法创建本机连接。") }
        defer { Darwin.close(listener) }
        var local = sockaddr_in()
        local.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        local.sin_family = sa_family_t(AF_INET)
        let bound = withUnsafePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(listener, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(listener, 1) == 0 else { throw Problem("无法开启本机配对。") }
        let port = try address(listener).sin_port
        try await publish(String(cString: id), Int32(UInt16(bigEndian: port)), txt)
        var poller = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
        while true {
            try Task.checkCancellation()
            let ready = poll(&poller, 1, 250)
            if ready < 0 { throw Problem("配对连接中断。") }
            if ready == 0 { continue }
            let fd = accept(listener, nil, nil)
            guard fd >= 0 else { throw Problem("无法接收配对请求。") }
            defer { Darwin.close(fd) }
            guard try address(fd, peer: true).sin_addr.s_addr == address(fd).sin_addr.s_addr else { continue }
            let timerQueue = DispatchQueue(label: "PinDrop.pairing.timeout")
            let timer = DispatchSource.makeTimerSource(queue: timerQueue)
            timer.schedule(deadline: .now() + 25)
            timer.setEventHandler { shutdown(fd, SHUT_RDWR) }
            timer.resume()
            defer {
                timer.cancel()
                timerQueue.sync {}
            }
            var record: OpaquePointer?
            let error = await withTaskCancellationHandler {
                pairable_host_accept_fd(host, fd, { _, _ in }, nil, nil, &record)
            } onCancel: {
                timer.schedule(deadline: .now())
            }
            try check(error)
            guard let record else { throw Problem("未收到配对记录。") }
            defer { rp_pairing_file_free(record) }
            var output: UnsafeMutablePointer<UInt8>?
            var length: UInt = 0
            try check(rp_pairing_file_to_bytes(record, &output, &length))
            guard let output else { throw Problem("无法保存配对记录。") }
            defer { idevice_data_free(output, length) }
            return Data(bytes: output, count: Int(length))
        }
    }
}
#endif
