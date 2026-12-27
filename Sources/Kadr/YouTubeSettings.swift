import SwiftUI
import UniformTypeIdentifiers

struct YouTubeSettings: View {
    @ObservedObject var center: UploadCenter
    @LocalState private var disconnect: YouTubeAccount?
    @LocalState private var testChannel: YouTubeAccount?
    @LocalState private var rule: UploadOptions?
    @LocalState private var recording: UploadJob?
    @LocalState private var showAll = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if center.showingConnection {
                    GoogleConnection(center: center)
                } else {
                    channels
                    if !center.error.isEmpty {
                        HStack {
                            Text(center.error).foregroundStyle(.red)
                            Spacer()
                            Button(tr("Dismiss", "Закрыть")) { center.error = "" }
                        }
                    }
                    automation
                    queue
                    HStack {
                        Link("YouTube Studio", destination: URL(string: "https://studio.youtube.com/")!)
                        Spacer()
                        Link(tr("Verify for videos over 15 minutes", "Подтвердить канал для видео дольше 15 минут"),
                             destination: URL(string: "https://www.youtube.com/verify")!)
                    }.font(.callout)
                }
            }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .id(center.showingConnection)
        .onAppear { if !center.showingConnection { center.refreshProfiles() } }
        .sheet(item: $testChannel) { channel in
            ChannelTestForm(center: center, channel: center.accounts.first { $0.id == channel.id } ?? channel)
        }
        .sheet(item: $rule) { options in
            UploadForm(center: center, options: options, automatic: true) { try center.setRule($0, automatic: true) }
        }
        .sheet(item: $recording) { job in
            UploadForm(center: center, options: job.options, fileName: job.file.url.lastPathComponent) {
                try center.enqueue(job.file, options: $0)
            }
        }
        .alert(tr("Disconnect channel?", "Отключить канал?"), isPresented: Binding(
            get: { disconnect != nil }, set: { if !$0 { disconnect = nil } }), presenting: disconnect) { channel in
                Button(tr("Disconnect", "Отключить"), role: .destructive) { center.disconnect(channel.id) }
                Button(tr("Cancel", "Отмена"), role: .cancel) {}
        } message: { channel in
            Text(channel.label + "\n" + tr("Remove this channel’s sign-in, queue and links from Kadr. Local files and uploaded videos will remain.",
                                            "Kadr удалит доступ, очередь и ссылки этого канала. Файлы на Mac и видео на YouTube останутся."))
        }
    }

    private var channels: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(tr("YouTube channels", "Каналы YouTube"), systemImage: "play.rectangle.fill").font(.headline)
                Spacer()
                if !center.accounts.isEmpty {
                    if center.refreshing.isEmpty {
                        Button { center.refreshProfiles(force: true) } label: { Image(systemName: "arrow.clockwise") }
                            .buttonStyle(.plain)
                            .help(tr("Refresh channel details", "Обновить данные каналов"))
                            .accessibilityLabel(tr("Refresh channel details", "Обновить данные каналов"))
                    } else { ProgressView().controlSize(.small) }
                }
                if GoogleClient.bundled != nil {
                    GoogleSignInButton { center.beginSetup() }
                } else {
                    Button(tr("Add channel…", "Добавить канал…")) { center.beginSetup() }
                        .buttonStyle(.borderedProminent)
                }
            }
            if center.accounts.isEmpty {
                Text(tr("Connect a personal or work channel using Google. No videos are sent until you choose to upload.",
                        "Подключите личный или рабочий канал через Google. До выбора загрузки видео остаются на Mac."))
                    .foregroundStyle(.secondary)
            }
            if !center.profileErrors.isEmpty {
                Label(tr("Couldn’t update some channels. Hover over the warning for details, or retry with ↻.",
                         "Не все данные обновились. Наведите курсор на значок предупреждения или повторите ↻."),
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary).font(.callout)
            }
            ForEach(center.accounts) { account in
                HStack {
                    ChannelIdentity(channel: account.channel)
                    if let issue = center.profileErrors[account.id] {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                            .help(issue).accessibilityLabel(issue)
                    }
                    Spacer()
                    Button(tr("Test…", "Проверить…")) { testChannel = account }
                        .help(tr("Test a private 3-second upload", "Проверить закрытую загрузку · 3 секунды"))
                        .accessibilityLabel(tr("Test channel", "Проверить канал") + " · " + account.label)
                    Button(tr("Disconnect…", "Отключить…")) { disconnect = account }
                        .buttonStyle(.link)
                }
            }
        }
    }

    private var automation: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                sourceRow(.kadr)
                Divider()
                sourceRow(.zoom)
                HStack {
                    Button(tr("Zoom folder…", "Папка Zoom…")) { chooseZoom() }
                    if let folder = center.library.folder {
                        Text(folder.path).lineLimit(1).truncationMode(.middle).help(folder.path)
                        Spacer()
                        Button { changeFolder(nil) } label: { Image(systemName: "xmark.circle") }
                            .buttonStyle(.plain).help(tr("Stop watching", "Прекратить наблюдение"))
                    }
                }
                Text(tr("Choose Zoom’s local recording folder. New videos will appear below for manual upload even with auto-upload off. Older files can be selected manually.",
                        "Выберите папку локальных записей Zoom. Новые видео появятся в очереди даже при выключенной автозагрузке. Старые можно выбрать вручную."))
                    .font(.callout).foregroundStyle(.secondary)
                if !center.scanError.isEmpty { Text(center.scanError).foregroundStyle(.red) }
            }.padding(8)
        }
    }

    private func sourceRow(_ source: MovieSource) -> some View {
        let config = center.library[source]
        let enabled = config.enabledSince != nil
        let account = center.accounts.first { $0.id == config.options.channelID }
        return HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("Auto-upload", "Автозагрузка") + " · " + source.rawValue).font(.headline)
                if enabled {
                    if let account { ChannelIdentity(channel: account.channel, compact: true) }
                    else { Text(tr("Reconnect channel", "Подключите канал заново")).foregroundStyle(.orange) }
                    Label(config.options.visibility.title, systemImage: config.options.visibility == .privateOnly ? "lock.fill" : "globe")
                        .font(.callout).foregroundStyle(.secondary)
                } else if center.accounts.count > 1 {
                    ChannelPicker(accounts: center.accounts, selection: Binding(
                        get: { config.options.channelID },
                        set: { id in
                            var options = config.options
                            options.channelID = id
                            do { try center.setRule(options, automatic: false) }
                            catch { center.report(error) }
                        }))
                        .accessibilityLabel(tr("Default channel", "Канал по умолчанию") + " · " + source.rawValue)
                } else {
                    if let account { ChannelIdentity(channel: account.channel, compact: true) }
                    Text(tr("Manual upload", "Вручную")).font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if enabled {
                Button(tr("Edit…", "Изменить…")) { rule = config.options }
            }
            Toggle("", isOn: Binding(get: { enabled }, set: { value in
                if value {
                    guard !center.accounts.isEmpty else { center.beginSetup(); return }
                    if source == .zoom && center.library.folder == nil {
                        chooseZoom()
                        guard center.library.folder != nil else { return }
                    }
                    rule = config.options
                } else {
                    do { try center.setRule(config.options, automatic: false) }
                    catch { center.report(error) }
                }
            })).labelsHidden().toggleStyle(.switch).accessibilityLabel("YouTube · " + source.rawValue)
        }
    }

    private func chooseZoom() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = center.library.folder ?? URL.documentsDirectory.appendingPathComponent("Zoom")
        if panel.runModal() == .OK, let folder = panel.url { changeFolder(folder) }
    }

    private func changeFolder(_ url: URL?) {
        do { try center.setFolder(url) } catch { center.report(error) }
    }

    private var queue: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(tr("Uploads & links", "Загрузки и ссылки")).font(.headline)
                Spacer()
                Button(tr("Choose MP4…", "Выбрать MP4…")) {
                    guard !center.accounts.isEmpty else { center.beginSetup(); return }
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.mpeg4Movie]
                    panel.directoryURL = center.library.folder ?? Preferences.movieFolder
                    if panel.runModal() == .OK, let url = panel.url {
                        do {
                            let file = try MovieFile(url)
                            let source: MovieSource = ZoomScan.matches(url.lastPathComponent) ? .zoom : .kadr
                            recording = UploadJob(id: UUID(), file: file, options: center.defaults(for: source, date: file.created),
                                                  automatic: false, state: .ready)
                        } catch { center.report(error) }
                    }
                }
            }
            if center.visibleJobs.isEmpty {
                Text(tr("After each upload, Kadr copies the YouTube link to the clipboard. Originals stay on your Mac.",
                        "После каждой загрузки Kadr копирует ссылку YouTube в буфер обмена. Оригиналы остаются на Mac."))
                    .foregroundStyle(.secondary)
            }
            ForEach(center.visibleJobs.prefix(showAll ? Int.max : 8)) { job in
                Divider()
                jobRow(job)
            }
            if center.visibleJobs.count > 8 {
                Button(showAll ? tr("Show less", "Свернуть") : tr("Show all", "Показать все")) { showAll.toggle() }
            }
        }
    }

    private func jobRow(_ job: UploadJob) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Button { NSWorkspace.shared.open(job.file.url) } label: {
                    Image(systemName: "play.circle").font(.title2)
                }.buttonStyle(.plain).help(tr("Open original", "Открыть оригинал"))
                VStack(alignment: .leading, spacing: 2) {
                    Text(job.state == .ready ? job.file.url.lastPathComponent : job.options.title)
                        .lineLimit(1).truncationMode(.middle).help(job.file.url.path)
                    if job.state == .ready {
                        Text(job.file.created.formatted()).font(.caption).foregroundStyle(.secondary)
                    } else {
                        let channel = center.accounts.first { $0.id == job.options.channelID }?.label ?? "—"
                        Text(channel + " · " + job.options.visibility.title).font(.caption).lineLimit(2).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let link = job.link {
                    VideoStatusButton(center: center, job: job)
                    Button(tr("Copy link", "Скопировать ссылку")) { center.copy(link) }
                    Link(destination: link) { Image(systemName: "arrow.up.right.square") }.help("YouTube")
                } else if job.state == .ready {
                    Button(tr("Upload…", "Загрузить…")) {
                        guard !center.accounts.isEmpty else { center.beginSetup(); return }
                        var draft = job
                        draft.options = center.defaults(for: job.options.source, date: job.file.created)
                        recording = draft
                    }
                } else if job.state == .failed {
                    Button(tr("Retry", "Повторить")) { center.retry(job.id) }
                } else if center.active == job.id {
                    Text(center.retrying ? tr("Reconnecting…", "Повтор…") : "\(Int(center.progress * 100))%")
                } else { Text(tr("Queued", "В очереди")) }
                Button { center.dismiss(job.id) } label: { Image(systemName: "xmark.circle") }
                    .buttonStyle(.plain).help(job.state == .queued ? tr("Cancel upload", "Отменить загрузку")
                                                                 : tr("Remove from list", "Убрать из списка"))
            }
            if let error = job.error { Text(error).font(.callout).foregroundStyle(.red) }
            if center.active == job.id { ProgressView(value: center.progress) }
        }
    }
}

private struct VideoStatusButton: View {
    let center: UploadCenter
    let job: UploadJob
    @LocalState private var showing = false
    @LocalState private var status: YouTubeAPI.VideoStatus?
    @LocalState private var problem = ""
    private var title: String { tr("Check status on YouTube", "Проверить статус на YouTube") }

    var body: some View {
        Button {
            problem = ""
            status = nil
            showing = true
        } label: { Image(systemName: "info.circle") }
        .buttonStyle(.plain)
        .help(title).accessibilityLabel(title)
        .popover(isPresented: $showing) {
            VStack(alignment: .leading, spacing: 8) {
                if let account = center.accounts.first(where: { $0.id == job.options.channelID }) {
                    ChannelIdentity(channel: account.channel, compact: true)
                }
                if let status {
                    Label(status.title, systemImage: "play.rectangle")
                    Label(status.privacyStatus.title, systemImage: status.privacyStatus == .privateOnly ? "lock.fill" : "globe")
                    if status.privacyStatus != job.options.visibility {
                        Text(tr("Visibility has changed since upload.", "Доступ изменился после загрузки."))
                            .foregroundStyle(.orange)
                    }
                } else if !problem.isEmpty {
                    Text(problem).foregroundStyle(.red)
                } else {
                    HStack { ProgressView().controlSize(.small); Text(tr("Checking…", "Проверяем…")) }
                }
            }.padding(16).frame(width: 270, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            .task {
                do {
                    let result = try await center.videoStatus(job)
                    if !Task.isCancelled { status = result }
                } catch { if !Task.isCancelled { problem = error.localizedDescription } }
            }
        }
    }
}
