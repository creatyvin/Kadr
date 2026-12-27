import SwiftUI
import UniformTypeIdentifiers

struct GoogleConnection: View {
    @ObservedObject var center: UploadCenter
    var client: GoogleClient? = .bundled
    @LocalState private var advanced = false
    @LocalState private var accepted = false
    @LocalState private var problem = ""

    @LocalState private var choice = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Button {
                    center.cancelLogin()
                } label: {
                    Label(tr("Back", "Назад"), systemImage: "chevron.left")
                }.buttonStyle(.link)
                Spacer()
                Text("YouTube").font(.callout).foregroundStyle(.secondary)
            }
            if center.connecting {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(tr("Waiting for Google…", "Ожидаем ответа Google…")).font(.headline)
                }
                Text(tr("Finish signing in in your browser. You can minimize this window with ⌘M. Return via Kadr → YouTube & Zoom to confirm the channel.",
                        "Завершите вход в браузере. Это окно можно свернуть клавишами ⌘M. Для подтверждения канала вернитесь через меню Kadr → YouTube и Zoom."))
                    .foregroundStyle(.secondary)
                HStack {
                    Button(tr("Minimize", "Свернуть")) {
                        (NSApp.keyWindow as? SettingsWindow)?.collapse(nil)
                    }
                    Button(tr("Cancel sign-in", "Отменить вход")) { center.cancelLogin() }
                }
            } else if let grant = center.grant {
                selection(grant)
            } else {
                Label(tr("Connect a YouTube channel", "Подключить канал YouTube"), systemImage: "person.crop.circle.badge.plus")
                    .font(.title2.bold())
                Text(tr("Choose your email in Google, then confirm the channel here. You can add more channels later.",
                        "Выберите почту в Google, затем подтвердите канал здесь. Другие каналы можно добавить позже."))
                targetField
                DisclosureGroup(tr("Several channels on this email?", "На этой почте несколько каналов?")) {
                    channelHelp.padding(.top, 6)
                }
                Divider()
                terms
                Toggle(tr("I agree to this use of my data and the YouTube terms.",
                          "Согласен с обработкой данных и условиями YouTube."), isOn: $accepted)
                if let client {
                    GoogleSignInButton {
                        problem = ""
                        center.connect(client)
                    }.disabled(!accepted)
                }
                DisclosureGroup(tr("Advanced · personal OAuth client", "Дополнительно · личный клиент OAuth"),
                                isExpanded: $advanced) {
                    manualSignIn
                }
                .onAppear { if client == nil { advanced = true } }
            }
            if center.grant == nil && (!problem.isEmpty || !center.error.isEmpty) {
                Text(problem.isEmpty ? center.error : problem).foregroundStyle(.red)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
    }

    private var targetField: some View {
        VStack(alignment: .leading, spacing: 5) {
            TextField(tr("@handle or channel ID (optional)", "@псевдоним или ID канала (необязательно)"), text: $center.target)
                .textFieldStyle(.roundedBorder)
            Text(tr("Enter a channel to prevent connecting a different one. This check stays on your Mac.",
                    "Если укажете канал, Kadr разрешит подключить только его. Проверка выполняется на Mac."))
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func selection(_ grant: YouTubeAPI.Grant) -> some View {
        let single = grant.channels.count == 1
        let selected = single ? grant.channels[0].id : choice
        let matches = grant.channels.filter { $0.matches(center.target) }
        let existing = center.accounts.contains { $0.id == selected }
        Text(single ? tr("Confirm the channel", "Подтвердите канал") : tr("Choose a channel", "Выберите канал"))
            .font(.title2.bold())
        Text(single ? tr("Google returned one channel. Check its details before connecting.",
                         "Google вернул один канал. Проверьте его перед подключением.")
                    : tr("Select the channel to connect. Kadr will verify access before saving it.",
                         "Выберите канал. Перед сохранением Kadr проверит доступ именно к нему."))
            .foregroundStyle(.secondary)
        ForEach(grant.channels) { channel in
            let chosen = channel.id == selected && channel.matches(center.target)
            Button {
                choice = channel.id
            } label: {
                HStack {
                    ChannelIdentity(channel: channel)
                    Spacer(minLength: 4)
                    Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(chosen ? Color.accentColor : .secondary)
                }.padding(10).background(RoundedRectangle(cornerRadius: 10)
                    .fill(chosen ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.07)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!channel.matches(center.target) || center.confirming)
        }
        if !center.error.isEmpty { Text(center.error).foregroundStyle(.red) }
        if matches.isEmpty {
            Label(tr("Google did not return the requested channel. Nothing was changed.",
                     "Google не вернул запрошенный канал. Настройки не изменились."), systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        } else if existing {
            Text(tr("Already connected. Only this channel’s sign-in will be updated.",
                    "Канал уже подключён. Обновится только доступ к нему.")).font(.callout)
        }
        HStack {
            Button(existing ? tr("Update access", "Обновить доступ") : tr("Connect channel", "Подключить канал")) {
                center.confirmChannel(selected)
            }.buttonStyle(.borderedProminent)
                .disabled(center.confirming || !matches.contains { $0.id == selected })
            if center.confirming { ProgressView().controlSize(.small) }
        }
        Text(tr("This does not change automatic upload destinations.", "Каналы автозагрузки не изменятся."))
            .font(.callout).foregroundStyle(.secondary)
        Divider()
        Text(tr("Need another channel?", "Нужен другой канал?")).font(.headline)
        channelHelp
        targetField.disabled(center.confirming)
        Button(tr("Sign in again with Google", "Войти через Google ещё раз")) {
            if !single && center.target.isEmpty, !choice.isEmpty { center.target = choice }
            choice = ""
            center.connect(grant.client)
        }.disabled(center.confirming)
    }

    private var channelHelp: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tr("Choose it on YouTube. If Google skips the channel picker, check your default channel. A YouTube Studio invitation alone does not grant API access.",
                    "Выберите канал на YouTube. Если Google пропускает выбор, проверьте канал по умолчанию. Приглашение в YouTube Studio само по себе не даёт доступа через API."))
                .font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 18) {
                Link(tr("Switch on YouTube", "Сменить канал YouTube"), destination: URL(string: "https://www.youtube.com/channel_switcher")!)
                Link(tr("Default channel", "Канал по умолчанию"), destination: URL(string: "https://www.youtube.com/account_advanced")!)
            }.font(.callout)
        }
    }

    private var terms: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(tr("Kadr uses YouTube API Services to display the channel name, handle, photo and subscriber count and send chosen videos and metadata directly to YouTube. Sign-in credentials stay in macOS Keychain. Queue, local paths and links stay on this Mac.",
                    "Через YouTube API Kadr получает название, псевдоним, фото и число подписчиков канала. Выбранные видео, названия и описания отправляются прямо на YouTube. Доступ хранится в Связке ключей macOS. Очередь, пути и ссылки остаются на Mac."))
            Text(tr("Disconnect in Kadr to remove saved access and channel history locally. Revoke access at Google. Uploaded videos stay on YouTube. Using this integration means you agree to YouTube’s terms.",
                    "Отключение в Kadr удалит локальный доступ и историю канала. Отозвать разрешение можно в Google. Загруженные видео останутся на YouTube. Используя интеграцию, вы принимаете условия YouTube."))
            HStack(spacing: 12) {
                Link(tr("Kadr privacy", "Политика Kadr"), destination: URL(string: "https://creatyvin.github.io/kadr/privacy/")!)
                Link(tr("YouTube terms", "Условия YouTube"), destination: URL(string: "https://www.youtube.com/t/terms")!)
                Link(tr("Google privacy", "Политика Google"), destination: URL(string: "https://policies.google.com/privacy")!)
                Link(tr("Revoke access", "Отозвать доступ"), destination: URL(string: "https://myaccount.google.com/connections")!)
            }
        }.font(.callout)
    }

    private var manualSignIn: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(tr("For a separate Desktop client, enable YouTube Data API v3 in its project.",
                    "Для своего клиента Desktop app включите YouTube Data API v3 в его проекте."))
                .font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 18) {
                Link("Google Cloud · Personal", destination: URL(string: "https://console.cloud.google.com/auth/overview/personal")!)
                Link("YouTube Data API v3", destination: URL(string: "https://console.cloud.google.com/apis/library/youtube.googleapis.com")!)
            }
            HStack {
                Button(tr("Select JSON and sign in…", "Выбрать JSON и войти…")) {
                    let dialog = NSOpenPanel()
                    dialog.allowedContentTypes = [.json]
                    guard dialog.runModal() == .OK, let url = dialog.url else { return }
                    do {
                        problem = ""
                        center.connect(try GoogleClient.imported(Data(contentsOf: url)))
                    } catch { problem = error.localizedDescription }
                }
                if !center.accounts.isEmpty {
                    Menu(tr("Reuse a client", "С тем же клиентом")) {
                        ForEach(center.accounts) { account in
                            Button(account.label) { center.connect(account.client) }
                        }
                    }.fixedSize()
                }
            }.disabled(!accepted)
        }.padding(.top, 6)
    }
}

struct GoogleSignInButton: View {
    let signIn: () -> Void
    var body: some View {
        Button(action: signIn) {
            HStack(spacing: 12) {
                Image("GoogleMark").resizable().frame(width: 44, height: 44)
                    .frame(width: 20, height: 20).clipped().accessibilityHidden(true)
                Text(tr("Sign in with Google", "Войти через Google")).font(.system(size: 14, weight: .medium))
            }.foregroundStyle(Color(white: 0.12)).padding(.horizontal, 16).frame(height: 40)
                .background(.white, in: Capsule())
                .overlay(Capsule().strokeBorder(Color(white: 0.46), lineWidth: 1))
                .contentShape(Capsule())
        }.buttonStyle(.plain)
        .accessibilityLabel(tr("Sign in with Google", "Войти через Google"))
    }
}

private struct UploadTerms: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(tr("By clicking upload, you certify that the content you are uploading complies with the YouTube Terms of Service (including the YouTube Community Guidelines). Please be sure not to violate others’ copyright or privacy rights.",
                    "Нажимая кнопку загрузки, вы подтверждаете, что контент соответствует условиям использования YouTube, включая правила сообщества. Не нарушайте авторские права и право на конфиденциальность других лиц."))
                .font(.caption).foregroundStyle(.secondary)
            Link("https://www.youtube.com/t/terms", destination: URL(string: "https://www.youtube.com/t/terms")!).font(.caption)
        }
    }
}

struct ChannelTestForm: View {
    @ObservedObject var center: UploadCenter
    let channel: YouTubeAccount
    @Environment(\.dismiss) private var dismiss
    @LocalState private var problem = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(tr("Test YouTube upload", "Проверка загрузки на YouTube"), systemImage: "play.rectangle")
                .font(.title2.bold())
            ChannelIdentity(channel: channel.channel)
            Label(Visibility.privateOnly.title, systemImage: "lock.fill").foregroundStyle(.secondary)
            if let job = center.channelTest(for: channel.id) {
                if let link = job.link {
                    Text(tr("This test was already uploaded. You can copy its link from the queue.",
                            "Тест уже загружен. Ссылку можно скопировать из очереди."))
                    Link(link.absoluteString, destination: link)
                } else {
                    Text(job.error ?? tr("This test is in the queue.", "Тест уже в очереди."))
                }
                Text(tr("To run a new test, remove the previous test from the queue. This keeps the video on YouTube.",
                        "Для нового теста уберите прежний тест из очереди. Ролик на YouTube сохранится."))
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button(tr("Close", "Закрыть")) { dismiss() }.keyboardShortcut(.cancelAction)
                    Spacer()
                    if let link = job.link {
                        Button(tr("Copy link", "Скопировать ссылку")) { center.copy(link); dismiss() }
                    }
                }
            } else {
                Text(tr("Kadr will upload its built-in 3-second animation without sound. Your recordings and auto-upload settings will stay unchanged.",
                        "Kadr отправит встроенную заставку без звука длиной 3 секунды. Ваши записи и настройки автозагрузки останутся без изменений."))
                if let url = center.testVideoURL {
                    Button(tr("Preview test video", "Посмотреть тестовый ролик")) { NSWorkspace.shared.open(url) }
                        .buttonStyle(.link)
                }
                Text(tr("The link will be copied when YouTube accepts the upload. A private link alone does not grant access.",
                        "После загрузки Kadr скопирует ссылку. Для просмотра закрытого видео одной ссылки недостаточно."))
                    .foregroundStyle(.secondary)
                UploadTerms()
                if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
                HStack {
                    Spacer()
                    Button(tr("Cancel", "Отмена")) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(tr("Upload private test", "Загрузить закрытый тест")) {
                        do { try center.enqueueTest(for: channel.id); dismiss() }
                        catch { problem = error.localizedDescription }
                    }.buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(22).frame(width: 470).fixedSize(horizontal: false, vertical: true)
    }
}

struct UploadForm: View {
    @ObservedObject var center: UploadCenter
    @Environment(\.dismiss) private var dismiss
    @LocalState private var options: UploadOptions
    @LocalState private var problem = ""
    var automatic: Bool
    var fileName: String?
    var submit: (UploadOptions) throws -> Void

    init(center: UploadCenter, options: UploadOptions, automatic: Bool = false, fileName: String? = nil,
         submit: @escaping (UploadOptions) throws -> Void) {
        self.center = center
        self._options = LocalState(initialValue: options)
        self.automatic = automatic
        self.fileName = fileName
        self.submit = submit
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if center.accounts.isEmpty {
                Text(tr("Connect a channel in YouTube & Zoom.", "Подключите канал в разделе «YouTube и Zoom»."))
            } else {
                Text(automatic ? tr("Auto-upload to YouTube", "Автозагрузка на YouTube") : tr("Upload to YouTube", "Загрузить на YouTube"))
                    .font(.title2.bold())
                if let fileName { Text(fileName).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary) }
                if automatic {
                    Text(options.source == .zoom
                         ? tr("Send every new Zoom MP4 from the selected folder to this channel. Only record and share with permission.",
                              "Отправлять на этот канал каждую новую запись Zoom из выбранной папки. Убедитесь, что у вас есть согласие на запись и передачу видео.")
                         : tr("After Stop, save each new Kadr video to your video folder and upload it without a preview.",
                              "После остановки сохранять каждое новое видео Kadr в папку видеозаписей и загружать без предпросмотра."))
                    if let folder = options.source == .zoom ? center.library.folder : Preferences.movieFolder {
                        Text(folder.path).font(.caption).lineLimit(2).truncationMode(.middle)
                    }
                }
                VStack(alignment: .leading, spacing: 9) {
                    ChannelPicker(accounts: center.accounts, selection: $options.channelID)
                    TextField(tr("Title", "Название"), text: $options.title)
                    if automatic {
                        Text(tr("A date and time will be added", "Добавится дата и время") + " · " + options.dated(Date()).title)
                            .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    TextField(tr("Description (optional)", "Описание (необязательно)"), text: $options.description, axis: .vertical)
                        .lineLimit(2...4)
                    Picker(tr("Visibility", "Доступ"), selection: $options.visibility) {
                        ForEach(Visibility.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Text(options.visibility.explanation)
                        .foregroundStyle(options.visibility == .privateOnly ? Color.secondary : .orange)
                    if !options.channelID.isEmpty && !valid {
                        Text(tr("Title required (up to 100 characters), description up to 5,000 bytes. Avoid < and >.",
                                "Укажите название до 100 знаков. Описание до 5000 байт. Символы < и > недопустимы.")).foregroundStyle(.red)
                    }
                }.textFieldStyle(.roundedBorder)
                Divider()
                Text(tr("Originals stay on your Mac. Kadr copies the link when the upload finishes. YouTube may need more time to process the video.",
                        "Оригинал останется на Mac. После загрузки Kadr скопирует ссылку в буфер. YouTube может понадобиться время на обработку."))
                UploadTerms()
            }
            if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button(tr("Cancel", "Отмена")) { dismiss() }.keyboardShortcut(.cancelAction)
                if !center.accounts.isEmpty {
                    Button(automatic ? tr("Enable auto-upload", "Включить автозагрузку") : tr("Upload to YouTube", "Загрузить на YouTube")) {
                        do { try submit(options); dismiss() }
                        catch { problem = error.localizedDescription }
                    }.disabled(!valid).buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(22).frame(width: 498).fixedSize(horizontal: false, vertical: true)
        .onAppear { center.refreshProfiles() }
        .onChange(of: center.accounts.count, initial: true) { _, count in
            if count == 1, options.channelID.isEmpty { options.channelID = center.accounts[0].id }
        }
    }

    private var valid: Bool {
        center.accounts.contains(where: { $0.id == options.channelID }) &&
            (automatic ? options.valid && options.dated(Date()).valid : options.valid)
    }
}

struct UploadMovieButton: View {
    @ObservedObject var movie: MovieSession
    @LocalState private var showing = false
    var body: some View {
        Button {
            movie.reviewPlayer?.pause()
            guard UploadCenter.shared.requireChannel() else { return }
            showing = true
        } label: {
            Label("YouTube…", systemImage: "arrow.up.circle.fill")
                .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).frame(height: 32)
                .background(.white.opacity(0.13), in: Capsule())
        }.buttonStyle(.plain)
        .sheet(isPresented: $showing) {
            UploadForm(center: .shared, options: UploadCenter.shared.defaults(for: .kadr, date: movie.started),
                       fileName: movie.filename + ".mp4") { options in
                movie.saveForYouTube(options)
            }
        }
    }
}
