import SwiftUI
#if os(iOS)
import Photos
#endif

/// Previews the comment as a picture, and shares or saves it.
struct CommentShareSheet: View {
    let track: Track
    let comment: SongComment

    @Environment(\.dismiss) private var dismiss
    @State private var image: PlatformImage?
    @State private var saveState = SaveState.idle

    private enum SaveState: Equatable {
        case idle, saving, saved
        case failed(String)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Group {
                if let image {
                    ScrollView {
                        Image(platformImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: CommentShareCard.width)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 16)
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel(Text("评论卡片：\(comment.content)"))
                    }
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            actions
        }
        #if os(macOS)
        .frame(minWidth: 440, idealWidth: 460, minHeight: 620, idealHeight: 720)
        #else
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        #endif
        .tint(Theme.accent)
        .accessibilityIdentifier("commentShareSheet")
        .task { await render() }
    }

    private var header: some View {
        HStack {
            Text("分享评论")
                .font(.headline)
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(.quaternary.opacity(0.6), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.pressable)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("关闭")
        }
        .padding(16)
    }

    @ViewBuilder
    private var actions: some View {
        if let image {
            let shared = Image(platformImage: image)
            VStack(spacing: 8) {
                HStack(spacing: 12) {
                    ShareLink(
                        item: shared,
                        preview: SharePreview(Text("\(track.name) 的评论"), image: shared)
                    ) {
                        Label("分享", systemImage: "square.and.arrow.up")
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)

                    saveButton(image)
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                }
                if case .failed(let message) = saveState {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
    }

    @ViewBuilder
    private func saveButton(_ image: PlatformImage) -> some View {
        #if os(iOS)
        Button {
            Task { await save(image) }
        } label: {
            Group {
                switch saveState {
                case .saved:
                    Label("已保存", systemImage: "checkmark")
                case .saving:
                    ProgressView().controlSize(.small)
                default:
                    Label("保存", systemImage: "square.and.arrow.down")
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity)
        }
        .disabled(saveState == .saving || saveState == .saved)
        #else
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([image])
            saveState = .saved
        } label: {
            Label(saveState == .saved ? "已拷贝" : "拷贝图片",
                  systemImage: saveState == .saved ? "checkmark" : "doc.on.doc")
                .frame(maxWidth: .infinity)
        }
        #endif
    }

    #if os(iOS)
    private func save(_ image: PlatformImage) async {
        saveState = .saving
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }
            saveState = .saved
        } catch {
            let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
            saveState = .failed(status == .denied || status == .restricted
                ? String(localized: "没有相册权限，请在系统设置中允许 Kumone 添加照片")
                : error.localizedDescription)
        }
    }
    #endif

    /// The artwork and avatar are fetched first: the renderer draws what it
    /// is given and does not wait for images to load.
    private func render() async {
        let content = await CommentShareCard.Content.load(track: track, comment: comment)
        guard !Task.isCancelled else { return }
        image = CommentShareCard.renderImage(content)
    }
}
