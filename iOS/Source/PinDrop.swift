import NetworkExtension
import SwiftUI
import MapKit
import UniformTypeIdentifiers

@main struct PinDrop: App {
    var body: some Scene { WindowGroup { MapScreen() } }
}

struct MapScreen: View {
    @StateObject private var pairing = Pairing()
    @StateObject private var vpn = Loopback()
    @State private var phone = Phone()
    @State private var camera: MapCameraPosition = .automatic
    @State private var point: CLLocationCoordinate2D?
    @State private var name = "地图选点"
    @State private var query = ""
    @State private var results: [MKMapItem] = []
    @State private var search: MKLocalSearch?
    @State private var setup = false
    @State private var importing = false
    @State private var remove = false
    @State private var busy = false
    @State private var status = ""
    @State private var simulated: String?
    @State private var failed = false
    @FocusState private var typing: Bool

    func select(_ value: CLLocationCoordinate2D, title: String = "地图选点", focus: Bool = false) {
        guard !busy, CLLocationCoordinate2DIsValid(value) else { return }
        search?.cancel()
        search = nil
        results = []
        typing = false
        point = value
        name = title
        status = ""
        if focus { camera = .region(.init(center: value, latitudinalMeters: 1200, longitudinalMeters: 1200)) }
    }
    func find() {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        typing = false
        search?.cancel()
        results = []
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = term
        let operation = MKLocalSearch(request: request)
        search = operation
        status = "正在搜索…"
        Task { @MainActor in
            defer { if search === operation { search = nil } }
            do {
                let response = try await operation.start()
                guard search === operation else { return }
                results = response.mapItems
                status = results.isEmpty ? "没有找到地点，请试试完整地址。" : ""
            } catch { if search === operation { status = error.localizedDescription } }
        }
    }
    func send(_ command: Command) {
        guard !busy else { return }
        search?.cancel()
        search = nil
        busy = true
        failed = false
        status = "正在处理…"
        Task { @MainActor in
            defer { busy = false }
            do {
                switch command {
                case .pair, .load, .forget:
                    status = try await phone.run(command)
                case .set, .clear, .check:
                    let task = UIApplication.shared.beginBackgroundTask(withName: "定位操作")
                    defer { if task != .invalid { UIApplication.shared.endBackgroundTask(task) } }
                    status = try await vpn.perform(command, phone: phone) { status = $0 }
                    if case .set = command { simulated = name }
                    if case .clear = command { simulated = nil }
                }
            }
            catch { failed = true; status = error.localizedDescription }
        }
    }
    var body: some View {
        MapReader { proxy in
            Map(position: $camera) {
                if let point { Marker(name, coordinate: point).tint(.red) }
            }
            .onTapGesture { tap in
                if let value = proxy.convert(tap, from: .local) { select(value) }
            }
        }
        .safeAreaInset(edge: .top) {
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("搜索地点或地址", text: $query)
                            .focused($typing).submitLabel(.search).onSubmit(find)
                        if !query.isEmpty {
                            Button {
                                query = ""
                                results = []
                                search?.cancel()
                                search = nil
                                status = ""
                            } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                            .accessibilityLabel("清空搜索")
                            Button("搜索", action: find).fontWeight(.semibold)
                        }
                    }.padding(.horizontal, 16).frame(height: 50)
                        .background(.regularMaterial, in: Capsule())
                    Button { typing = false; setup = true } label: {
                        Image(systemName: "gearshape.fill").font(.title3)
                            .frame(width: 50, height: 50).background(.regularMaterial, in: Circle())
                    }.accessibilityLabel("连接设置").foregroundStyle(.primary)
                }
                if !results.isEmpty {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(results, id: \.self) { item in
                                Button {
                                    select(item.placemark.coordinate, title: item.name ?? "搜索结果", focus: true)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "mappin.circle.fill").font(.title2).foregroundStyle(.blue)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(item.name ?? "未命名地点").fontWeight(.medium)
                                            Text(item.placemark.title ?? "").font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                                    }.padding(14).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                Divider().padding(.leading, 48)
                            }
                        }
                    }.frame(maxHeight: 185).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                }
            }.padding(.horizontal, 16).padding(.top, 6).shadow(color: .black.opacity(0.09), radius: 8, y: 3).disabled(busy)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(systemName: point == nil ? "map.fill" : "mappin.circle.fill")
                        .font(.title2).foregroundStyle(point == nil ? Color.blue : Color.red)
                    Text(point == nil ? "轻点地图选择位置" : name).font(.headline).lineLimit(2)
                    Spacer()
                    if phone.paired {
                        Label(vpn.state == .connected ? "VPN 已连接" : "已配对", systemImage: "circle.fill")
                            .font(.caption2.weight(.medium)).foregroundStyle(vpn.state == .connected ? Color.green : Color.secondary)
                    }
                }
                if let point {
                    Text(String(format: "%.6f, %.6f", point.latitude, point.longitude))
                        .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if let simulated, vpn.state == .connected {
                    Label("模拟位置 · " + simulated, systemImage: "location.fill")
                        .font(.subheadline).foregroundStyle(.blue)
                }
                if !status.isEmpty {
                    Text(status).font(.footnote).foregroundStyle(failed ? Color.red : Color.secondary).textSelection(.enabled)
                }
                if !phone.paired {
                    Button { setup = true } label: {
                        Label("配置这台 iPhone", systemImage: "iphone").frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent)
                } else {
                    HStack(spacing: 12) {
                        Button("恢复实际定位") { send(.clear) }.buttonStyle(.bordered)
                        Button { if let point { send(.set(point)) } } label: {
                            Label("设置模拟定位", systemImage: "location.fill").frame(maxWidth: .infinity)
                        }.buttonStyle(.borderedProminent).disabled(point == nil)
                    }.disabled(vpn.pending)
                }
            }.controlSize(.large).buttonBorderShape(.roundedRectangle(radius: 15))
                .padding(20).frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                .shadow(color: .black.opacity(0.1), radius: 12, y: 4)
                .padding(.horizontal, 14).padding(.bottom, 8).disabled(busy)
        }
        .task {
            #if targetEnvironment(simulator) && DEBUG
            if ProcessInfo.processInfo.arguments.contains("--show-setup") { setup = true }
            #endif
            let incoming = URL.temporaryDirectory.appendingPathComponent("PinDrop-import.plist")
            guard !phone.paired, !busy, FileManager.default.fileExists(atPath: incoming.path) else { return }
            busy = true
            defer { busy = false }
            do {
                status = try await phone.run(.load(incoming))
                try FileManager.default.removeItem(at: incoming)
            } catch { status = error.localizedDescription }
            setup = true
        }
        .task { await vpn.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .NEVPNStatusDidChange)) { _ in vpn.update() }
        .onChange(of: vpn.state) { _, state in
            if state == .disconnected || state == .invalid {
                simulated = nil
                phone.discardDisconnectedSession()
            }
        }
        .sheet(isPresented: $setup) {
            NavigationStack {
                Form {
                    Section("设备配对") {
                        if phone.paired {
                            Label("已保存本机配对记录", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else if #available(iOS 27, *) {
                            if pairing.running {
                                ProgressView("等待本机配对")
                                Button("取消配对", role: .cancel) { pairing.cancel() }
                            } else {
                                Button { pairing.start(phone: phone) } label: {
                                    Label("在这台 iPhone 上配对", systemImage: "iphone")
                                }
                                Text("开启开发者模式和 Wi-Fi，允许本地网络访问。")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        } else {
                            Text("本机配对需要 iOS 27 或更高版本。请从电脑生成远程配对文件后导入。")
                        }
                        if !pairing.message.isEmpty && !phone.paired {
                            Text(pairing.message).font(.footnote)
                        }
                        if !pairing.running {
                            Button(phone.paired ? "替换配对文件" : "导入配对文件") { importing = true }
                            if phone.paired { Button("移除配对文件", role: .destructive) { remove = true } }
                        }
                    }
                    Section("本机回环 VPN") {
                        LabeledContent("连接状态", value: vpn.label)
                        Button(vpn.active ? "断开回环 VPN" : "开启回环 VPN") {
                            Task { await vpn.toggle() }
                        }.disabled(pairing.running || vpn.pending || vpn.state == .disconnecting)
                        Text("模拟定位时自动连接，恢复后断开。首次使用请允许添加 VPN 配置。可能会断开其他 VPN。")
                            .font(.footnote).foregroundStyle(.secondary)
                        if let failure = vpn.failure { Text(failure).foregroundStyle(.red) }
                    }
                    Section("定位服务") {
                        Button("测试连接") { send(.check) }.disabled(!phone.paired || vpn.pending)
                        if !status.isEmpty { Text(status).font(.footnote) }
                    }
                }.disabled(busy).navigationTitle("连接设置").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("完成") { setup = false } }
                .onDisappear { pairing.cancel() }
                .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
                    do { send(.load(try result.get())) } catch { status = error.localizedDescription }
                }
                .confirmationDialog("请先恢复实际定位。移除后需重新导入配对文件。", isPresented: $remove, titleVisibility: .visible) {
                    Button("移除", role: .destructive) { send(.forget) }
                }
            }
        }
    }
}
