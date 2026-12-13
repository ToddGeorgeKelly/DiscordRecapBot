import SwiftUI

/// Pick what counts as a "like" for Certified Banger and the recap slides, with the top messages under the current pick.
/// Avatars come from the `stageAvatars` environment.
struct LikesView: View {
    let rule: LikeRule
    /// Whether the scan read who reacted, which counting people needs.
    let canCountPeople: Bool
    /// The server's reaction emoji, most used first.
    let emojiOptions: [LikeRule.ReactionOption]
    /// The top messages under `rule`, hidden people left out.
    let preview: [LikedMessage]
    let onChange: (LikeRule) -> Void

    private static let shownEmojiOptions = 40

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Likes")
                    .font(.largeTitle.bold())
                Text("What counts as a like for 🫶 Certified Banger and each person's most-liked message. Switch and watch the top messages change below. Messages in NSFW channels are left out, since the winner is quoted on the show.")
                    .foregroundStyle(.secondary)

                Picker("Count", selection: Binding(get: { rule.mode }, set: { mode in
                    var picked = rule
                    picked.mode = mode
                    onChange(picked)
                })) {
                    ForEach(LikeRule.Mode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                            .selectionDisabled(mode == .uniquePeople && !canCountPeople)
                    }
                }
                .pickerStyle(.radioGroup)
                if !canCountPeople {
                    Label("People who reacted needs a scan that read who reacted. Rescan with “Track who reacted (slower)” on to use it.",
                          systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text(explanation)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if rule.mode == .chosenEmoji {
                    emojiPicker
                }

                Divider()
                Text("Top messages right now")
                    .font(.title2.bold())
                if preview.isEmpty {
                    ContentUnavailableView("No liked messages", systemImage: "heart.slash",
                                           description: Text(rule.mode == .chosenEmoji ? "No message got any of the picked emoji."
                                                             : "Nobody's messages got a reaction."))
                } else {
                    ForEach(Array(preview.enumerated()), id: \.element.id) { index, message in
                        HStack(alignment: .top, spacing: 12) {
                            Text("\(index + 1)")
                                .font(.title2.bold())
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 24)
                            LikedMessageCard(message: message, rule: rule)
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private var explanation: String {
        switch rule.mode {
        case .allReactions:
            "Adds up every reaction on the message, any emoji. Big reaction pile-ons win."
        case .uniquePeople:
            "Counts each person who reacted once, however many emoji they added. Your own reactions and bots don't count."
        case .chosenEmoji:
            "Adds up only the emoji you tick below, so a 💀 or 🤡 pile-on doesn't count as love."
        }
    }

    private var emojiPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Like emoji (\(rule.emoji.count) picked)").font(.headline)
            let options = mergedOptions
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 86), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(options) { option in
                    let isOn = rule.emoji.contains { LikeRule.normalized($0) == LikeRule.normalized(option.key) }
                    Button {
                        var picked = rule
                        if isOn {
                            picked.emoji.removeAll { LikeRule.normalized($0) == LikeRule.normalized(option.key) }
                        } else {
                            picked.emoji.append(option.key)
                        }
                        onChange(picked)
                    } label: {
                        HStack(spacing: 6) {
                            EmojiImage(option.emoji, size: 20)
                            Text(option.count.formatted())
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(isOn ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.08), in: .rect(cornerRadius: 8))
                        .overlay {
                            RoundedRectangle(cornerRadius: 8).strokeBorder(isOn ? Color.accentColor : .clear, lineWidth: 2)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            HStack {
                Button("Use the usual likes") { onChange(LikeRule(mode: .chosenEmoji)) }
                Text(LikeRule.defaultEmoji.joined(separator: " "))
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// The server's most-used reactions, plus any picked or default emoji the server hasn't used, so they can be unticked.
    private var mergedOptions: [LikeRule.ReactionOption] {
        var options = Array(emojiOptions.prefix(Self.shownEmojiOptions))
        for key in rule.emoji + LikeRule.defaultEmoji
        where !options.contains(where: { LikeRule.normalized($0.key) == LikeRule.normalized(key) }) {
            options.append(emojiOptions.first { LikeRule.normalized($0.key) == LikeRule.normalized(key) }
                           ?? LikeRule.ReactionOption(key: key, emoji: key, count: 0))
        }
        return options
    }
}

/// One liked message: the author's avatar and name, the message (its picture, if it has one), and its likes with the top reaction.
struct LikedMessageCard: View {
    let message: LikedMessage
    let rule: LikeRule

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AvatarCircle(userID: message.authorID, name: message.authorName, colorID: message.authorID, size: 40)
            VStack(alignment: .leading, spacing: 6) {
                Text(twemoji: message.authorName, size: 15)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                LikedMessageContent(message: message, maxImageHeight: 220, maxImageWidth: 420, badgeSize: 13, cornerRadius: 8, spacing: 6) { text, isCaption in
                    Text(twemoji: text, size: 14)
                        .font(.system(size: 14))
                        .lineLimit(isCaption ? 3 : 4)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 6) {
                    if let top = message.topReaction {
                        EmojiImage(top, size: 16)
                    }
                    Text(rule.countLabel(message.likes))
                        .font(.callout.weight(.semibold))
                        .monospacedDigit()
                }
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
    }
}

#Preview("Likes") {
    @Previewable @State var rule = LikeRule()
    LikesView(rule: rule, canCountPeople: true, emojiOptions: LikesPreviewData.options,
              preview: LikesPreviewData.top(rule)) { rule = $0 }
        .frame(width: 760, height: 820)
}

#Preview("Likes, only like emoji, no reactor data") {
    @Previewable @State var rule = LikeRule(mode: .chosenEmoji)
    LikesView(rule: rule, canCountPeople: false, emojiOptions: LikesPreviewData.options,
              preview: LikesPreviewData.top(rule)) { rule = $0 }
        .frame(width: 760, height: 900)
}

enum LikesPreviewData {
    /// The sample messages with pictures: Maximilian's also has three photos, and Alice's is a photo alone.
    static var archiveWithPictures: ServerArchive {
        var archive = archive
        for index in archive.messages.indices where ["1", "2"].contains(archive.messages[index].id) {
            archive.messages[index].attachmentCount = archive.messages[index].id == "2" ? 3 : 1
            if archive.messages[index].id == "1" { archive.messages[index].content = "" }
        }
        return archive
    }

    /// A cache holding a drawn sample picture for messages 1 and 2.
    static var likedImages: LikedImageCache {
        let cache = LikedImageCache(directory: FileManager.default.temporaryDirectory.appending(path: "LikedImagePreview"))
        let image = NSImage(size: NSSize(width: 640, height: 480), flipped: false) { rect in
            NSGradient(colors: [.systemPink, .systemOrange, .systemYellow])?.draw(in: rect, angle: 35)
            NSAttributedString(string: "🍕", attributes: [.font: NSFont.systemFont(ofSize: 220)]).draw(at: NSPoint(x: 200, y: 110))
            return true
        }
        if let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            for (id, more) in [("1", 0), ("2", 2)] {
                let message = LikedMessage(id: id, channelID: "general", authorID: "", authorName: "", timestamp: .now, quote: "", likes: 1)
                _ = cache.store(png, pathExtension: "png", moreCount: more, for: message)
            }
        }
        return cache
    }

    static var archive: ServerArchive {
        let start = Date(timeIntervalSince1970: 1_772_582_400)
        var archive = ServerArchive(guildID: "g", guildName: "The Group Chat", rangeStart: start, rangeEnd: start.addingTimeInterval(86400))
        for (id, name) in [("alice", "Alice"), ("bob", "Bob"), ("max", "Maximilian Fairweather"), ("carl", "Carl")] {
            archive.users[id] = ArchivedUser(id: id, displayName: name, isBot: false)
        }
        func message(_ id: String, _ author: String, _ text: String, _ reactions: [(String, Int)]) -> ArchivedMessage {
            ArchivedMessage(id: id, channelID: "general", authorID: author, timestamp: start, content: text, attachmentCount: 0,
                            stickerCount: 0, mentionedUserIDs: [], replyToAuthorID: nil, isEdited: false, isPinned: false,
                            reactions: reactions.map { ArchivedReaction(emoji: $0.0, emojiKey: $0.0, count: $0.1, userIDs: nil) })
        }
        archive.messages = [
            message("1", "alice", "ok but hear me out: pineapple on pizza is a personality test and most of you are failing it 🍍🍕",
                    [("💀", 40), ("😂", 22), ("❤️", 5)]),
            message("2", "max", "I just want to say I love this server and every single one of you, even <@bob> who keeps stealing my fries at lunch. Happy new year everyone, here's to another twelve months of chaos, memes, and the worst puns known to humankind 🎉",
                    [("❤️", 51), ("🔥", 22)]),
            message("3", "bob", "bro really said 'I'll be there in 5' three hours ago 😭", [("😂", 30), ("💯", 4)]),
            message("4", "carl", "made the bread 🍞", [("🔥", 18), ("👍", 9)]),
        ]
        return archive
    }

    static var options: [LikeRule.ReactionOption] { LikeRule.reactionOptions(in: archive) }

    static func top(_ rule: LikeRule) -> [LikedMessage] {
        MostLiked(archive: archive, rule: rule).top(3)
    }
}
