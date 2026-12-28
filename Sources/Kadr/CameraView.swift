import AppKit
import AVKit
import SwiftUI

enum CameraDesign {
    static let width: CGFloat = 560
    static let preview: CGFloat = 315
    static let bar: CGFloat = 48
    static let size = CGSize(width: width, height: preview + 2 * bar)
    static let mint = Color(red: 0.27, green: 0.9, blue: 0.78)
    static let ink = Color(red: 0.07, green: 0.09, blue: 0.12)
    static let panel = Color(red: 0.11, green: 0.125, blue: 0.16)
    static let bubble = CGSize(width: 228, height: 218)
    static let circle = CGRect(x: 32, y: 54, width: 164, height: 164)
    static let compactBubble = CGSize(width: bubble.width, height: circle.minY + 36)

    static func canDrag(at point: CGPoint, compact: Bool) -> Bool {
        if compact {
            return CGRect(x: 44, y: circle.minY, width: bubble.width - 88, height: 36).contains(point)
        }
        return hypot(point.x - circle.midX, point.y - circle.midY) <= circle.width / 2
    }

    static func lowerRight(in visible: CGRect) -> CGRect {
        let start = CGPoint(x: visible.maxX - bubble.width - 16, y: visible.minY + 20)
        return CGRect(origin: start, size: bubble).moved(dx: 0, dy: 0, in: visible)
    }

    static func centered(in screen: CGRect, visible: CGRect) -> CGRect {
        let start = CGPoint(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2)
        return CGRect(origin: start, size: size).moved(dx: 0, dy: 0, in: visible)
    }
}

struct CameraView: View {
    @ObservedObject var model: CameraModel
    @ObservedObject var movie: MovieSession
    var onRecord: () -> Void = {}
    var onChooseCamera: () -> Void = {}
    var onChooseMicrophone: () -> Void = {}
    var onSettings: () -> Void = {}
    var onDiscard: () -> Void = {}
    @LocalState private var copied = false
    private let mint = CameraDesign.mint

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 12).frame(height: CameraDesign.bar)
            ZStack {
                CameraDesign.ink
                if movie.phase == .ready, let player = movie.reviewPlayer {
                    MoviePreview(player: player)
                        .frame(width: CameraDesign.width, height: CameraDesign.preview)
                    if let warning = movie.warning {
                        VStack {
                            Text(warning).font(.callout).padding(8)
                                .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 9))
                            Spacer()
                        }.padding(10).allowsHitTesting(false)
                    }
                } else if movie.phase == .ready || movie.phase == .stopping {
                    if let image = movie.poster {
                        Image(decorative: image, scale: 1).resizable().scaledToFit().opacity(0.32)
                    }
                    VStack(spacing: 9) {
                        if movie.phase == .stopping {
                            ProgressView().controlSize(.small)
                            Text(tr("Finishing video…", "Завершаю запись…"))
                        } else {
                            Image(systemName: "exclamationmark.triangle").font(.system(size: 36)).foregroundStyle(mint)
                            Text(tr("Recording failed", "Ошибка записи")).font(.title2.bold())
                            if let warning = movie.warning { Text(warning).font(.callout) }
                        }
                    }.frame(maxWidth: 430).multilineTextAlignment(.center)
                } else if let image = model.image {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                    if model.mode == .screen && !movie.busy {
                        VStack {
                            Spacer()
                            Label(tr("Recording follows the camera circle between displays",
                                     "Записывается весь экран, на котором находится кружок"),
                                  systemImage: "display")
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(.black.opacity(0.65), in: Capsule())
                        }.padding(.bottom, 12)
                    }
                    if let count = model.countdown {
                        VStack {
                            HStack {
                                Text("\(count)").font(.system(size: 26, weight: .semibold, design: .rounded))
                                    .frame(width: 50, height: 50).background(.black.opacity(0.55), in: Circle())
                                    .overlay(Circle().strokeBorder(mint, lineWidth: 2))
                                    .accessibilityLabel(tr("Seconds remaining", "Осталось секунд") + " \(count)")
                                Spacer()
                            }
                            Spacer()
                        }.padding(12)
                    }
                } else if model.phase == .off {
                    VStack(spacing: 12) {
                        Label(tr("Screen only", "Только экран"), systemImage: "display").font(.title2.bold())
                        Button(tr("Turn camera on", "Включить камеру")) { model.open() }
                            .disabled(movie.busy || movie.issue != nil)
                    }
                } else { notice }
                if let issue = movie.issue {
                    Color.black.opacity(0.42)
                    VStack(spacing: 12) {
                        Text(issue.message).multilineTextAlignment(.center)
                        HStack(spacing: 10) {
                            if let settings = issue.settings {
                                Button(tr("Open Settings", "Открыть настройки")) { settings.open() }
                                    .buttonStyle(.borderedProminent).tint(.teal)
                            }
                            Button(copied ? tr("Copied", "Скопировано") : tr("Copy error", "Скопировать ошибку")) {
                                NSPasteboard.general.clearContents()
                                copied = NSPasteboard.general.setString(issue.message, forType: .string)
                            }
                            Button(tr("Close", "Закрыть")) { movie.issue = nil }
                        }
                        if issue.settings != nil && !movie.busy {
                            Button(tr("Manage Kadr permissions…", "Управление разрешениями Kadr…"), action: onSettings)
                                .buttonStyle(.plain).foregroundStyle(mint)
                        }
                    }.frame(maxWidth: 450).padding(18)
                        .background(CameraDesign.panel, in: RoundedRectangle(cornerRadius: 14))
                        .onDisappear { copied = false }
                }
            }.frame(width: CameraDesign.width, height: CameraDesign.preview).clipped()
            footer.padding(.horizontal, 12).frame(height: CameraDesign.bar)
        }
        .frame(width: CameraDesign.width, height: CameraDesign.size.height)
        .foregroundStyle(.white).background(CameraDesign.panel)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.15)))
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { model.onCancel?() } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                    .frame(width: 24, height: 24).background(.white.opacity(0.12), in: Circle())
            }.buttonStyle(.plain).keyboardShortcut(.cancelAction).disabled(movie.phase == .stopping)
                .help(tr("Cancel", "Отмена") + "  Esc")
            if movie.busy {
                Label(model.mode.title, systemImage: model.mode == .screen ? "display" : "video")
                Spacer()
                if movie.hasMovie {
                    Text(tr("Preview", "Просмотр")).foregroundStyle(mint)
                }
                Image(systemName: movie.microphone ? "mic.fill" : "mic.slash")
                Text("MP4").font(.caption.monospaced()).foregroundStyle(.secondary)
            } else {
                Button(action: onChooseCamera) {
                    HStack(spacing: 6) {
                        Image(systemName: "video")
                        Text(model.devices.first(where: { $0.id == model.selectedID })?.name
                             ?? tr("Camera", "Камера")).lineLimit(1).truncationMode(.middle)
                        Image(systemName: "chevron.down").font(.caption)
                    }.padding(.horizontal, 6).frame(height: 28).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(model.devices.isEmpty)
                    .help(tr("Choose camera", "Выбрать камеру"))
                Spacer(minLength: 4)
                let missing = movie.microphone && movie.input == nil
                let mic = movie.microphone ? movie.input?.name ?? tr("Disconnected", "Отключён")
                                           : tr("Mic off", "Микрофон выкл.")
                Button(action: onChooseMicrophone) {
                    HStack(spacing: 5) {
                        Image(systemName: missing ? "exclamationmark.triangle" : movie.microphone ? "mic.fill" : "mic.slash")
                        Text(mic).lineLimit(1).truncationMode(.middle)
                        Image(systemName: "chevron.down").font(.caption)
                    }
                    .foregroundStyle(missing ? Color.yellow : movie.microphone ? mint : .white)
                    .padding(.horizontal, 9).frame(height: 28).background(.white.opacity(0.09), in: Capsule())
                }.buttonStyle(.plain).disabled(movie.requestingMic)
                    .help(tr("Choose microphone", "Выбрать микрофон") + " · " + mic)
                if model.mode == .photo, let image = model.image {
                    Picker(tr("Photo resolution", "Разрешение фото"), selection: $model.size) {
                        ForEach(PhotoSize.allCases, id: \.self) { choice in
                            Text(choice.label(image)).tag(choice)
                        }
                    }.labelsHidden().frame(width: 120)
                }
            }
            SettingsButton(action: onSettings)
        }
    }

    @ViewBuilder private var footer: some View {
        if movie.phase.live {
            RecordingControls(movie: movie, cancel: { model.onCancel?() })
        } else if movie.phase == .ready {
            HStack {
                if movie.hasMovie {
                    Button(tr("Delete", "Удалить"), action: onDiscard)
                } else {
                    Button(tr("Close", "Закрыть")) { model.onCancel?() }
                }
                Spacer()
                if movie.hasMovie {
                    UploadMovieButton(movie: movie)
                    Button(tr("Save As…", "Сохранить как…")) { movie.saveAs() }
                        .buttonStyle(.bordered).controlSize(.large).fixedSize()
                        .help(tr("Choose a file name and folder, then copy the file",
                                 "Выбрать имя и папку, затем скопировать файл"))
                    primary(tr("Save", "Сохранить"), "square.and.arrow.down", movie.save)
                        .help(tr("Save in the video folder and copy the file", "Сохранить в папку видеозаписей и скопировать файл"))
                }
            }
        } else if movie.busy {
            ProgressView().controlSize(.small)
        } else {
            HStack(spacing: 6) {
                HStack(spacing: 2) {
                    ForEach(CameraMode.allCases, id: \.self) { mode in
                        Button { model.chooseMode(mode) } label: {
                            Text(mode.title)
                                .font(.system(size: 13, weight: .medium))
                                .padding(.horizontal, 11).frame(height: 27)
                                .background(.white.opacity(model.mode == mode ? 0.19 : 0), in: Capsule())
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .accessibilityAddTraits(model.mode == mode ? .isSelected : [])
                    }
                }.fixedSize().padding(3).background(.black.opacity(0.26), in: Capsule())
                Spacer(minLength: 0)
                if model.phase == .live || model.canRecord {
                    if model.mode == .photo {
                        if model.countdown != nil {
                            Button(action: model.manualShutter) {
                                Image(systemName: "timer").frame(width: 28, height: 28)
                            }.buttonStyle(.plain).help(tr("Stop countdown", "Остановить таймер"))
                        }
                        let take = model.delay == 0 ? tr("Take photo", "Сфотографировать")
                            : tr("Take in ", "Снять через ") + CameraDelay.label(model.delay)
                        primary(model.countdown == nil ? take : tr("Take now", "Снять сейчас"),
                                "camera.fill", model.shutter)
                    } else {
                        primary(tr("Start recording", "Начать запись"), "record.circle", onRecord)
                            .disabled(movie.requestingMic)
                    }
                }
            }
        }
    }

    private func primary(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(CameraDesign.ink).padding(.horizontal, 14).frame(height: 32)
                .background(mint, in: Capsule())
        }.buttonStyle(.plain).keyboardShortcut(.defaultAction).fixedSize()
    }

    @ViewBuilder private var notice: some View {
        VStack(spacing: 12) {
            Image(systemName: "camera.viewfinder").font(.system(size: 36, weight: .medium)).foregroundStyle(mint)
            switch model.phase {
            case .permission:
                Text(tr("Camera access", "Доступ к камере")).font(.title2.bold())
                Text(tr("Preview the camera first. Start capture when you are ready.",
                        "Сначала откроется предпросмотр. Начните съёмку, когда будете готовы."))
                Button(tr("Allow camera access", "Разрешить доступ к камере")) {
                    Task { await model.authorize() }
                }.buttonStyle(.borderedProminent).tint(.teal).controlSize(.large)
            case .denied:
                Text(tr("Enable Kadr under Privacy & Security → Camera, then return here.",
                        "Включите Kadr в разделе «Конфиденциальность и безопасность» → «Камера» и вернитесь сюда."))
                Button(tr("Open Settings", "Открыть настройки")) {
                    KadrAccess.camera.open()
                }
            case .restricted:
                Text(tr("Camera access is restricted on this Mac.", "На этом Mac доступ к камере ограничен."))
            case .failed(let reason):
                Text(reason)
                Button(tr("Try again", "Повторить")) { model.open() }
            case .waiting, .starting:
                ProgressView().controlSize(.small)
                Text(model.phase == .waiting ? tr("Waiting for permission…", "Ожидаем разрешения…")
                                              : tr("Starting camera…", "Запуск камеры…"))
            case .live, .off, .closed: EmptyView()
            }
        }.frame(width: 390).multilineTextAlignment(.center)
    }
}

struct RecordingControls: View {
    @ObservedObject var movie: MovieSession
    var cancel: () -> Void
    var screen = false
    var body: some View {
        HStack(spacing: screen ? 3 : 8) {
            Circle().fill(movie.phase == .paused ? Color.yellow : Color.red).frame(width: 8, height: 8)
            Text(movie.time).font(.system(size: screen ? 12 : 13, weight: .medium, design: .monospaced))
                .lineLimit(1).minimumScaleFactor(0.75)
            if screen { MovieMarkupButtons(markup: movie.markup) }
            Button(action: movie.togglePause) {
                Image(systemName: movie.phase == .paused ? "play.fill" : "pause.fill")
                    .frame(width: 28, height: 28).background(.white.opacity(0.14), in: Circle())
            }.help(movie.phase == .paused ? tr("Resume", "Продолжить") : tr("Pause", "Пауза"))
                .accessibilityLabel(movie.phase == .paused ? tr("Resume", "Продолжить") : tr("Pause", "Пауза"))
            Button(action: { movie.onStop?() }) {
                Image(systemName: "stop.fill").font(.system(size: 12))
                    .frame(width: 29, height: 29).background(.red, in: Circle())
            }.help(tr("Stop and review", "Остановить запись"))
                .accessibilityLabel(tr("Stop recording", "Остановить запись"))
            Button(action: cancel) {
                Image(systemName: "xmark").font(.system(size: 12)).frame(width: 24, height: 28)
            }.help(tr("Close recording", "Закрыть запись"))
                .accessibilityLabel(tr("Close recording", "Закрыть запись"))
        }.buttonStyle(.plain).foregroundStyle(.white)
    }
}

struct BubbleView: View {
    @ObservedObject var camera: CameraModel
    @ObservedObject var movie: MovieSession
    let cancel: () -> Void
    var record: () -> Void = {}
    var expand: () -> Void = {}
    var toggleCamera: () -> Void = {}
    var settings: () -> Void = {}

    private var compact: Bool { camera.phase == .off }
    private var size: CGSize { compact ? CameraDesign.compactBubble : CameraDesign.bubble }
    private var startLabel: String {
        compact ? tr("Record this display", "Записать этот экран")
                : tr("Record this display and camera", "Записать весь этот экран и камеру")
    }

    private func topButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold))
                .frame(width: 32, height: 32).background(CameraDesign.ink, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.18)))
                .contentShape(Circle())
        }.buttonStyle(.plain).foregroundStyle(.white).help(label).accessibilityLabel(label)
            .disabled(movie.phase == .preparing)
    }

    private var topControls: some View {
        HStack(spacing: 0) {
            topButton(compact ? "video.slash.fill" : "video.fill",
                      compact ? tr("Turn camera on", "Включить камеру")
                              : tr("Turn camera off and keep the screen", "Выключить камеру и оставить экран"),
                      action: toggleCamera)
            Spacer()
            topButton("gearshape.fill", tr("Recording settings", "Настройки записи"), action: settings)
        }.padding(.horizontal, 6).padding(.top, 2)
    }

    @ViewBuilder private var preview: some View {
        if compact {
            Label(tr("Screen only", "Только экран"), systemImage: "display")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                .frame(width: size.width, height: 36).background(CameraDesign.ink, in: Capsule())
                .help(tr("Drag to move or switch displays", "Перетащите панель по экрану или на другой монитор"))
        } else {
            ZStack {
                CameraDesign.ink
                if let image = camera.image {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                } else if camera.phase == .starting || camera.phase == .waiting {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "video.slash").font(.title).foregroundStyle(.white)
                }
            }.frame(width: CameraDesign.circle.width, height: CameraDesign.circle.height)
                .clipShape(Circle()).overlay(Circle().strokeBorder(.white, lineWidth: 2))
                .help(tr("Drag to move the camera or switch displays", "Перетащите кружок по экрану или на другой монитор"))
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            preview
            Group {
                if movie.phase.live { RecordingControls(movie: movie, cancel: cancel, screen: true) }
                else { launchControls }
            }.padding(.horizontal, movie.phase.live ? 7 : 12).frame(height: 44).background(CameraDesign.ink, in: Capsule())
        }.frame(width: size.width, height: size.height)
            .overlay(alignment: .top) { topControls }
            .environment(\.colorScheme, .dark)
    }

    private var launchControls: some View {
        HStack(spacing: 9) {
            if movie.phase == .preparing || movie.requestingMic || camera.phase == .starting || camera.phase == .waiting {
                ProgressView().controlSize(.small)
                Text(tr("Starting…", "Запуск…"))
            } else if camera.phase == .permission {
                Button(tr("Allow camera", "Разрешить камеру")) { Task { await camera.authorize() } }
            } else if movie.microphone && movie.input == nil {
                Button(tr("Choose microphone", "Выбрать микрофон"), action: settings)
            } else if !camera.canRecord {
                Button(tr("Camera settings", "Настройки камеры"), action: expand)
            } else {
                Button { Task { await movie.toggleMicrophone() } } label: {
                    Image(systemName: movie.microphone ? "mic.fill" : "mic.slash")
                        .foregroundStyle(movie.microphone ? CameraDesign.mint : .white)
                        .frame(width: 26, height: 28)
                }.help(movie.microphone ? tr("Mute ", "Выключить ") + (movie.input?.name ?? "")
                                          : tr("Enable microphone", "Включить микрофон"))
                Button(action: record) {
                    HStack(spacing: 6) {
                        Circle().fill(.red).frame(width: 10, height: 10)
                        Text(tr("Record", "Запись")).font(.system(size: 13, weight: .semibold))
                    }.padding(.horizontal, 12).frame(height: 28)
                        .background(.white.opacity(0.13), in: Capsule())
                }.help(startLabel).accessibilityLabel(startLabel)
            }
            Button(action: cancel) {
                Image(systemName: "xmark").font(.system(size: 12)).frame(width: 24, height: 28)
            }.help(tr("Close", "Закрыть"))
        }.buttonStyle(.plain).foregroundStyle(.white)
    }
}

private struct MoviePreview: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.videoGravity = .resizeAspect
        view.showsSharingServiceButton = false
        view.showsFullScreenToggleButton = false
        view.showsFrameSteppingButtons = true
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player?.pause()
        view.player = nil
    }
}
