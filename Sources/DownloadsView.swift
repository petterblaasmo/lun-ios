import QuickLook
import SwiftUI

/// Every file downloaded: to open, share or delete, and the ones that broke
/// off to try again.
struct DownloadsView: View {
    @ObservedObject private var downloads = Downloads.shared
    @Environment(\.dismiss) private var done
    @State private var files = Downloads.files()
    @State private var looking: URL?

    var body: some View {
        NavigationStack {
            List {
                if downloads.shown == .going {
                    HStack(spacing: 12) {
                        Filling(part: downloads.part)
                        Text("Downloading…").font(.scaled(15))
                        Spacer()
                        Button("Stop") { downloads.cancel() }.font(.scaled(15))
                    }
                }
                if !downloads.failed.isEmpty {
                    Section("Didn't finish") {
                        ForEach(downloads.failed) { one in broken(one) }
                            .onDelete { offsets in
                                for one in offsets.map({ downloads.failed[$0] }) { downloads.drop(one) }
                            }
                    }
                }
                Section {
                    ForEach(files) { file in row(file) }
                        .onDelete { offsets in for file in offsets.map({ files[$0] }) { delete(file) } }
                } footer: {
                    if !files.isEmpty { Text("Kept in the Files app, in Lun's Downloads folder.") }
                }
            }
            .overlay {
                if files.isEmpty, downloads.failed.isEmpty, downloads.shown != .going {
                    Text("No downloads yet").foregroundStyle(Palette.muted)
                }
            }
            .navigationTitle("Downloads")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { done() } }
            }
            .quickLookPreview($looking, in: files.map(\.url))
        }
        .tint(Palette.ink)
        .onChange(of: downloads.shown) { _, _ in read() }
        // Changed in the Files app meanwhile.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in read() }
    }

    private func row(_ file: Downloads.Item) -> some View {
        Button {
            Feel.tick()
            looking = file.url
        } label: {
            HStack(spacing: 12) {
                Image(systemName: Self.symbol(for: file.url))
                    .font(.scaled(17)).foregroundStyle(Palette.muted)
                    .frame(width: 24, height: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.url.lastPathComponent)
                        .font(.scaled(15)).foregroundStyle(Palette.ink)
                        .lineLimit(1).truncationMode(.middle)
                    Text("\(file.size.formatted(.byteCount(style: .file))) · \(file.date.formatted(.relative(presentation: .named)))" as String)
                        .font(.scaled(12.5)).foregroundStyle(Palette.muted)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .swipeActions(edge: .leading) {
            ShareLink(item: file.url) { Label("Share…", systemImage: "square.and.arrow.up") }
                .tint(.blue)
        }
        .contextMenu {
            ShareLink(item: file.url) { Label("Share…", systemImage: "square.and.arrow.up") }
            Button { Present.export(file.url) } label: { Label("Save to Files", systemImage: "folder") }
            Button(role: .destructive) { delete(file) } label: { Label("Delete", systemImage: "trash") }
        }
    }

    private func broken(_ one: Downloads.Failed) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.circle")
                .font(.scaled(17)).foregroundStyle(Palette.muted)
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(one.name).font(.scaled(15)).lineLimit(1).truncationMode(.middle)
                Text(Address.host(one.url)).font(.scaled(12.5)).foregroundStyle(Palette.muted).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button("Try Again") { downloads.retry(one) }
                .font(.scaled(15, weight: .medium))
                .buttonStyle(.borderless)
        }
    }

    private func read() { withAnimation(Motion.quick) { files = Downloads.files() } }

    private func delete(_ file: Downloads.Item) {
        do {
            try FileManager.default.removeItem(at: file.url)
        } catch {
            Feel.refuse()
        }
        read()
    }

    private static func symbol(for file: URL) -> String {
        guard let type = UTType(filenameExtension: file.pathExtension) else { return "doc" }
        if type.conforms(to: .image) { return "photo" }
        if type.conforms(to: .audiovisualContent) { return "play.rectangle" }
        if type.conforms(to: .archive) { return "doc.zipper" }
        if type.conforms(to: .text) || type.conforms(to: .pdf) { return "doc.text" }
        return "doc"
    }
}
