// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI

/// 我
struct MeScreen: View {
    @Environment(AweClient.self) private var client
    @Environment(Router.self) private var router
    @State private var reloadToken = 0

    var body: some View {
        Group {
            switch client.session {
            case .signedIn:
                TikTokWebPanel(url: TikTokWeb.profileURL, desktop: true, hideSidebar: true, reloadToken: reloadToken)
                    .ignoresSafeArea(edges: .bottom)
            case .guest:
                ContentUnavailableView {
                    Label("Chưa đăng nhập", systemImage: "person.crop.circle")
                } actions: {
                    Button("Đăng nhập") { router.showsLogin = true }.buttonStyle(.glass)
                    Button("Cài đặt") { router.open(.settings) }.buttonStyle(.plain).foregroundStyle(.secondary).padding(.top, 10)
                }
            case .unknown: ProgressView()
            }
        }
        .navigationTitle(client.me?.author.name ?? "Hồ sơ")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if client.session == .signedIn {
                    Button("Tải lại", systemImage: "arrow.clockwise") { reloadToken += 1 }
                }
                Button("Tin nhắn", systemImage: "bubble") { router.open(.messages) }.badge(router.allUnread)
                Button("Cài đặt", systemImage: "gearshape") { router.open(.settings) }
            }
        }
        .task { if client.session == .signedIn, client.me == nil { await client.loadMe() } }
    }
}

/// 别人的主页
struct AuthorScreen: View {
    let author: Author
    @State private var reloadToken = 0

    var body: some View {
        TikTokWebPanel(url: TikTokWeb.authorURL(name: author.name), desktop: true, hideSidebar: true, reloadToken: reloadToken)
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle(author.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Tải lại", systemImage: "arrow.clockwise") { reloadToken += 1 }
                }
            }
    }
}

/// 头像、名字、三个数字、简介，没有封面和底色
struct ProfileHeader<Action: View>: View {
    var profile: Profile?
    var fallback: Author?
    @ViewBuilder var action: Action

    var body: some View {
        let author = profile?.author ?? fallback
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 16) {
                Avatar(url: author?.avatar, size: 72)
                VStack(alignment: .leading, spacing: 4) {
                    Text(author?.name ?? " ").font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.8)
                    if let place = profile?.place, !place.isEmpty { Text(place).font(.footnote).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
                action
            }
            HStack(spacing: 20) {
                stat(profile?.followers, "Follower")
                stat(profile?.likes, "Thích")
                stat(profile?.following, "Đang follow")
            }
            if let s = profile?.signature, !s.isEmpty { RichText(s, size: 18).font(.subheadline).lineLimit(6).textSelection(.enabled) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.top, 8)
        .animation(.smooth(duration: 0.25), value: profile?.followers)
    }

    private func stat(_ n: Int?, _ label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(n?.short ?? "–").font(.headline.monospacedDigit()).contentTransition(.numericText())
            Text(label).font(.subheadline).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
