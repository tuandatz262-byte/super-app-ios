import SwiftUI
import UIKit

/// Tab Bảng tin (Facebook + Zalo Moment): Đăng trạng thái + ảnh thật, thả tim & bình luận trực tiếp.
struct SocialFeedView: View {
    @ObservedObject private var session = AppSessionStore.shared

    @State private var showComposer = false
    @State private var selectedPostForComments: FeedPost?

    var body: some View {
        NavigationView {
            ScrollView {
                LazyVStack(spacing: 14) {
                    // Khung đăng bài nhanh kiểu Facebook / Zalo
                    Button {
                        showComposer = true
                    } label: {
                        HStack(spacing: 12) {
                            UserAvatarView(
                                url: session.currentUser?.avatarUrl ?? "",
                                name: session.currentUser?.displayName ?? "Bạn",
                                symbol: nil,
                                size: 42,
                                isOnline: true
                            )
                            Text("Bạn đang nghĩ gì, \(session.currentUser?.displayName ?? "bạn")?")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                            Spacer()
                            Image(systemName: "photo.fill.on.rectangle.fill")
                                .foregroundColor(.orange)
                        }
                        .padding(14)
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(16)
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 14)
                    .padding(.top, 8)

                    if session.authToken.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "sparkles.rectangle.stack.fill")
                                .font(.system(size: 38))
                                .foregroundColor(.orange)
                            Text("Đăng nhập bằng Số điện thoại / @username để đăng bài, tải ảnh và tương tác với bạn bè!")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                            Button("Đăng nhập / Tạo tài khoản nhanh") {
                                session.logout()
                            }
                            .font(.subheadline.bold())
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(Color.orange)
                            .foregroundColor(.white)
                            .cornerRadius(12)
                        }
                        .padding(24)
                        .frame(maxWidth: .infinity)
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(18)
                        .padding(.horizontal, 14)
                    } else if session.feedPosts.isEmpty {
                        VStack(spacing: 10) {
                            ProgressView()
                            Text("Chưa có bài viết nào — hãy là người đăng đầu tiên!")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .padding(.top, 40)
                    } else {
                        ForEach(session.feedPosts) { post in
                            FeedPostCard(post: post) {
                                Task { await session.togglePostLike(postId: post.id) }
                            } onComment: {
                                selectedPostForComments = post
                            }
                            .padding(.horizontal, 14)
                        }
                    }
                }
                .padding(.bottom, 24)
            }
            .navigationTitle("Bảng tin")
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        Task { await session.refreshFeed() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    Button {
                        showComposer = true
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .foregroundColor(.orange)
                    }
                }
            }
            .onAppear {
                Task { await session.refreshFeed() }
            }
            .sheet(isPresented: $showComposer) {
                CreatePostSheet()
            }
            .sheet(item: $selectedPostForComments) { post in
                PostCommentsSheet(post: post)
            }
        }
        .navigationViewStyle(.stack)
    }
}

private struct FeedPostCard: View {
    let post: FeedPost
    let onLike: () -> Void
    let onComment: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                UserAvatarView(url: post.authorAvatar, name: post.authorName, symbol: nil, size: 40, isOnline: false)
                VStack(alignment: .leading, spacing: 2) {
                    Text(post.authorName)
                        .font(.subheadline.bold())
                    Text("@\(post.authorUsername) · \(formatRelativeTime(post.timestamp))")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                Spacer()
            }

            if !post.content.isEmpty {
                Text(post.content)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let url = URL(string: post.imageUrl), !post.imageUrl.isEmpty {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: .infinity, maxHeight: 320)
                            .clipped()
                            .cornerRadius(14)
                    case .empty:
                        RoundedRectangle(cornerRadius: 14)
                            .fill(Color.gray.opacity(0.15))
                            .frame(height: 200)
                            .overlay(ProgressView())
                    default:
                        EmptyView()
                    }
                }
            }

            Divider()

            HStack(spacing: 24) {
                Button(action: onLike) {
                    HStack(spacing: 6) {
                        Image(systemName: post.isLiked ? "heart.fill" : "heart")
                            .foregroundColor(post.isLiked ? .red : .secondary)
                        Text("\(post.likesCount)")
                            .font(.subheadline.bold())
                            .foregroundColor(post.isLiked ? .red : .secondary)
                    }
                }
                .buttonStyle(.plain)

                Button(action: onComment) {
                    HStack(spacing: 6) {
                        Image(systemName: "bubble.right")
                            .foregroundColor(.secondary)
                        Text("\(post.commentsCount) bình luận")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                }
                .buttonStyle(.plain)

                Spacer()
            }
        }
        .padding(14)
        .background(Color(.secondarySystemBackground))
        .cornerRadius(18)
    }
}

private struct CreatePostSheet: View {
    @ObservedObject private var session = AppSessionStore.shared
    @Environment(\.presentationMode) private var presentationMode

    @State private var content = ""
    @State private var pickedImage: UIImage?
    @State private var showPhotoPicker = false
    @State private var isPosting = false
    @State private var errorMsg = ""

    var body: some View {
        NavigationView {
            VStack(spacing: 14) {
                TextEditor(text: $content)
                    .frame(minHeight: 130)
                    .padding(10)
                    .background(Color(.secondarySystemBackground))
                    .cornerRadius(14)
                    .overlay(
                        Group {
                            if content.isEmpty {
                                Text("Chia sẻ khoảnh khắc, trạng thái leo rank hoặc ảnh đẹp...")
                                    .foregroundColor(.secondary)
                                    .padding(16)
                                    .allowsHitTesting(false)
                            }
                        },
                        alignment: .topLeading
                    )

                if let img = pickedImage {
                    ZStack(alignment: .topTrailing) {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: .infinity, maxHeight: 220)
                            .clipped()
                            .cornerRadius(14)

                        Button {
                            pickedImage = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.title2)
                                .foregroundColor(.white)
                                .shadow(radius: 4)
                                .padding(8)
                        }
                    }
                }

                Button {
                    showPhotoPicker = true
                } label: {
                    Label("Đính kèm ảnh từ Thư viện iPhone", systemImage: "photo.on.rectangle.angled")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.orange.opacity(0.16))
                        .foregroundColor(.orange)
                        .cornerRadius(12)
                }

                if !errorMsg.isEmpty {
                    Text(errorMsg)
                        .font(.caption)
                        .foregroundColor(.red)
                }

                Spacer()
            }
            .padding(16)
            .navigationTitle("Đăng khoảnh khắc")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Huỷ") { presentationMode.wrappedValue.dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        publish()
                    } label: {
                        if isPosting {
                            ProgressView()
                        } else {
                            Text("Đăng").bold().foregroundColor(.orange)
                        }
                    }
                    .disabled(isPosting || (content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && pickedImage == nil))
                }
            }
            .sheet(isPresented: $showPhotoPicker) {
                ImagePickerSheet { img in pickedImage = img }
            }
        }
    }

    private func publish() {
        isPosting = true
        errorMsg = ""
        Task {
            do {
                try await session.createPost(content: content, image: pickedImage)
                SoundEffectEngine.shared.playMessageSent()
                presentationMode.wrappedValue.dismiss()
            } catch {
                errorMsg = error.localizedDescription
            }
            isPosting = false
        }
    }
}

private struct PostCommentsSheet: View {
    let post: FeedPost
    @ObservedObject private var session = AppSessionStore.shared
    @Environment(\.presentationMode) private var presentationMode

    @State private var comments: [PostComment] = []
    @State private var draft = ""

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                List {
                    ForEach(comments) { c in
                        HStack(alignment: .top, spacing: 10) {
                            UserAvatarView(url: c.authorAvatar, name: c.authorName, symbol: nil, size: 32)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(c.authorName).font(.caption.bold())
                                    Text("@\(c.authorUsername)").font(.caption2).foregroundColor(.secondary)
                                    Spacer()
                                    Text(formatRelativeTime(c.timestamp)).font(.caption2).foregroundColor(.secondary)
                                }
                                Text(c.content).font(.subheadline)
                            }
                        }
                    }
                }
                .listStyle(.plain)

                Divider()

                HStack(spacing: 10) {
                    TextField("Viết bình luận...", text: $draft)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(18)

                    Button {
                        let clean = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !clean.isEmpty else { return }
                        draft = ""
                        Task {
                            await session.addComment(postId: post.id, content: clean)
                            comments = await session.fetchComments(postId: post.id)
                        }
                    } label: {
                        Image(systemName: "paperplane.circle.fill")
                            .font(.system(size: 30))
                            .foregroundColor(.orange)
                    }
                }
                .padding(12)
            }
            .navigationTitle("Bình luận")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Đóng") { presentationMode.wrappedValue.dismiss() }
                }
            }
            .onAppear {
                Task { comments = await session.fetchComments(postId: post.id) }
            }
        }
    }
}
