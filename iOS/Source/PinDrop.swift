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
    @StateObject private var places = PlaceStore()
    @StateObject private var completer = SearchCompleter()
    @State private var phone = Phone()
    @State private var camera: MapCameraPosition = .automatic
    @State private var point: CLLocationCoordinate2D?
    @State private var name = "地图选点"
    @State private var query = ""
    @State private var results: [MKMapItem] = []
    @State private var search: MKLocalSearch?
    @State private var setup = false
    @State private var showPlaces = false
    @State private var importing = false
    @State private var remove = false
    @State private var busy = false
    @State private var status = ""
    @State private var simulated: String?
    @State private var failed = false
    @State private var selectionTick = 0
    @State private var actionTick = 0
    @State private var successTick = 0
    @State private var errorTick = 0
    @FocusState private var typing: Bool

    private var parsedCoordinate: CLLocationCoordinate2D? {
        CoordinateParser.parse(query)
    }

    private var hasDropdown: Bool {
        parsedCoordinate != nil || !results.isEmpty || !completer.suggestions.isEmpty
    }

    func select(_ value: CLLocationCoordinate2D, title: String = "地图选点", focus: Bool = false) {
        guard !busy, CLLocationCoordinate2DIsValid(value) else { return }
        search?.cancel()
        search = nil
        results = []
        completer.clear()
        typing = false
        point = value
        name = places.favorite(for: value)?.name ?? title
        status = ""
        selectionTick += 1
        if focus {
            withAnimation(.easeInOut(duration: 0.45)) {
                camera = .region(.init(center: value, latitudinalMeters: 1200, longitudinalMeters: 1200))
            }
        }
    }

    func find() {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        if let coordinate = CoordinateParser.parse(term) {
            select(coordinate, title: "指定坐标", focus: true)
            places.recordRecent(name: "指定坐标", coordinate: coordinate)
            return
        }
        typing = false
        search?.cancel()
        results = []
        completer.clear()
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = term
        runSearch(request)
    }

    func selectCompletion(_ completion: MKLocalSearchCompletion) {
        typing = false
        search?.cancel()
        results = []
        completer.clear()
        query = completion.title
        let request = MKLocalSearch.Request(completion: completion)
        runSearch(request, autoSelectFirst: true, fallbackTitle: completion.title)
    }

    private func runSearch(_ request: MKLocalSearch.Request, autoSelectFirst: Bool = false, fallbackTitle: String? = nil) {
        let operation = MKLocalSearch(request: request)
        search = operation
        status = "正在搜索…"
        Task { @MainActor in
            defer { if search === operation { search = nil } }
            do {
                let response = try await operation.start()
                guard search === operation else { return }
                if autoSelectFirst, let first = response.mapItems.first {
                    let title = first.name ?? fallbackTitle ?? "搜索结果"
                    select(first.placemark.coordinate, title: title, focus: true)
                    places.recordRecent(name: title, coordinate: first.placemark.coordinate)
                } else {
                    results = response.mapItems
                    status = results.isEmpty ? "没有找到地点，请试试完整地址或直接输入经纬度。" : ""
                }
            } catch {
                if search === operation { status = error.localizedDescription }
            }
        }
    }

    func send(_ command: Command) {
        guard !busy else { return }
        search?.cancel()
        search = nil
        busy = true
        failed = false
        status = "正在处理…"
        actionTick += 1
        Task { @MainActor in
            defer { busy = false }
            do {
                switch command {
                case .pair, .load, .forget:
                    status = try await phone.run(command)
                case .set(let coordinate):
                    let task = UIApplication.shared.beginBackgroundTask(withName: "定位操作")
                    defer { if task != .invalid { UIApplication.shared.endBackgroundTask(task) } }
                    status = try await vpn.perform(command, phone: phone) { status = $0 }
                    simulated = name
                    places.recordRecent(name: name, coordinate: coordinate)
                    places.setLastSimulated(name: name, coordinate: coordinate)
                case .clear, .check:
                    let task = UIApplication.shared.beginBackgroundTask(withName: "定位操作")
                    defer { if task != .invalid { UIApplication.shared.endBackgroundTask(task) } }
                    status = try await vpn.perform(command, phone: phone) { status = $0 }
                    if case .clear = command {
                        simulated = nil
                        places.clearLastSimulated()
                    }
                }
                successTick += 1
            }
            catch {
                failed = true
                status = error.localizedDescription
                errorTick += 1
            }
        }
    }

    private func syncSimulatedState(for state: NEVPNStatus) {
        switch state {
        case .connected:
            if simulated == nil, let saved = places.lastSimulated {
                simulated = saved.name
                if point == nil {
                    point = saved.coordinate
                    name = saved.name
                    withAnimation(.easeInOut(duration: 0.45)) {
                        camera = .region(.init(center: saved.coordinate, latitudinalMeters: 1200, longitudinalMeters: 1200))
                    }
                }
            }
        case .disconnected, .invalid:
            simulated = nil
            places.clearLastSimulated()
            phone.discardDisconnectedSession()
        default:
            break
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
        .sensoryFeedback(.selection, trigger: selectionTick)
        .sensoryFeedback(.impact(weight: .light), trigger: actionTick)
        .sensoryFeedback(.success, trigger: successTick)
        .sensoryFeedback(.error, trigger: errorTick)
        .safeAreaInset(edge: .top) {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("搜索地点或输入经纬度", text: $query)
                            .focused($typing).submitLabel(.search).onSubmit(find)
                            .onChange(of: query) { _, newValue in
                                results = []
                                completer.update(query: newValue)
                            }
                        if !query.isEmpty {
                            Button {
                                query = ""
                                results = []
                                completer.clear()
                                search?.cancel()
                                search = nil
                                status = ""
                            } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                            .accessibilityLabel("清空搜索")
                            .transition(.scale(scale: 0.85).combined(with: .opacity))
                            Button("搜索", action: find).fontWeight(.semibold)
                                .transition(.scale(scale: 0.85).combined(with: .opacity))
                        }
                    }.padding(.horizontal, 16).frame(height: 50)
                        .background(.regularMaterial, in: Capsule())
                        .animation(.snappy(duration: 0.2), value: query.isEmpty)

                    Button { typing = false; showPlaces = true } label: {
                        Image(systemName: "star.fill").font(.title3)
                            .frame(width: 50, height: 50).background(.regularMaterial, in: Circle())
                    }.accessibilityLabel("收藏与历史").foregroundStyle(.orange)

                    Button { typing = false; setup = true } label: {
                        Image(systemName: "gearshape.fill").font(.title3)
                            .frame(width: 50, height: 50).background(.regularMaterial, in: Circle())
                    }.accessibilityLabel("连接设置").foregroundStyle(.primary)
                }

                if hasDropdown {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            if let coordinate = parsedCoordinate {
                                Button {
                                    select(coordinate, title: "指定坐标", focus: true)
                                    places.recordRecent(name: "指定坐标", coordinate: coordinate)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "location.north.circle.fill").font(.title2).foregroundStyle(.red)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text("前往坐标").fontWeight(.medium)
                                            Text(String(format: "%.6f, %.6f", coordinate.latitude, coordinate.longitude))
                                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: "arrow.right.circle.fill").font(.subheadline).foregroundStyle(.blue)
                                    }.padding(14).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            } else if !results.isEmpty {
                                ForEach(results, id: \.self) { item in
                                    Button {
                                        let title = item.name ?? "搜索结果"
                                        select(item.placemark.coordinate, title: title, focus: true)
                                        places.recordRecent(name: title, coordinate: item.placemark.coordinate)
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
                            } else {
                                ForEach(Array(completer.suggestions.enumerated()), id: \.offset) { _, item in
                                    Button {
                                        selectCompletion(item)
                                    } label: {
                                        HStack(spacing: 12) {
                                            Image(systemName: "magnifyingglass.circle.fill").font(.title2).foregroundStyle(.secondary)
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(item.title).fontWeight(.medium).lineLimit(1)
                                                if !item.subtitle.isEmpty {
                                                    Text(item.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                                }
                                            }
                                            Spacer()
                                            Image(systemName: "arrow.up.left").font(.caption).foregroundStyle(.secondary)
                                        }.padding(14).contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                    Divider().padding(.leading, 48)
                                }
                            }
                        }
                    }.frame(maxHeight: 220).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 16).padding(.top, 6)
            .shadow(color: .black.opacity(0.09), radius: 8, y: 3)
            .animation(.spring(response: 0.32, dampingFraction: 0.86), value: hasDropdown)
            .disabled(busy)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(systemName: point == nil ? "map.fill" : "mappin.circle.fill")
                        .font(.title2).foregroundStyle(point == nil ? Color.blue : Color.red)
                        .contentTransition(.symbolEffect(.replace))
                    Text(point == nil ? "轻点地图选择位置" : name).font(.headline).lineLimit(2)
                    Spacer()
                    if let point {
                        let starred = places.isFavorite(point)
                        Button {
                            let added = places.toggleFavorite(name: name, coordinate: point)
                            if added, let saved = places.favorite(for: point) {
                                name = saved.name
                            }
                            selectionTick += 1
                        } label: {
                            Image(systemName: starred ? "star.fill" : "star")
                                .font(.title3)
                                .foregroundStyle(starred ? Color.orange : Color.secondary)
                                .contentTransition(.symbolEffect(.replace))
                                .padding(4)
                        }
                        .buttonStyle(.plain)
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                        .accessibilityLabel(starred ? "取消收藏" : "收藏此地点")
                    }
                    if phone.paired {
                        Label(vpn.state == .connected ? "VPN 已连接" : "已配对", systemImage: "circle.fill")
                            .font(.caption2.weight(.medium)).foregroundStyle(vpn.state == .connected ? Color.green : Color.secondary)
                            .contentTransition(.interpolate)
                    }
                }
                if let point {
                    Text(String(format: "%.6f, %.6f", point.latitude, point.longitude))
                        .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).textSelection(.enabled)
                        .contentTransition(.numericText())
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                if let simulated, vpn.state == .connected {
                    Label("模拟位置 · " + simulated, systemImage: "location.fill")
                        .font(.subheadline).foregroundStyle(.blue)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                if !status.isEmpty {
                    HStack(spacing: 8) {
                        if busy {
                            ProgressView().controlSize(.small)
                        }
                        Text(status).font(.footnote).foregroundStyle(failed ? Color.red : Color.secondary).textSelection(.enabled)
                    }
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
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
                .padding(.horizontal, 14).padding(.bottom, 8)
                .animation(.spring(response: 0.34, dampingFraction: 0.84), value: point != nil)
                .animation(.spring(response: 0.32, dampingFraction: 0.86), value: status)
                .animation(.spring(response: 0.32, dampingFraction: 0.86), value: simulated)
                .animation(.snappy(duration: 0.22), value: busy)
                .disabled(busy)
        }
        .task {
            #if targetEnvironment(simulator) && DEBUG
            if ProcessInfo.processInfo.arguments.contains("--show-setup") { setup = true }
            if ProcessInfo.processInfo.arguments.contains("--show-places") { showPlaces = true }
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
        .task {
            await vpn.refresh()
            syncSimulatedState(for: vpn.state)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NEVPNStatusDidChange)) { _ in vpn.update() }
        .onChange(of: vpn.state) { _, state in
            syncSimulatedState(for: state)
        }
        .sheet(isPresented: $showPlaces) {
            SavedPlacesSheet(store: places) { saved in
                select(saved.coordinate, title: saved.name, focus: true)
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
