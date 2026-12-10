import Foundation

nonisolated struct ScanProgress: Sendable {
    var channelNames: [String]
    var channelsDone: Int
    var channelsTotal: Int
    var messagesCollected: Int
}

/// Walks every readable channel and thread in a server and fills in a `ServerArchive`.
/// Channels already marked complete are skipped, so an interrupted scan can resume.
nonisolated struct ServerScanner: Sendable {
    /// How many channels are fetched at once. Discord rate-limits each channel separately,
    /// so overlapping a few hides the time one channel spends waiting for its limit to reset.
    static let maxConcurrentChannels = 4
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
        let queue = archive.channels.indices.filter { archive.channels[$0].status == .pending }
        var nextInQueue = 0
        var running: [Int: Int] = [:] // channel index → messages collected so far
        let (events, sink) = AsyncStream.makeStream(of: ChannelEvent.self)
        defer { sink.finish() }

        // Children only fetch; this task alone touches the archive and calls the callbacks.
        try await withThrowingTaskGroup(of: Void.self) { group in
            func startChannels() {
                while running.count < Self.maxConcurrentChannels, nextInQueue < queue.count {
                    let index = queue[nextInQueue]
                    nextInQueue += 1
                    let channelID = archive.channels[index].id
                    // Drop partial results from an interrupted earlier attempt at this channel.
                    archive.messages.removeAll { $0.channelID == channelID }
                    running[index] = 0
                    let (start, end) = (archive.rangeStart, archive.rangeEnd)
                    group.addTask {
                        do {
                            let result = try await scanChannel(index, id: channelID, from: start, to: end,
                                                               includeReactors: includeReactors) { collected in
                                sink.yield(.page(index: index, collected: collected))
                            }
                            sink.yield(.finished(result))
                        } catch {
                            sink.yield(.failed(error))
                        }
                    }
                }
            }
            func reportProgress() async {
                await onProgress(ScanProgress(
                    channelNames: running.keys.sorted().map { archive.channels[$0].name },
                    channelsDone: archive.channels.filter { $0.status != .pending }.count,
                    channelsTotal: total, messagesCollected: archive.messages.count + running.values.reduce(0, +)))
            }

            try Task.checkCancellation()
            startChannels()
            guard !running.isEmpty else { return }
            await reportProgress()
            eventLoop: for await event in events {
                switch event {
                case let .page(index, collected):
                    running[index] = collected
                    await reportProgress()
                case let .failed(error):
                    throw error // leaving the group cancels the other channels
                case let .finished(result):
                    running[result.index] = nil
                    archive.channels[result.index].status = result.status
                    archive.channels[result.index].messageCount = result.messages.count
                    archive.messages += result.messages
                    result.users.forEach { remember($0, in: &archive) }
                    archive.lastUpdated = Date()
                    await onChannelFinished(archive)
                    try Task.checkCancellation()
                    startChannels()
                    if running.isEmpty { break eventLoop }
                    await reportProgress()
                }
            }
            // The stream only ends early when this task is cancelled.
            if !running.isEmpty { throw CancellationError() }
        }
    }

    // MARK: One channel

    /// What a channel's child task tells the parent task.
    private enum ChannelEvent: Sendable {
        case page(index: Int, collected: Int)
        case finished(ChannelResult)
        case failed(any Error)
    }

    private struct ChannelResult: Sendable {
        let index: Int
        let status: ArchivedChannel.Status
        let messages: [ArchivedMessage]
        /// Authors and reactors, first sighting only, in the order they were seen.
        let users: [DiscordUser]
    }

    /// Fetches one channel's messages (and reactors) without touching the archive.
    /// A channel the bot can't read comes back as `.noAccess` with whatever it got so far.
    private func scanChannel(_ index: Int, id channelID: String, from start: Date, to end: Date, includeReactors: Bool,
                             onPage: @Sendable (Int) -> Void) async throws -> ChannelResult {
        var collected: [ArchivedMessage] = []
        var users: [DiscordUser] = []
        var seen = Set<String>()
        func see(_ user: DiscordUser) {
            if seen.insert(user.id).inserted { users.append(user) }
        }
        let status: ArchivedChannel.Status
        do {
            try await client.messages(channelID: channelID, from: start, to: end) { page in
                for message in page {
                    var archived = ArchivedMessage(message)
                    see(message.author)
                    if includeReactors {
                        let (reactions, reactors) = try await withReactors(archived)
                        archived.reactions = reactions
                        reactors.forEach(see)
                    }
                    collected.append(archived)
                }
                onPage(collected.count)
            }
            status = .complete
        } catch let error as DiscordError {
            guard case .http(let code, _) = error, code == 403 || code == 404 else { throw error }
            status = .noAccess
        }
        return ChannelResult(index: index, status: status, messages: collected, users: users)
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
