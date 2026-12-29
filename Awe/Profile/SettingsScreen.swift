// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI
import WebKit

struct SettingsScreen: View {
    @Environment(AweClient.self) private var client
    @Environment(Router.self) private var router
    @State private var wifi = QualityPreference[cellular: false]
    @State private var cellular = QualityPreference[cellular: true]
    @State private var cache: Int?
    @State private var showsWeb = false
    @AppStorage(Appearance.key) private var appearance = 0
    @AppStorage("play.autonext") private var autoNext = false

    var body: some View {
        Form {
            Group {
                Section {
                    Picker("Giao diện", selection: $appearance) { ForEach(Appearance.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) } }
                    NavigationLink("Kênh hiển thị") { StreamSettings().page(.grouped) }
                    Toggle("Tự động chuyển video", isOn: $autoNext).tint(.green)
                    Toggle("Ẩn chấm đỏ tin nhắn", isOn: Bindable(router).hidesBadge).tint(.green)
                }
                Section("Chất lượng video") {
                    picker("Wi-Fi", $wifi) { QualityPreference[cellular: false] = $0 }
                    picker("Di động", $cellular) { QualityPreference[cellular: true] = $0 }
                }
                Section("TikTok Web") {
                    Button("Mở trang TikTok (xác minh / captcha)") { showsWeb = true }
                }
                Section("Bộ nhớ") {
                    LabeledContent("Bộ nhớ đệm", value: cache.map { Int64($0).formatted(.byteCount(style: .file)) } ?? "–")
                    Button("Xoá bộ nhớ đệm") {
                        Task {
                            await Task.detached { AweClient.clearCache() }.value
                            await measure()
                        }
                    }
                    .disabled((cache ?? 0) == 0)
                }
                Section {
                    ShareFileButton(title: "Xuất nhật ký chẩn đoán") { try await Diagnostics.export() }
                }
                Section {
                    VersionRow()
                    NavigationLink("Giấy phép mã nguồn mở") { LicensesScreen().page() }
                }
                if client.session == .signedIn {
                    Section {
                        SignOutButton()
                    }
                }
            }
            .listRowBackground(Color.card)
        }
        .navigationTitle("Cài đặt")
        .navigationBarTitleDisplayMode(.inline)
        .task { await measure() }
        .sheet(isPresented: $showsWeb) { TikTokVerifySheet() }
    }

    private func picker(_ title: String, _ value: Binding<Quality>, _ save: @escaping (Quality) -> Void) -> some View {
        Picker(title, selection: value) { ForEach(QualityPreference.choices, id: \.self) { Text($0.title).tag($0) } }
            .onChange(of: value.wrappedValue) { _, q in save(q) }
    }

    private func measure() async { cache = await Task.detached { AweClient.cacheBytes() }.value }
}

private struct TikTokVerifySheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var webView: WKWebView?

    var body: some View {
        NavigationStack {
            Group {
                if let webView {
                    WebHost(view: webView).ignoresSafeArea(edges: .bottom)
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("TikTok Web")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Đóng", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) { Button("Tải lại", systemImage: "arrow.clockwise") { webView?.reload() } }
            }
        }
        .onAppear {
            if webView == nil { webView = TikTokWeb.makeWebView(url: TikTokWeb.homeURL, desktop: true) }
        }
    }
}

struct LicensesScreen: View {
    private let texts = ["NOTICE", "LICENSE"].map { Bundle.main.url(forResource: $0, withExtension: nil).flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "" }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) { ForEach(texts, id: \.self) { Text($0) } }
                .font(.footnote).frame(maxWidth: .infinity, alignment: .leading).padding()
        }
        .navigationTitle("Giấy phép mã nguồn mở")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Thứ tự và bật/tắt các kênh
private struct StreamSettings: View {
    @Environment(Router.self) private var router
    var body: some View {
        @Bindable var order = StreamOrder.shared
        List {
            Section {
                ForEach($order.all, id: \.self, editActions: .move) { $s in
                    let isOn = order.shown.contains(s)
                    HStack(spacing: 14) {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                        Toggle(s.title, isOn: Binding(get: { isOn }, set: { order.show(s, $0) })).tint(.green)
                    }
                    .disabled(isOn && order.shown.count == 1)
                }
            }
            .listRowBackground(Color.card)
        }
        .navigationTitle("Kênh hiển thị")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: order.shown) { _, shown in if !shown.contains(router.stream) { router.stream = order.first } }
    }
}
