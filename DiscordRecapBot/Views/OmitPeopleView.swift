import SwiftUI

/// Pick people to hide from this server's awards, stats, haikus, and show. Type @ to search members.
struct OmitPeopleView: View {
    let users: [ArchivedUser]
    let omitted: Set<String>
    /// How many people seen in the archive have left the server; nil until a scan records membership.
    let formerMemberCount: Int?
    let omitsFormerMembers: Bool
    let onToggleFormerMembers: (Bool) -> Void
    let onChange: (Set<String>) -> Void
    @State private var text = ""

    private var suggestions: [ArchivedUser] {
        OmitList.suggestions(for: text, users: users, omitted: omitted)
    }

    private var omittedUsers: [ArchivedUser] {
        users.filter { omitted.contains($0.id) }
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Omitted people")
                .font(.largeTitle.bold())
            Text("They won't appear in any award, stat, haiku, or the show. Their messages still count toward everyone else's numbers.")
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 4) {
                Toggle("Omit people no longer in the server", isOn: Binding(
                    get: { omitsFormerMembers }, set: onToggleFormerMembers))
                    .disabled(formerMemberCount == nil)
                Group {
                    if let formerMemberCount {
                        Text("Covers anyone who left, was kicked, or was banned: \(formerMemberCount) \(formerMemberCount == 1 ? "person" : "people") right now.")
                    } else {
                        Text("Rescan New Channels to find out who's still in the server.")
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            TextField("Type @ to find someone", text: $text)
                .textFieldStyle(.roundedBorder)
                .onSubmit { if let first = suggestions.first { omit(first) } }

            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(suggestions, id: \.id) { user in
                        Button { omit(user) } label: {
                            Label {
                                Text("@\(user.displayName)")
                            } icon: {
                                AvatarCircle(userID: user.id, name: user.displayName, colorID: user.id, size: 20)
                            }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 6)
                                .padding(.horizontal, 8)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .background(.background.secondary, in: .rect(cornerRadius: 8))
            }

            if omittedUsers.isEmpty {
                Text("Nobody is omitted.")
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)], alignment: .leading, spacing: 8) {
                    ForEach(omittedUsers, id: \.id) { user in
                        HStack(spacing: 4) {
                            AvatarCircle(userID: user.id, name: user.displayName, colorID: user.id, size: 20)
                            Text("@\(user.displayName)")
                                .lineLimit(1)
                            Button("Remove \(user.displayName)", systemImage: "xmark.circle.fill") {
                                onChange(omitted.subtracting([user.id]))
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 3)
                        .padding(.leading, 3)
                        .padding(.trailing, 10)
                        .background(.tint.opacity(0.15), in: .capsule)
                    }
                }
            }
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: 600, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func omit(_ user: ArchivedUser) {
        onChange(omitted.union([user.id]))
        text = ""
    }
}

#Preview {
    @Previewable @State var omitted: Set<String> = ["2"]
    OmitPeopleView(users: [
        ArchivedUser(id: "1", displayName: "Alice", isBot: false),
        ArchivedUser(id: "2", displayName: "Bob", isBot: false),
        ArchivedUser(id: "3", displayName: "Alfred", isBot: false),
    ], omitted: omitted, formerMemberCount: 3, omitsFormerMembers: true, onToggleFormerMembers: { _ in }) { omitted = $0 }
    .frame(width: 700, height: 500)
}
