import SwiftUI

/// Pick people to hide from this server's awards, stats, haikus, and show. Type @ to search members.
struct OmitPeopleView: View {
    let users: [ArchivedUser]
    let omitted: Set<String>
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

            TextField("Type @ to find someone", text: $text)
                .textFieldStyle(.roundedBorder)
                .onSubmit { if let first = suggestions.first { omit(first) } }

            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(suggestions, id: \.id) { user in
                        Button { omit(user) } label: {
                            Label("@\(user.displayName)", systemImage: "person.crop.circle")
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
                            Text("@\(user.displayName)")
                                .lineLimit(1)
                            Button("Remove \(user.displayName)", systemImage: "xmark.circle.fill") {
                                onChange(omitted.subtracting([user.id]))
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                        .padding(.horizontal, 10)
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
    ], omitted: omitted) { omitted = $0 }
    .frame(width: 700, height: 500)
}
