import Foundation

nonisolated struct ScanProgress: Sendable {
    var channelName: String
    var channelsDone: Int
    var channelsTotal: Int
    var messagesCollected: Int
}

/// Walks every readable channel and thread in a server and fills in a `ServerArchive`.
/// Channels already marked complete are skipped, so an interrupted scan can resume.
nonisolated struct ServerScanner: Sendable {
    let client: DiscordClient

    func scan(into archive: inout ServerArchive,
              includeReactors: Bool,
              onProgress: (ScanProgress) async -> Void,
              onChannelFinished: (ServerArchive) async -> Void = { _ in }) async throws {
        archive.includesReactors = includeReactors

        // Members (needs the Server Members intent; without it we fall back to message authors).
        if let members = try? await client.members(guildID: archive.guildID) {
            for member in members {
                archive.users[member.user.id] = ArchivedUser(
                    id: member.user.id, displayName: member.nick ?? member.user.displayName, isBot: member.user.bot ?? false)
            }
        }

        let channels = try await allReadableChannels(archive: archive)
        for channel in channels where !archive.channels.contains(where: { $0.id == channel.id }) {
            archive.channels.append(ArchivedChannel(id: channel.id, name: channel.name ?? channel.id, status: .pending))
        }

        let total = archive.channels.count
        for index in archive.channels.indices where archive.channels[index].status == .pending {
            try Task.checkCancellation()
            let channelID = archive.channels[index].id
            let doneSoFar = archive.channels.filter { $0.status != .pending }.count
            await onProgress(ScanProgress(channelName: archive.channels[index].name, channelsDone: doneSoFar,
                                          channelsTotal: total, messagesCollected: archive.messages.count))

            // Drop partial results from an interrupted earlier attempt at this channel.
            archive.messages.removeAll { $0.channelID == channelID }
            var collected: [ArchivedMessage] = []
            do {
                try await client.messages(channelID: channelID, from: archive.rangeStart, to: archive.rangeEnd) { page in
                    for message in page {
                        var archived = ArchivedMessage(message)
                        remember(message.author, in: &archive)
                        if includeReactors {
                            let (reactions, reactors) = try await withReactors(archived)
                            archived.reactions = reactions
                            reactors.forEach { remember($0, in: &archive) }
                        }
                        collected.append(archived)
                    }
                    await onProgress(ScanProgress(channelName: archive.channels[index].name, channelsDone: doneSoFar,
                                                  channelsTotal: total, messagesCollected: archive.messages.count + collected.count))
                }
                archive.channels[index].status = .complete
            } catch let error as DiscordError {
                guard case .http(let status, _) = error, status == 403 || status == 404 else { throw error }
                archive.channels[index].status = .noAccess
            }

            archive.messages += collected
            archive.channels[index].messageCount = collected.count
            archive.lastUpdated = Date()
            await onChannelFinished(archive)
        }
    }

    // MARK: Helpers

    /// Fills in who reacted with each emoji. Also returns the reactors so people who
    /// only react (and never post) still get a name.
    private func withReactors(_ message: ArchivedMessage) async throws -> ([ArchivedReaction], [DiscordUser]) {
        var reactions = message.reactions
        var everyone: [DiscordUser] = []
        for index in reactions.indices {
            let users = try await client.reactors(channelID: message.channelID, messageID: message.id,
                                                  emojiKey: reactions[index].emojiKey)
            everyone += users
            reactions[index].userIDs = users.map(\.id)
        }
        return (reactions, everyone)
    }

    private func remember(_ user: DiscordUser, in archive: inout ServerArchive) {
        if archive.users[user.id] == nil {
            archive.users[user.id] = ArchivedUser(id: user.id, displayName: user.displayName, isBot: user.bot ?? false)
        }
    }

    private func allReadableChannels(archive: ServerArchive) async throws -> [DiscordChannel] {
        let topLevel = try await client.channels(guildID: archive.guildID)
        var result = topLevel.filter(\.hasMessages)
        if let active = try? await client.activeThreads(guildID: archive.guildID) {
            result += active
        }
        for parent in topLevel where parent.hasThreads {
            if let archived = try? await client.archivedPublicThreads(channelID: parent.id, since: archive.rangeStart) {
                result += archived
            }
        }
        // Skip threads/channels created after the range ends, and de-duplicate.
        var seen = Set<String>()
        return result.filter { channel in
            guard seen.insert(channel.id).inserted else { return false }
            guard let created = Snowflake.date(from: channel.id) else { return true }
            return created < archive.rangeEnd
        }
    }
}
