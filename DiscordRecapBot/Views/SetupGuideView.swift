import SwiftUI

/// Shown until a scan exists: how to create and invite the bot.
struct SetupGuideView: View {
    private let steps: [(String, String)] = [
        ("Create the bot", "Go to discord.com/developers/applications → New Application. Name it anything (e.g. \"Recap Bot\")."),
        ("Turn on intents", "Open the Bot tab. Under Privileged Gateway Intents, turn on Server Members Intent and Message Content Intent. Save."),
        ("Copy the token", "On the Bot tab, press Reset Token and copy it. Paste it into Bot token on the left. Treat it like a password."),
        ("Invite it", "OAuth2 → URL Generator: tick \"bot\", then the permissions View Channels and Read Message History. Open the generated URL and add the bot to your server."),
        ("Scan", "Press Connect, pick the server, then Scan Server. You can stop any time; progress is saved and resumes."),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Set up your recap bot").font(.largeTitle.bold())
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: 12) {
                        Text("\(index + 1)")
                            .font(.headline)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(.tint.opacity(0.2)))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(step.0).font(.headline)
                            Text(step.1).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                }
                Text("Private channels only get scanned if the bot's role can see them.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text("Emoji graphics: Twemoji by Twitter, Inc. and contributors, CC-BY 4.0")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 12)
            }
            .padding(32)
            .frame(maxWidth: 640, alignment: .leading)
        }
    }
}

#Preview {
    SetupGuideView()
}
