import SwiftUI

/// The Recaps page: every member who gets a `!recap` slide, and the selected one's slide scaled to fit, for the host to review.
struct RecapsView: View {
    let results: ServerResults
    /// The banners and profile colors still downloading (or just finished), if any.
    var profileProgress: DownloadProgress?
    /// When the rare awards' ranks show their share of the total, as the host set it on the Award show page.
    var rareShares = ShareOfTotal.RareRule()
    /// The show's scoring mode, which decides count or per-message ranks.
    var scoring = ScoringSettings()
    /// The Release recaps switch, `!recap` channel, and request log.
    let release: RecapReleasePanel
    /// Saves the host's pick among someone's tied favorite GIFs: user ID, GIF key.
    var onPickGIF: (String, String) -> Void = { _, _ in }
    @State private var selectedID: String?
    @State private var showsGIFPicker = false

    var body: some View {
        let members = results.recapMembers
        VStack(spacing: 0) {
            release
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            if let profileProgress {
                DownloadProgressView(progress: profileProgress)
                    .frame(maxWidth: 360, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
                    .help("Banners and profile colors download one person at a time. Slides fill in as they arrive.")
                    .transition(.opacity)
            }
            Divider()
            memberList(members)
                // Animated banners and frames move here too, so the host sees them as on the stage.
                .environment(\.animatesProfileArt, true)
        }
        .navigationTitle("Recaps (\(members.count))")
        .onAppear {
            if selectedID == nil { selectedID = members.first?.id }
        }
    }

    private func memberList(_ members: [ArchivedUser]) -> some View {
        HStack(spacing: 0) {
            List(members, id: \.id, selection: $selectedID) { user in
                RecapMemberRow(user: user)
            }
            .frame(width: 240)
            Divider()
            preview(members: members)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func preview(members: [ArchivedUser]) -> some View {
        if members.isEmpty {
            ContentUnavailableView("No recaps yet", systemImage: "person.crop.rectangle",
                                   description: Text("Everyone here is omitted or has nothing to show."))
        } else if let id = selectedID, let recap = results.recap(for: id, rareShares: rareShares, scoring: scoring) {
            VStack(alignment: .leading, spacing: 12) {
                GeometryReader { proxy in
                    let size = RecapSlideView.size
                    let scale = min(proxy.size.width / size.width, proxy.size.height / size.height)
                    RecapSlideView(recap: recap, onPickGIF: { showsGIFPicker = true })
                        .frame(width: size.width, height: size.height)
                        .scaleEffect(scale)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                }
                .aspectRatio(RecapSlideView.size.width / RecapSlideView.size.height, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 8))
                Text("This is what \(recap.name) gets when they type !recap.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .sheet(isPresented: $showsGIFPicker) {
                GIFTiePicker(name: recap.name, favorites: recap.favorites) { onPickGIF(recap.userID, $0) }
            }
        } else {
            ContentUnavailableView("Pick someone", systemImage: "person.crop.rectangle",
                                   description: Text("Choose a member on the left to see their recap slide."))
        }
    }
}

/// A member as a small Discord profile card: their banner (or profile color) as a strip, with their framed avatar
/// overlapping its lower edge and their name beside it.
struct RecapMemberRow: View {
    let user: ArchivedUser
    @Environment(\.stageAvatars) private var avatars
    @Environment(\.animatesProfileArt) private var animates
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let bannerHeight: CGFloat = 46
    static let avatarSize: CGFloat = 34

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ProfileBannerView(backdrop: ProfileBackdrop(art: avatars.art(userID: user.id), animates: animates,
                                                        reduceMotion: reduceMotion,
                                                        isProfilePending: avatars.isProfilePending(userID: user.id)))
                .frame(height: Self.bannerHeight)
                .clipShape(.rect(cornerRadius: 6))
            HStack(alignment: .bottom, spacing: 8) {
                AvatarCircle(userID: user.id, name: user.displayName, colorID: user.id, size: Self.avatarSize)
                    .background(.background, in: .circle.inset(by: -3))
                    .padding(.top, -Self.avatarSize / 2)
                Text(twemoji: user.displayName)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .padding(.bottom, 2)
            }
            .padding(.leading, 10)
        }
        .padding(.vertical, 4)
    }
}

/// The Recaps page's top bar: the Release recaps switch and `!recap` channel, whether the bot is answering, and the
/// latest requests. Off by default; the switch can't go on until a channel is picked.
struct RecapReleasePanel: View {
    let channels: [ArchivedChannel]
    let release: RecapRelease
    /// The channel's name for the status line.
    let channelName: String
    let hasToken: Bool
    /// The responder's line while it's answering (or stopped); nil when it never started.
    let status: RecapResponder.Status?
    let log: [RecapResponder.LogEntry]
    let onRelease: (Bool) -> Void
    let onChannel: (String?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 24) {
                Toggle("Release recaps", isOn: Binding(get: { release.isReleased }, set: onRelease))
                    .toggleStyle(.switch)
                    .disabled(release.channelID == nil && !release.isReleased)
                    .help("While on, anyone who types !recap in the channel gets their slide as a reply. Off stops answering.")
                ShowChannelPicker(title: "!recap channel", noneTitle: "None", channels: channels,
                                  channelID: release.channelID, onChange: onChannel)
                    .frame(width: 300)
                Spacer()
            }
            statusLine
            if !log.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(log) { entry in
                            HStack(spacing: 6) {
                                Image(systemName: entry.outcome.symbol)
                                    .foregroundStyle(entry.outcome.color)
                                    .frame(width: 16)
                                Text(entry.date, format: .dateTime.hour().minute().second())
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                Text(twemoji: entry.name).fontWeight(.medium)
                                Text(entry.outcome.summary).foregroundStyle(.secondary)
                            }
                            .font(.callout)
                            .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 96)
            }
        }
    }

    @ViewBuilder private var statusLine: some View {
        if release.isReleased, let status {
            VStack(alignment: .leading, spacing: 2) {
                Label(status.text, systemImage: status.isProblem ? "exclamationmark.triangle.fill" : "dot.radiowaves.left.and.right")
                    .foregroundStyle(status.isProblem ? .red : .green)
                if let note = status.note {
                    Text(note).font(.caption).foregroundStyle(.orange)
                }
            }
        } else {
            Text(idleText).foregroundStyle(.secondary)
        }
        Text("The bot needs View Channel, Read Message History, Send Messages and Attach Files in the channel, and Message Content Intent on in the Discord Developer Portal (Bot → Privileged Gateway Intents) to read !recap.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private var idleText: String {
        if release.channelID == nil { return "Pick a channel, then release recaps. Until then nobody can use !recap." }
        if !release.isReleased { return "Not released — nobody can use !recap in #\(channelName) yet." }
        if !hasToken { return "Connect with the bot token to answer !recap." }
        return "Starting…"
    }
}

extension RecapResponder.LogEntry.Outcome {
    var summary: String {
        switch self {
        case .sent: "got their slide"
        case .noRecap: "has no recap — sent the note"
        case .cooldown: "asked again within a minute — skipped"
        case .failed(let why): "failed — \(why)"
        }
    }

    var symbol: String {
        switch self {
        case .sent: "checkmark.circle.fill"
        case .noRecap: "text.bubble"
        case .cooldown: "hourglass"
        case .failed: "xmark.octagon.fill"
        }
    }

    var color: Color {
        switch self {
        case .sent: .green
        case .noRecap, .cooldown: .secondary
        case .failed: .red
        }
    }
}

#Preview("Recaps page") {
    let archive = LikesPreviewData.archiveWithTiedGIF
    let now = Date.now
    let names = Array(archive.users.values.map(\.displayName).sorted().prefix(3))
    let channels = [ArchivedChannel(id: "1", name: "general", status: .complete),
                    ArchivedChannel(id: "2", name: "bot-commands", status: .complete)]
    RecapsView(results: ServerResults(archive: archive, omitted: [], nsfwOverride: nil),
               release: RecapReleasePanel(
                channels: channels, release: RecapRelease(isReleased: true, channelID: "2"),
                channelName: "bot-commands", hasToken: true,
                status: .init(text: "Listening in #bot-commands · 3 requests answered", isProblem: false),
                log: [
                    .init(messageID: "4", name: names.first ?? "Alice", date: now, outcome: .cooldown),
                    .init(messageID: "3", name: "Quiet Quinn", date: now.addingTimeInterval(-40), outcome: .noRecap),
                    .init(messageID: "2", name: names.dropFirst().first ?? "Bob", date: now.addingTimeInterval(-95), outcome: .sent),
                    .init(messageID: "1", name: names.first ?? "Alice", date: now.addingTimeInterval(-100), outcome: .sent),
                ],
                onRelease: { _ in }, onChannel: { _ in }))
        .environment(\.stageGIFs, StagePreviewData.gifCache)
        .frame(width: 1100, height: 760)
}

#Preview("Recaps rows") {
    let avatars = StagePreviewData.bannerAvatars
    List(["alice", "bob", "carl"], id: \.self) { id in
        if let user = avatars.users[id] { RecapMemberRow(user: user) }
    }
    .frame(width: 240, height: 300)
    .environment(\.stageAvatars, avatars)
    .environment(\.stageIsSnapshot, true)
}

extension LikesPreviewData {
    /// The likes sample plus Alice posting three GIFs twice each, so her favorite GIF is a tie the host can pick from.
    static var archiveWithTiedGIF: ServerArchive {
        var archive = archive
        let gifs = ["https://tenor.com/view/cat-dance-gif-1", "https://giphy.com/gifs/happy-dog-2", "https://tenor.com/view/this-is-fine-gif-3"]
        for (index, link) in (gifs + gifs).enumerated() {
            archive.messages.append(ArchivedMessage(id: "\(10 + index)", channelID: "general", authorID: "alice",
                                                    timestamp: archive.rangeStart.addingTimeInterval(Double(index) * 60), content: link,
                                                    attachmentCount: 0, stickerCount: 0, mentionedUserIDs: [], replyToAuthorID: nil,
                                                    isEdited: false, isPinned: false, reactions: []))
        }
        return archive
    }
}
