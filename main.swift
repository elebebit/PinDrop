import SwiftUI
import MapKit
import AppKit

struct Device: Identifiable, Hashable {
    let id: String
    let name: String
    let model: String
    let developerConnected: Bool

    static func parse(_ d: [String: Any]) -> Device? {
        guard let p = d["properties"] as? [String: Any],
              let h = p["hardware"] as? [String: Any],
              let c = p["connection"] as? [String: Any],
              let state = p["state"] as? [String: Any],
              h["deviceType"] as? String == "iPhone",
              h["reality"] as? String == "physical",
              c["pairingState"] as? String == "paired",
              let id = h["udid"] as? String else { return nil }
        // This state describes the developer tunnel, not the USB connection.
        return Device(id: id, name: state["name"] as? String ?? "iPhone",
                      model: h["marketingName"] as? String ?? "iPhone",
                      developerConnected: c["state"] as? String == "connected")
    }
}
struct Place: Identifiable { let id = UUID(); let name: String; let detail: String; let lat: Double; let lon: Double }

@MainActor final class Model: ObservableObject {
    @Published var devices: [Device] = []
    @Published var selected = ""
    @Published var query = ""
    @Published var latitude = ""
    @Published var longitude = ""
    @Published var places: [Place] = []
    @Published var camera: MapCameraPosition = .region(MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 35.6812, longitude: 139.7671),
        span: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08)))
    @Published var locationLabel = "地图选点"
    var coordinate: CLLocationCoordinate2D? {
        guard let lat = Double(latitude.trimmingCharacters(in: .whitespacesAndNewlines)),
              let lon = Double(longitude.trimmingCharacters(in: .whitespacesAndNewlines)),
              lat.isFinite, lon.isFinite, (-90...90).contains(lat), (-180...180).contains(lon) else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    func choose(_ coordinate: CLLocationCoordinate2D, name: String = "地图选点", recenter: Bool = false) {
        latitude = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), coordinate.latitude)
        longitude = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), coordinate.longitude)
        locationLabel = name
        if recenter { centerMap(on: coordinate) }
        status = "已选择：\(name)。确认地图标记和坐标后，点击“设置模拟定位”。"
    }

    func centerMap(on coordinate: CLLocationCoordinate2D) {
        camera = .region(MKCoordinateRegion(center: coordinate,
            span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)))
    }
    @Published var status = "请连接并解锁 iPhone，然后刷新设备。"
    @Published var busy = false
    private var search: MKLocalSearch?
    private var searchGeneration = 0

    func run(_ args: [String], completion: @escaping (Int32, String) -> Void) {
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
            p.arguments = ["devicectl"] + args
            var env = ProcessInfo.processInfo.environment
            if FileManager.default.fileExists(atPath: "/Applications/Xcode.app/Contents/Developer") { env["DEVELOPER_DIR"] = "/Applications/Xcode.app/Contents/Developer" }
            p.environment = env
            let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
            do {
                try p.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
                let output = String(data: data, encoding: .utf8) ?? ""
                DispatchQueue.main.async { self.busy = false; completion(p.terminationStatus, output) }
            } catch { DispatchQueue.main.async { self.busy = false; completion(-1, error.localizedDescription) } }
        }
    }
    func refresh() {
        guard !busy else { return }
        let path = NSTemporaryDirectory() + "location-devices-\(UUID().uuidString).json"
        status = "正在查找 iPhone…"
        run(["list", "devices", "--timeout", "20", "--json-output", path]) { code, output in
            defer { try? FileManager.default.removeItem(atPath: path) }
            guard code == 0, let data = try? Data(contentsOf: URL(fileURLWithPath: path)), let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let result = root["result"] as? [String: Any], let raw = result["devices"] as? [[String: Any]] else { self.status = "设备查询失败：\(output)"; return }
            self.devices = raw.compactMap(Device.parse)
            if !self.devices.contains(where: { $0.id == self.selected }) { self.selected = self.devices.first?.id ?? "" }
            if self.devices.isEmpty {
                self.status = "未找到已配对的 iPhone。请连接、解锁并信任此电脑。"
            } else if self.devices.contains(where: { !$0.developerConnected }) {
                self.status = "已找到 \(self.devices.count) 台已配对的 iPhone。部分设备的开发者通道尚未连接：请保持手机连接并解锁，在 Xcode → Window → Devices and Simulators 中检查设备准备状态，然后刷新。已配对的离线设备也可能出现在列表中。"
            } else {
                self.status = "已找到 \(self.devices.count) 台 iPhone，开发者通道已连接。"
            }
            if self.devices.contains(where: { $0.id == self.selected && !$0.developerConnected }) {
                self.connectSelected()
            }
        }
    }
    func connectSelected() {
        guard !busy, !selected.isEmpty else { return }
        let target = selected
        let path = NSTemporaryDirectory() + "location-connect-\(UUID().uuidString).json"
        status = "正在连接 iPhone 的开发者通道，请保持手机连接并解锁…"
        run(["device", "info", "details", "--device", target, "--timeout", "20", "--json-output", path]) { code, output in
            defer { try? FileManager.default.removeItem(atPath: path) }
            guard code == 0,
                  let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = root["result"] as? [String: Any],
                  let device = Device.parse(result), device.id == target else {
                self.status = "连接失败：\(output)。请确认手机已解锁、信任电脑并开启开发者模式；仍失败时，在 Xcode → Window → Devices and Simulators 中查看设备准备错误。"
                return
            }
            if let index = self.devices.firstIndex(where: { $0.id == target }) {
                self.devices[index] = device
            }
            self.status = device.developerConnected
                ? "\(device.name) 的开发者通道已连接，请确认坐标后设置定位。"
                : "已识别 \(device.name)，但开发者通道仍未连接。请保持手机连接并解锁，检查开发者模式；必要时在 Xcode → Window → Devices and Simulators 中完成设备准备。"
        }
    }
    func find() {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { status = "请输入地点名称或地址。"; return }
        search?.cancel(); searchGeneration += 1; let generation = searchGeneration
        places = []; status = "正在搜索地点…"
        let req = MKLocalSearch.Request(); req.naturalLanguageQuery = term
        let operation = MKLocalSearch(request: req); search = operation
        operation.start { response, error in
            Task { @MainActor in
                guard generation == self.searchGeneration else { return }
                if let error { self.status = "搜索失败：\(error.localizedDescription)"; return }
                self.places = (response?.mapItems ?? []).map { item in
                    let c = item.placemark.coordinate
                    return Place(name: item.name ?? "未命名地点", detail: item.placemark.title ?? "", lat: c.latitude, lon: c.longitude)
                }
                if let first = self.places.first {
                    self.centerMap(on: CLLocationCoordinate2D(latitude: first.lat, longitude: first.lon))
                }
                self.status = self.places.isEmpty ? "没有找到地点。请尝试更完整的地址，或直接输入坐标。" : "请选择搜索结果，并确认坐标后设置。"
            }
        }
    }
    func apply() {
        guard !selected.isEmpty else { status = "请先选择已连接的 iPhone。"; return }
        guard let lat = Double(latitude.trimmingCharacters(in: .whitespaces)), let lon = Double(longitude.trimmingCharacters(in: .whitespaces)), lat.isFinite, lon.isFinite, (-90...90).contains(lat), (-180...180).contains(lon) else { status = "请输入有效坐标：纬度 −90 到 90，经度 −180 到 180。"; return }
        status = "正在设置位置…"
        run(["device", "simulate", "location", "coordinate", "--device", selected, "--latitude", String(lat), "--longitude", String(lon), "--timeout", "30"]) { code, output in
            self.status = code == 0 ? "设置成功：\(lat), \(lon)。请在手机地图中确认。" : "设置失败：\(output)"
        }
    }
    func clear() {
        guard !selected.isEmpty else { status = "请先选择已连接的 iPhone。"; return }
        status = "正在恢复实际定位…"
        run(["device", "simulate", "location", "clear", "--device", selected, "--timeout", "30"]) { code, output in self.status = code == 0 ? "已清除模拟定位，请在手机地图中确认。" : "恢复失败：\(output)" }
    }
}

struct ContentView: View {
    @StateObject var m = Model()
    var body: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 16) {
            Text("PinDrop").font(.largeTitle.bold())
            Text("搜索地点或在地图上点击选点，确认后设置 iPhone 模拟定位。") .foregroundStyle(.secondary)
            HStack {
                Picker("设备", selection: $m.selected) {
                    if m.devices.isEmpty { Text("未连接 iPhone").tag("") }
                    ForEach(m.devices) { d in Text("\(d.name) · \(d.model)\(d.developerConnected ? "" : " · 开发者通道未连接")").tag(d.id) }
                }.frame(maxWidth: 400)
                Button("刷新设备") { m.refresh() }.disabled(m.busy)
                Button("连接设备") { m.connectSelected() }.disabled(m.busy || m.selected.isEmpty)
            }
            Divider()
            HStack { TextField("输入城市、地点或完整地址", text: $m.query).onSubmit { m.find() }; Button("搜索") { m.find() } }
            if !m.places.isEmpty {
                ScrollView { VStack(alignment: .leading, spacing: 2) {
                    ForEach(m.places) { place in
                        Button { m.choose(CLLocationCoordinate2D(latitude: place.lat, longitude: place.lon), name: place.name, recenter: true) } label: {
                            VStack(alignment: .leading) { Text(place.name).fontWeight(.medium); Text("\(place.detail) · \(place.lat, specifier: "%.5f"), \(place.lon, specifier: "%.5f")").font(.caption).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading).padding(7)
                        }.buttonStyle(.plain)
                        Divider()
                    }
                }}.frame(height: min(CGFloat(m.places.count) * 54, 108)).background(.quaternary.opacity(0.3)).clipShape(RoundedRectangle(cornerRadius: 6))
            }
            MapReader { proxy in
                Map(position: $m.camera) {
                    ForEach(m.places) { place in
                        Annotation(place.name, coordinate: CLLocationCoordinate2D(latitude: place.lat, longitude: place.lon)) {
                            Button { m.choose(CLLocationCoordinate2D(latitude: place.lat, longitude: place.lon), name: place.name, recenter: true) } label: {
                                Image(systemName: "mappin.circle.fill").font(.title).foregroundStyle(.blue, .white)
                            }.buttonStyle(.plain).help("选择：\(place.name)")
                        }
                    }
                    if let coordinate = m.coordinate {
                        Marker(m.locationLabel, coordinate: coordinate).tint(.red)
                    }
                }
                .mapControls { MapZoomStepper(); MapCompass(); MapScaleView() }
                .onTapGesture { point in
                    if let coordinate = proxy.convert(point, from: .local) {
                        m.choose(coordinate)
                    }
                }
            }.frame(height: 300).clipShape(RoundedRectangle(cornerRadius: 8))
            HStack {
                Text("拖动移动地图，滚动缩放，单击选点；红色标记为待设置位置。").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("定位到坐标") { if let coordinate = m.coordinate { m.centerMap(on: coordinate) } }.disabled(m.coordinate == nil)
            }
            HStack { TextField("纬度，例如 31.2304", text: $m.latitude); TextField("经度，例如 121.4737", text: $m.longitude) }
            HStack { Button("设置模拟定位") { m.apply() }.keyboardShortcut(.defaultAction).disabled(m.busy || m.selected.isEmpty); Button("恢复实际定位") { m.clear() }.disabled(m.busy || m.selected.isEmpty) }
            Text(m.status).font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
            Text("需要完整 Xcode、已信任的 iPhone 和开发者模式。位置是否生效请在手机上确认。") .font(.caption).foregroundStyle(.secondary)
        }.padding(24)
        }.frame(minWidth: 740, minHeight: 720).onAppear { m.refresh() }
    }
}
@main struct LocationApp: App { var body: some Scene { WindowGroup { ContentView() } } }
