// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI
import WebKit

/// Mở thẳng khung chat TikTok với một người dùng cụ thể (từ trang cá nhân).
struct ChatScreen: View {
    let conversation: Conversation
    @Environment(Router.self) private var router
    @State private var webView: WKWebView?

    init(_ c: Conversation) {
        self.conversation = c
    }

    var body: some View {
        ZStack {
            if let webView {
                WebHost(view: webView)
                    .ignoresSafeArea(edges: .bottom)
            } else {
                ProgressView()
            }
        }
        .navigationTitle(conversation.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let peer = conversation.peer {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Trang cá nhân", systemImage: "person") { router.open(.author(peer)) }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Tải lại", systemImage: "arrow.clockwise") { webView?.reload() }
            }
        }
        .onAppear {
            if webView == nil {
                webView = TikTokWeb.makeWebView(url: TikTokWeb.messageURL(userID: conversation.peer?.userID), desktop: true)
            }
        }
    }
}

extension Date {
    var moment: String {
        let c = Calendar.current, time = formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute())
        if c.isDateInToday(self) { return time }
        if c.isDateInYesterday(self) { return "Hôm qua \(time)" }
        let d = c.dateComponents([.year, .month, .day], from: self)
        let day = "\(d.day ?? 1)/\(d.month ?? 1) \(time)"
        return d.year == c.component(.year, from: .now) ? day : "\(day)/\(d.year ?? 0)"
    }
}
