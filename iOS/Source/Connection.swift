import Foundation
import Network
import CoreLocation

struct Problem: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

// Resolve only the local service. Never send pairing material to a discovered LAN peer.
private final class Discovery: @unchecked Sendable {
    let queue = DispatchQueue(label: "PinDrop.discovery")
    let browser = NWBrowser(for: .bonjour(type: "_remotepairing._tcp", domain: "local."), using: .tcp)
    var connection: NWConnection?
    var port: UInt16?
    let done = DispatchSemaphore(value: 0)
    func resolve() -> UInt16 {
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self, self.connection == nil,
                  let service = results.first(where: { $0.interfaces.contains { $0.type == .loopback } }) ?? results.first else { return }
            let link = NWConnection(to: service.endpoint, using: .tcp)
            self.connection = link
            link.stateUpdateHandler = { [weak self, weak link] _ in
                if case let .hostPort(_, p) = link?.currentPath?.remoteEndpoint {
                    self?.port = p.rawValue
                    self?.done.signal()
                }
            }
            link.start(queue: self.queue)
        }
        browser.start(queue: queue)
        _ = done.wait(timeout: .now() + 3)
        return queue.sync {
            browser.cancel()
            connection?.cancel()
            return port ?? 49152
        }
    }
}

enum Command { case pair(Data), check, set(CLLocationCoordinate2D), clear, load(URL), forget }

// All native handles are confined to the serial device queue.
final class Phone: @unchecked Sendable {
    private let queue = DispatchQueue(label: "PinDrop.device", qos: .userInitiated)
    private let file = URL.applicationSupportDirectory.appendingPathComponent("pairing.plist")
    var paired: Bool { FileManager.default.fileExists(atPath: file.path) }

    func discardDisconnectedSession() {
        #if !targetEnvironment(simulator)
        queue.async { self.close() }
        #endif
    }

    func run(_ command: Command) async throws -> String {
        try await withCheckedThrowingContinuation { reply in
            queue.async { reply.resume(with: Result { try self.perform(command) }) }
        }
    }
    #if targetEnvironment(simulator)
    private func perform(_ command: Command) throws -> String {
        throw Problem("模拟器仅支持地图预览，请在真机上运行。")
    }
    #else
    private var adapter: OpaquePointer?
    private var handshake: OpaquePointer?
    private var service: OpaquePointer?
    private func close() {
        if let service { location_simulation_free(service) }
        if let handshake { rsd_handshake_free(handshake) }
        if let adapter { adapter_free(adapter) }
        service = nil
        handshake = nil
        adapter = nil
    }
    private func check(_ error: UnsafeMutablePointer<IdeviceFfiError>?, _ message: String) throws {
        if let error {
            defer { idevice_error_free(error) }
            throw Problem("\(message)（\(error.pointee.code) / \(error.pointee.sub_code)）")
        }
    }
    private func load(_ url: URL) throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        return try save(data)
    }
    private func save(_ data: Data) throws -> String {
        guard !data.isEmpty, data.count < 1024 * 1024 else { throw Problem("文件大小不符合配对文件格式。") }
        var pair: OpaquePointer?
        try data.withUnsafeBytes { bytes in
            try check(rp_pairing_file_from_bytes(bytes.bindMemory(to: UInt8.self).baseAddress, UInt(data.count), &pair), "需要有效的远程配对文件")
        }
        guard let pair else { throw Problem("无法读取配对文件。") }
        rp_pairing_file_free(pair)
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = file
        var directory = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        try data.write(to: destination, options: [.atomic, .completeFileProtection])
        close()
        return "已导入，可直接测试连接。"
    }
    private func connect() throws {
        guard paired else { throw Problem("请先导入本机的远程配对文件。") }
        var pair: OpaquePointer?
        try check(rp_pairing_file_read(file.path, &pair), "无法读取配对文件")
        guard let pair else { throw Problem("配对文件无效。") }
        defer { rp_pairing_file_free(pair) }
        var endpoint = sockaddr_in()
        endpoint.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        endpoint.sin_family = UInt8(AF_INET)
        endpoint.sin_port = Discovery().resolve().bigEndian
        inet_pton(AF_INET, "10.7.0.1", &endpoint.sin_addr)
        let error = withUnsafePointer(to: &endpoint) { address in
            address.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                tunnel_create_rppairing($0, socklen_t(MemoryLayout<sockaddr_in>.size), "PinDrop", pair, nil, nil, &adapter, &handshake)
            }
        }
        try check(error, "连接失败，请检查回环 VPN、Wi-Fi 和配对文件")
        var server: OpaquePointer?
        try check(remote_server_connect_rsd(adapter, handshake, &server), "开发者服务不可用，请检查开发者模式和开发者磁盘映像")
        try check(location_simulation_new(server, &service), "定位服务不可用")
        guard service != nil else { throw Problem("未取得定位服务。") }
    }
    private func perform(_ command: Command) throws -> String {
        switch command {
        case .pair(let data):
            guard !paired else { throw Problem("已有配对记录，请先移除旧记录。") }
            return try save(data)
        case .load(let url): return try load(url)
        case .forget:
            if paired { try FileManager.default.removeItem(at: file) }
            close()
            return "本机配对文件已移除。"
        default: break
        }
        do {
            if case .check = command, service != nil {
                return "已有定位会话，已保留当前连接。"
            }
            if service == nil { try connect() }
            switch command {
            case .set(let point):
                guard CLLocationCoordinate2DIsValid(point) else { throw Problem("坐标无效。") }
                try check(location_simulation_set(service, point.latitude, point.longitude), "设置失败，请重试")
                return "已发送模拟定位，请在手机地图中确认。"
            case .clear:
                try check(location_simulation_clear(service), "恢复失败，请重新连接后再试")
                close()
                return "已请求恢复实际定位，请在手机地图中确认。"
            default:
                close()
                return "定位服务测试成功。"
            }
        } catch {
            close()
            throw error
        }
    }
    #endif
}
