import NetworkExtension
import SwiftUI

@MainActor final class Loopback: ObservableObject {
    private let identifier = "cc.longlab.pindrop.local.tunnel"
    private var manager: NETunnelProviderManager?
    @Published var state: NEVPNStatus = .invalid
    @Published var pending = false
    @Published var failure: String?
    var active: Bool { state == .connected || state == .connecting || state == .reasserting }
    var label: String {
        switch state {
        case .connected: return "已连接"
        case .connecting, .reasserting: return "正在连接"
        case .disconnecting: return "正在断开"
        default: return "未连接"
        }
    }
    private func load() async throws {
        manager = try await NETunnelProviderManager.loadAllFromPreferences().first {
            ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == identifier
        }
        update()
    }

    func refresh() async {
        guard !pending else { return }
        pending = true
        defer { pending = false }
        do { try await load() } catch { failure = error.localizedDescription }
    }

    func update() { state = manager?.connection.status ?? .invalid }

    private func wait(connected: Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(connected ? 15 : 6))
        repeat {
            update()
            if connected ? state == .connected : (state == .disconnected || state == .invalid) { return }
            try await Task.sleep(for: .milliseconds(150))
        } while clock.now < deadline
        throw Problem(connected ? "回环 VPN 连接超时，请检查系统 VPN 设置。" : "未确认回环 VPN 已断开，请在设置中检查。")
    }

    private func start() async throws {
        if state == .disconnecting { try await wait(connected: false) }
        if !active {
            let vpn = manager ?? NETunnelProviderManager()
            if manager == nil || !vpn.isEnabled {
                let config = NETunnelProviderProtocol()
                config.providerBundleIdentifier = identifier
                config.serverAddress = "10.7.0.1"
                vpn.protocolConfiguration = config
                vpn.localizedDescription = "PinDrop · 本机回环"
                vpn.isEnabled = true
                try await vpn.saveToPreferences()
                try await vpn.loadFromPreferences()
                manager = vpn
            }
            try vpn.connection.startVPNTunnel()
        }
        try await wait(connected: true)
    }

    private func stop() async throws {
        manager?.connection.stopVPNTunnel()
        try await wait(connected: false)
    }

    func perform(_ command: Command, phone: Phone, progress: (String) -> Void) async throws -> String {
        guard !pending else { throw Problem("正在更新 VPN 状态，请稍后重试。") }
        pending = true
        failure = nil
        defer { pending = false; update() }
        progress("正在连接回环 VPN…")
        try await load()
        let wasActive = active
        var connected = false
        let message: String
        do {
            try await start()
            connected = true
            progress("回环 VPN 已连接，正在请求定位服务…")
            message = try await phone.run(command)
        } catch {
            if case .clear = command, connected { throw error }
            if !wasActive {
                do { try await stop() }
                catch let cleanup { failure = cleanup.localizedDescription }
            }
            throw error
        }
        switch command {
        case .set:
            return message + " 请保持回环 VPN 开启，恢复实际定位后会自动断开。"
        case .clear: break
        case .check where !wasActive: break
        default: return message
        }
        progress(message + " 正在断开回环 VPN…")
        do {
            try await stop()
            return message + " 回环 VPN 已断开。"
        } catch {
            failure = error.localizedDescription
            return message + " " + error.localizedDescription
        }
    }

    func toggle() async {
        guard !pending else { return }
        pending = true
        defer { pending = false; update() }
        failure = nil
        do {
            try await load()
            if active { try await stop() } else { try await start() }
        } catch { failure = error.localizedDescription }
    }
}
