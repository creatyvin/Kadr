import SwiftUI

private struct ChannelAvatar: View {
    let channel: YouTubeChannel
    let size: CGFloat
    @LocalState private var image: NSImage?
    private static let cache = NSCache<NSURL, NSImage>()

    var body: some View {
        ZStack {
            Circle().fill(Color.accentColor.opacity(0.13))
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Text(String(channel.name.prefix(1)).uppercased())
                    .font(.system(size: size * 0.43, weight: .semibold)).foregroundStyle(Color.accentColor)
            }
        }
        .frame(width: size, height: size).clipShape(Circle()).accessibilityHidden(true)
        .task(id: channel.thumbnail) {
            image = nil
            guard let url = channel.thumbnail else { return }
            if let cached = Self.cache.object(forKey: url as NSURL) { image = cached; return }
            guard let data = try? await YouTubeAPI.avatar(url), !Task.isCancelled,
                  let photo = NSImage(data: data), photo.isValid else { return }
            Self.cache.countLimit = 100
            Self.cache.setObject(photo, forKey: url as NSURL)
            image = photo
        }
    }
}

struct ChannelIdentity: View {
    let channel: YouTubeChannel
    var compact = false

    var body: some View {
        HStack(spacing: compact ? 7 : 10) {
            ChannelAvatar(channel: channel, size: compact ? 30 : 38)
                .id(channel.id)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(channel.name).font(compact ? .callout.weight(.medium) : .headline)
                        .lineLimit(1).truncationMode(.middle)
                    Text(channel.shortID).font(.caption.monospaced()).foregroundStyle(.secondary).fixedSize()
                }
                HStack(spacing: 5) {
                    if let handle = channel.customURL {
                        Text(handle).lineLimit(1).truncationMode(.middle).foregroundStyle(Color.accentColor)
                    }
                    if let audience = channel.audience {
                        if channel.customURL != nil { Text("·") }
                        Text(audience).lineLimit(1).layoutPriority(1)
                    }
                }.font(compact ? .caption : .callout).foregroundStyle(.secondary)
            }
        }
        .help(channel.label + "\n" + channel.id)
        .accessibilityElement(children: .combine)
    }
}

struct ChannelPicker: View {
    let accounts: [YouTubeAccount]
    @Binding var selection: String
    @LocalState private var open = false
    private var selected: YouTubeChannel? { accounts.first { $0.id == selection }?.channel }

    var body: some View {
        Button {
            open = true
        } label: {
            HStack(spacing: 8) {
                if let selected {
                    ChannelIdentity(channel: selected, compact: true)
                } else {
                    Text(tr("Choose a channel", "Выберите канал"))
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 9).padding(.vertical, 6)
            .background(.background, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tr("Channel", "Канал"))
        .accessibilityValue(selected?.label ?? "—")
        .popover(isPresented: $open) {
            ScrollView {
                VStack(spacing: 3) {
                    ForEach(accounts) { account in
                        Button {
                            selection = account.id
                            open = false
                        } label: {
                            HStack {
                                ChannelIdentity(channel: account.channel)
                                Spacer(minLength: 4)
                                if selection == account.id {
                                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                }
                            }.padding(7).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if account.id != accounts.last?.id { Divider() }
                    }
                }.padding(6)
            }
            .frame(width: 350, height: min(374, CGFloat(accounts.count) * 61 + 10))
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}
