import SwiftUI

/// Make up awards for this server, and rename or re-describe the built-in ones.
struct CustomAwardsView: View {
    let settings: CustomAwardSettings
    /// The server's channels, for the channel rule.
    let channels: [ArchivedChannel]
    /// The server's most-used reactions, offered for the emoji rule.
    let suggestedEmoji: [String]
    let onChange: (CustomAwardSettings) -> Void

    @State private var editing: CustomAward?
    @State private var renaming: Award?

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Custom awards")
                        .font(.largeTitle.bold())
                    Text("Your awards go in their own House Rules column on the show and are counted from the saved scan, no rescan needed. You can also give any built-in award a new name, emoji, or description; its rule stays the same.")
                        .foregroundStyle(.secondary)
                }
                Button("Add Custom Award", systemImage: "plus") { editing = CustomAward() }
            }

            Section("House Rules") {
                if settings.awards.isEmpty {
                    Text("No custom awards yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(settings.awards) { custom in
                    HStack {
                        awardLabel(custom.award)
                        Spacer()
                        Button("Edit") { editing = custom }
                        Button("Delete", role: .destructive) {
                            var changed = settings
                            changed.delete(custom.id)
                            onChange(changed)
                        }
                    }
                }
            }

            ForEach(Award.Column.allCases, id: \.self) { column in
                let awards = column.awards(from: settings.mainAwards + settings.afterHoursAwards).filter { !$0.isCustom }
                if !awards.isEmpty {
                    Section("Rename · \(column.title)") {
                        ForEach(awards) { award in
                            HStack {
                                awardLabel(award)
                                Spacer()
                                if settings.renames[award.id] != nil {
                                    Text("Renamed")
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                }
                                Button("Rename…") { renaming = award }
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: 700)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .sheet(item: $editing) { award in
            CustomAwardEditor(draft: award, channels: channels, suggestedEmoji: suggestedEmoji) { saved in
                var changed = settings
                changed.save(saved)
                onChange(changed)
            }
        }
        .sheet(item: $renaming) { award in
            RenameAwardEditor(original: Award.all.first { $0.id == award.id } ?? Award.afterHours.first { $0.id == award.id } ?? award,
                              rename: settings.renames[award.id] ?? Award.Rename()) { rename in
                var changed = settings
                changed.setRename(rename, for: award.id)
                onChange(changed)
            }
        }
    }

    private func awardLabel(_ award: Award) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(twemoji: "\(award.emoji)  \(award.name)")
            Text(award.goesTo)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// Adds or edits one custom award: how it looks and the rule that decides it.
private struct CustomAwardEditor: View {
    @State var draft: CustomAward
    let channels: [ArchivedChannel]
    let suggestedEmoji: [String]
    let onSave: (CustomAward) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section("Award") {
                HStack {
                    TextField("Emoji", text: $draft.emoji)
                    EmojiPreview(emoji: draft.emoji)
                }
                TextField("Name", text: $draft.name, prompt: Text("Never Swears"))
                TextField("Goes to", text: $draft.goesTo, prompt: Text(draft.ruleSummary))
            }
            Section("Rule") {
                Picker("Rule", selection: $draft.rule) {
                    ForEach(CustomAward.Rule.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                ruleInput
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 480, minHeight: 360)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    onSave(draft)
                    dismiss()
                }
                .disabled(!draft.isComplete)
            }
        }
    }

    @ViewBuilder
    private var ruleInput: some View {
        switch draft.rule {
        case .mostWords, .leastWords:
            TextField("Words", text: $draft.words, prompt: Text("bro, no cap, fr"))
            Text(draft.rule == .leastWords
                 ? "Separate with commas. Whole words, any case; a message counts if it has any of them. Goes to the lowest share among people with \(CustomAwardStats.leastMinimum)+ messages, and zero can win."
                 : "Separate with commas. Whole words, any case (\"bro\" matches \"Bro!\" but not \"brother\"); a message counts once if it has any of them.")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .emoji:
            HStack {
                TextField("Emoji", text: $draft.ruleEmoji, prompt: Text("🔥 or :custom_name:"))
                EmojiPreview(emoji: draft.ruleEmoji)
                if !suggestedEmoji.isEmpty {
                    Menu("Top Reactions") {
                        ForEach(suggestedEmoji, id: \.self) { emoji in
                            Button(emoji) { draft.ruleEmoji = emoji }
                        }
                    }
                    .fixedSize()
                }
            }
            Text("Counts the emoji typed in messages plus reactions given with it. Skin tones count as the same emoji.")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .channel:
            Picker("Channel", selection: Binding(
                get: { draft.channelID },
                set: { id in
                    draft.channelID = id
                    draft.channelName = channels.first { $0.id == id }?.name ?? ""
                })) {
                Text("Pick a channel").tag("")
                ForEach(channels.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { channel in
                    Text("#\(channel.name)").tag(channel.id)
                }
            }
        }
    }
}

/// Gives a built-in award a new emoji, name, or description. Blank fields keep the default.
private struct RenameAwardEditor: View {
    /// The award as it ships, for the placeholders and the reset.
    let original: Award
    @State var rename: Award.Rename
    let onSave: (Award.Rename) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                HStack {
                    TextField("Emoji", text: $rename.emoji, prompt: Text(original.emoji))
                    EmojiPreview(emoji: rename.emoji.isEmpty ? original.emoji : rename.emoji)
                }
                TextField("Name", text: $rename.name, prompt: Text(original.name))
                TextField("Goes to", text: $rename.goesTo, prompt: Text(original.goesTo))
            } header: {
                Text(twemoji: "Rename \(original.emoji) \(original.name)")
            } footer: {
                Text("Blank fields keep the default. The rule that decides the winner doesn't change.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Button("Reset to Default", role: .destructive) {
                    onSave(Award.Rename())
                    dismiss()
                }
                .disabled(rename.isEmpty)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 460, minHeight: 300)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    onSave(rename)
                    dismiss()
                }
            }
        }
    }
}

/// How a typed emoji will look on the stage and in Discord. Text fields can only show the system's emoji.
private struct EmojiPreview: View {
    let emoji: String

    var body: some View {
        EmojiImage(emoji.isEmpty ? " " : emoji, size: 22)
            .frame(minWidth: 22, minHeight: 22)
            .help("How it looks in Discord")
    }
}

#Preview {
    @Previewable @State var settings = CustomAwardSettings(
        awards: [CustomAward(emoji: "🤬", name: "Never Swears", rule: .leastWords, words: "damn, heck, no way")],
        renames: ["yapper": Award.Rename(emoji: "📣", name: "Biggest Mouth")])
    CustomAwardsView(settings: settings, channels: [ArchivedChannel(id: "1", name: "memes", status: .complete)],
                     suggestedEmoji: ["🔥", ":pog:"]) { settings = $0 }
        .frame(width: 700, height: 700)
}
