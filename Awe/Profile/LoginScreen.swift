// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI

/// Màn hình đăng nhập TikTok chính thức qua WKWebView (dùng chung cookie với toàn app).
struct LoginScreen: View {
    @StateObject private var session = LoginSession()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                WebHost(view: session.webView)
                    .ignoresSafeArea(edges: .bottom)
                if session.isSignedIn {
                    VStack(spacing: 12) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 52))
                            .foregroundStyle(.green)
                        Text("Đăng nhập thành công")
                            .font(.headline)
                    }
                    .padding(28)
                    .glassEffect(.regular, in: .rect(cornerRadius: 24))
                    .transition(.scale.combined(with: .opacity))
                } else if session.isLoading {
                    ProgressView()
                        .padding(16)
                        .glassEffect(.regular, in: .circle)
                }
            }
            .navigationTitle("Đăng nhập TikTok")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Đóng", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Tải lại", systemImage: "arrow.clockwise") { session.restart() }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .task(id: session.isSignedIn) {
            guard session.isSignedIn else { return }
            try? await Task.sleep(for: .seconds(1.0))
            if !Task.isCancelled { dismiss() }
        }
        .sensoryFeedback(.success, trigger: session.isSignedIn)
    }
}

/// Luôn hiển thị sheet đăng nhập ở lớp trên cùng
private struct LoginHost: ViewModifier {
    @Environment(Router.self) private var router
    @State private var id = UUID()
    func body(content: Content) -> some View {
        content
            .background(Color.clear.sheet(isPresented: Binding(get: { router.showsLogin && router.loginHosts.last == id }, set: { if !$0 { router.showsLogin = false } })) { LoginScreen().preferredColorScheme(router.isImmersive ? .dark : nil) })
            .onAppear { router.loginHosts.append(id) }
            .onDisappear { router.loginHosts.removeAll { $0 == id } }
    }
}

extension View {
    func hostsLogin() -> some View { modifier(LoginHost()) }

    func quietSheet(dim: Double = 0) -> some View { presentationBackground { Color.clear.ignoresSafeArea().glassEffect(dim > 0 ? .regular.tint(.black.opacity(dim)) : .regular, in: .rect).ignoresSafeArea() } }
}

struct WebHost: UIViewRepresentable {
    let view: UIView
    func makeUIView(context: Context) -> UIView {
        let box = UIView()
        view.frame = box.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        box.addSubview(view)
        return box
    }
    func updateUIView(_ box: UIView, context: Context) {
        if view.superview !== box { view.frame = box.bounds; box.addSubview(view) }
    }
}
