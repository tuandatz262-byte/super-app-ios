import SwiftUI

/// Tab Bạn bè & Tìm kiếm theo @username toàn hệ thống (Telegram + Zalo + Discord style).
struct FriendsAndSearchView: View {
    @ObservedObject private var session = AppSessionStore.shared
    @ObservedObject private var bridge = CoreBridge.shared

    @State private var query = ""
    @State private var notice = ""

    var body: some View {
        NavigationView {
            List {
                if session.authToken.isEmpty {
                    Section {
                        VStack(spacing: 10) {
                            Image(systemName: "person.2.badge.gearshape.fill")
                                .font(.system(size: 36))
                                .foregroundColor(.orange)
                            Text("Đăng nhập bằng Gmail để tìm bạn bè theo @username, kết bạn và gọi CallKit trực tiếp!")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                            Button("Đăng nhập / Tạo tài khoản") {
                                session.logout()
                            }
                            .font(.subheadline.bold())
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(Color.orange)
                            .foregroundColor(.white)
                            .cornerRadius(12)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    }
                } else {
                    if !notice.isEmpty {
                        Section {
                            Text(notice)
                                .font(.caption.bold())
                                .foregroundColor(.green)
                        }
                    }

                    // Kết quả tìm kiếm @username
                    if !query.trimmingCharacters(in: .whitespaces).isEmpty || !session.searchResults.isEmpty {
                        Section(header: Text(query.isEmpty ? "Gợi ý kết bạn trên SuperApp" : "Kết quả tìm \"\(query)\"")) {
                            ForEach(session.searchResults) { user in
                                UserDiscoveryRow(user: user, onAdd: {
                                    Task {
                                        do {
                                            notice = try await session.sendFriendRequest(targetUserId: user.id)
                                            await session.searchUsers(query: query)
                                        } catch {
                                            notice = error.localizedDescription
                                        }
                                    }
                                }, onCallVoice: {
                                    bridge.beginCall(targetId: user.id, targetName: user.displayName, video: false, gamingVoice: true, remoteCalleeId: user.id)
                                }, onCallVideo: {
                                    bridge.beginCall(targetId: user.id, targetName: user.displayName, video: true, gamingVoice: false, remoteCalleeId: user.id)
                                }, onMessage: {
                                    Task {
                                        _ = await session.openDM(with: user.id)
                                        notice = "Đã mở khung chat với @\(user.username) trong tab Chat!"
                                    }
                                })
                            }
                        }
                    }

                    // Lời mời kết bạn đang chờ
                    if !session.incomingRequests.isEmpty {
                        Section(header: Text("Lời mời kết bạn (\(session.incomingRequests.count))")) {
                            ForEach(session.incomingRequests) { reqUser in
                                HStack(spacing: 12) {
                                    UserAvatarView(url: reqUser.avatarUrl, name: reqUser.displayName, symbol: nil, size: 44, isOnline: reqUser.isOnline)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(reqUser.displayName).font(.subheadline.bold())
                                        Text("@\(reqUser.username)").font(.caption).foregroundColor(.orange)
                                    }
                                    Spacer()
                                    Button("Đồng ý") {
                                        Task { await session.respondFriendRequest(requesterId: reqUser.id, accept: true) }
                                    }
                                    .font(.caption.bold())
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.green)
                                    .foregroundColor(.white)
                                    .cornerRadius(8)
                                    .buttonStyle(.plain)

                                    Button("Từ chối") {
                                        Task { await session.respondFriendRequest(requesterId: reqUser.id, accept: false) }
                                    }
                                    .font(.caption)
                                    .foregroundColor(.red)
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    // Danh sách Bạn bè
                    Section(header: Text("Bạn bè (\(session.friends.count))")) {
                        if session.friends.isEmpty {
                            Text("Gõ @username vào thanh tìm kiếm bên trên để kết bạn ngay!")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        } else {
                            ForEach(session.friends) { friend in
                                HStack(spacing: 12) {
                                    UserAvatarView(url: friend.avatarUrl, name: friend.displayName, symbol: nil, size: 44, isOnline: friend.isOnline)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(friend.displayName).font(.subheadline.bold())
                                        Text("@\(friend.username) · \(friend.statusText)")
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    Button {
                                        bridge.beginCall(targetId: friend.id, targetName: friend.displayName, video: false, gamingVoice: true, remoteCalleeId: friend.id)
                                    } label: {
                                        Image(systemName: "gamecontroller.fill")
                                            .foregroundColor(.orange)
                                            .padding(8)
                                            .background(Color.orange.opacity(0.15))
                                            .clipShape(Circle())
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        bridge.beginCall(targetId: friend.id, targetName: friend.displayName, video: true, gamingVoice: false, remoteCalleeId: friend.id)
                                    } label: {
                                        Image(systemName: "video.fill")
                                            .foregroundColor(.blue)
                                            .padding(8)
                                            .background(Color.blue.opacity(0.15))
                                            .clipShape(Circle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $query, prompt: "Tìm bạn bằng @username, tên hoặc Gmail...")
            .onChange(of: query) { newVal in
                Task { await session.searchUsers(query: newVal) }
            }
            .navigationTitle("Bạn bè & @User")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task {
                            await session.refreshFriends()
                            await session.searchUsers(query: query)
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .onAppear {
                Task {
                    await session.refreshFriends()
                    await session.searchUsers(query: "")
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

private struct UserDiscoveryRow: View {
    let user: PublicUser
    let onAdd: () -> Void
    let onCallVoice: () -> Void
    let onCallVideo: () -> Void
    let onMessage: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            UserAvatarView(url: user.avatarUrl, name: user.displayName, symbol: nil, size: 44, isOnline: user.isOnline)
            VStack(alignment: .leading, spacing: 2) {
                Text(user.displayName).font(.subheadline.bold())
                Text("@\(user.username)").font(.caption).foregroundColor(.orange)
                if !user.bio.isEmpty {
                    Text(user.bio).font(.caption2).foregroundColor(.secondary).lineLimit(1)
                }
            }
            Spacer()

            switch user.relation {
            case "friends":
                HStack(spacing: 8) {
                    Button(action: onMessage) {
                        Image(systemName: "message.fill")
                            .foregroundColor(.green)
                    }
                    .buttonStyle(.plain)
                    Button(action: onCallVoice) {
                        Image(systemName: "phone.fill")
                            .foregroundColor(.orange)
                    }
                    .buttonStyle(.plain)
                }
            case "outgoing":
                Text("Đã gửi")
                    .font(.caption2.bold())
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.gray.opacity(0.2))
                    .cornerRadius(8)
            default:
                Button("Kết bạn", action: onAdd)
                    .font(.caption.bold())
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Color.orange)
                    .foregroundColor(.white)
                    .cornerRadius(9)
                    .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 2)
    }
}
