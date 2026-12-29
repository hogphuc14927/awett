// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI

/// 退出登录：抖音确认作废了才清本机。没确认就问要不要重试
struct SignOutButton: View {
    @Environment(AweClient.self) private var client
    @Environment(Router.self) private var router
    @State private var asks = false
    @State private var isLeaving = false
    @State private var failure: String?

    var body: some View {
        Button(role: .destructive) { asks = true } label: { ZStack { if isLeaving { ProgressView() } else { Text("Đăng xuất") } }.frame(maxWidth: .infinity) }
            .disabled(isLeaving)
            .confirmationDialog("Đăng xuất khỏi TikTok?", isPresented: $asks, titleVisibility: .visible) {
                Button("Đăng xuất", role: .destructive) { leave() }
            }
            .background {
                Color.clear.confirmationDialog("Đăng xuất thất bại", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } }), titleVisibility: .visible) {
                    Button("Thử lại") { leave() }
                    Button("Xoá phiên trên máy này", role: .destructive) { leave(localOnly: true) }
                } message: { Text(failure ?? "") }
            }
    }

    private func leave(localOnly: Bool = false) {
        isLeaving = true
        Task {
            defer { isLeaving = false }
            do { try await client.signOut(localOnly: localOnly); router.say("Đã đăng xuất") } catch { failure = error.localizedDescription }
        }
    }
}
