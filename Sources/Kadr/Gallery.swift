import SwiftUI
import AppKit
import AVFoundation

struct Gallery: View {
    @LocalState private var entries = RecentItem.items
    @LocalState private var lastCopy: URL?
    @LocalState private var selectedMovie: UploadJob?
    @ObservedObject private var uploads = UploadCenter.shared
    let openFolder: () -> Void
    let capture: () -> Void
    let camera: () -> Void
    var settings: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: openFolder) { Label(tr("Save folder", "Папка снимков"), systemImage: "folder") }
                Spacer()
                SettingsButton(action: settings)
                Button(action: camera) { Label(tr("Camera", "Камера"), systemImage: "camera") }
                Button(tr("Take screenshot", "Сделать снимок"), action: capture).buttonStyle(.borderedProminent)
            }.padding()
            Divider()
            if entries.isEmpty {
                ContentUnavailableView(tr("No recent screenshots", "Пока нет снимков"), systemImage: "photo.stack",
                    description: Text(tr("Saved screenshots and photos appear here.",
                                         "Здесь появятся сохранённые скриншоты и фотографии.")))
            } else {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: 3), spacing: 20) {
                        ForEach(entries, id: \.url) { entry in
                            VStack(alignment: .leading, spacing: 6) {
                                Button { open(entry) } label: { preview(entry) }.buttonStyle(.plain)
                                HStack {
                                    Text(entry.created.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption).lineLimit(1)
                                    Spacer()
                                    Menu {
                                        Button(tr("Open", "Открыть")) { open(entry) }
                                        if entry.url.isFileURL {
                                            if entry.url.pathExtension.lowercased() == "mp4" {
                                                movieAction(entry)
                                            }
                                            Button(tr("Show in Finder", "Показать в Finder")) {
                                                NSWorkspace.shared.activateFileViewerSelecting([entry.url])
                                            }
                                        } else {
                                            Button(tr("Copy link", "Скопировать ссылку")) {
                                                NSPasteboard.general.clearContents()
                                                NSPasteboard.general.setString(entry.url.absoluteString, forType: .string)
                                                lastCopy = entry.url
                                            }
                                        }
                                        Divider()
                                        Button(tr("Remove from list", "Убрать из списка")) {
                                            entries.removeAll { $0.url == entry.url }
                                            RecentItem.items = entries
                                        }
                                    } label: { Image(systemName: "ellipsis.circle") }
                                    .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 20)
                                }
                            }.help(entry.url.isFileURL ? entry.url.path : entry.url.absoluteString)
                        }
                    }.padding(16)
                }
                Divider()
                HStack {
                    Text(tr("The list stores up to 20 recent items.", "В списке остаются 20 последних снимков."))
                        .foregroundStyle(.secondary).font(.caption)
                    Spacer()
                    Button(tr("Clear list", "Очистить список")) { RecentItem.items = []; entries = [] }
                }.padding()
            }
        }
        .frame(width: 650, height: 500)
        .sheet(item: $selectedMovie) { job in
            UploadForm(center: uploads, options: job.options, fileName: job.file.url.lastPathComponent) {
                try uploads.enqueue(job.file, options: $0)
            }
        }
    }

    @ViewBuilder private func movieAction(_ entry: RecentItem) -> some View {
        if let file = try? MovieFile(entry.url) {
            if let job = uploads.visibleJobs.first(where: { $0.file == file && $0.state != .ready }) {
                if let link = job.link {
                    Button(tr("Copy YouTube link", "Скопировать ссылку YouTube")) { uploads.copy(link) }
                } else {
                    Text(tr("See YouTube queue", "См. очередь YouTube"))
                }
            } else {
                Button(tr("Upload to YouTube…", "Загрузить на YouTube…")) {
                    guard uploads.requireChannel() else { return }
                    selectedMovie = UploadJob(id: UUID(), file: file, options: uploads.defaults(for: .kadr, date: file.created),
                                              automatic: false, state: .ready)
                }
            }
        }
    }

    private func open(_ item: RecentItem) {
        if item.url.isFileURL {
            guard FileManager.default.fileExists(atPath: item.url.path) else { NSSound.beep(); return }
        } else if item.created.timeIntervalSinceNow <= -3600 {
            entries = RecentItem.items
            return
        }
        NSWorkspace.shared.open(item.url)
    }

    private func preview(_ entry: RecentItem) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9).fill(.quaternary)
            if entry.url.isFileURL {
                Thumbnail(url: entry.url)
                if entry.url.pathExtension.lowercased() == "mp4" {
                    Image(systemName: "play.fill").font(.title2).foregroundStyle(.white)
                        .padding(10).background(.black.opacity(0.55), in: Circle())
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "link").font(.title2)
                    Text(lastCopy == entry.url ? tr("Link copied", "Ссылка скопирована") : "tmpfiles.org")
                    Text(tr("Until ", "До ") + entry.created.addingTimeInterval(3600).formatted(date: .omitted, time: .shortened))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }.frame(height: 116).clipShape(RoundedRectangle(cornerRadius: 9))
    }
}

private struct Thumbnail: View {
    let url: URL
    @LocalState private var image: CGImage?
    @LocalState private var failed = false
    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 2).resizable().scaledToFit()
            } else if failed {
                Label(tr("Unavailable", "Файл недоступен"), systemImage: "photo.badge.exclamationmark")
            } else {
                ProgressView().controlSize(.small)
            }
        }.task(id: url) {
            let thumb: CGImage?
            if url.pathExtension.lowercased() == "mp4" {
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
                generator.maximumSize = CGSize(width: 440, height: 300)
                thumb = try? await generator.image(at: .zero).image
            } else { thumb = await Self.read(url) }
            if !Task.isCancelled {
                image = thumb
                failed = thumb == nil
            }
        }
    }

    private nonisolated static func read(_ url: URL) async -> CGImage? {
        guard url.isFileURL, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceThumbnailMaxPixelSize: 400,
                                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
