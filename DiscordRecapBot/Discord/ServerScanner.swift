import Foundation

nonisolated struct ScanProgress: Sendable {
    var channelNames: [String]
    var channelsDone: Int
    var channelsTotal: Int
    var messagesCollected: Int
}

/// Walks every readable channel and thread in a server and fills in a `ServerArchive`.
/// Channels already marked complete are skipped, and a pending channel picks up after its
/// newest saved message, so an interrupted scan can resume without refetching.
nonisolated struct ServerScanner: Sendable {
    /// How many channels are fetched at once. Discord rate-limits each channel separately,
    /// so overlapping a few hides the time one channel spends waiting for its limit to reset.
    static let maxConcurrentChannels = 4
    let client: DiscordClient

    /// `onCheckpoint` gets the archive after every page and finished channel; any of them can be saved and resumed.
    func scan(into archive: inout ServerArchive,
              includeReactors: Bool,
              onProgress: (ScanProgress) async -> Void,
              onCheckpoint: (ServerArchive) async -> Void = { _ in }) async throws {
        archive.includesReactors = includeReactors

        // Members (needs the Server Members intent; without it we fall back to message authors).
        if let members = try? await client.members(guildID: archive.guildID) {
            for member in members {
                archive.users[member.user.id] = ArchivedUser(
                    id: member.user.id, displayName: member.nick ?? member.user.displayName, isBot: member.user.bot ?? false)
            }
            archive.memberIDs = Set(members.map(\.user.id))
        }

        let channels = try await allReadableChannels(archive: archive)
        for channel in channels {
            let isNSFW = channel.nsfw ?? false
            // Channels already in the archive keep their messages but pick up the current NSFW flag.
            if let index = archive.channels.firstIndex(where: { $0.id == channel.id }) {
                archive.channels[index].isNSFW = isNSFW
                // The bot may have been given access since; try it again.
                if archive.channels[index].status == .noAccess { archive.channels[index].status = .pending }
            } else {
                archive.channels.append(ArchivedChannel(id: channel.id, name: channel.name ?? channel.id, status: .pending,
                                                        isNSFW: isNSFW))
            }
        }

        let total = archive.channels.count
        let queue = archive.channels.indices.filter { archive.channels[$0].status == .pending }
        var nextInQueue = 0
        var running = Set<Int>() // channel indices
        let (events, sink) = AsyncStream.makeStream(of: ChannelEvent.self)
        defer { sink.finish() }

        // Children only fetch; this task alone touches the archive and calls the callbacks.
        try await withThrowingTaskGroup(of: Void.self) { group in
            func startChannels() {
                while running.count < Self.maxConcurrentChannels, nextInQueue < queue.count {
                    let index = queue[nextInQueue]
                    nextInQueue += 1
                    let channelID = archive.channels[index].id
                    // Pick up after the newest message an interrupted earlier attempt already saved.
                    let saved = archive.messages.filter { $0.channelID == channelID }
                    let resumeID = saved.max { (UInt64($0.id) ?? 0) < (UInt64($1.id) ?? 0) }?.id
                    archive.channels[index].messageCount = saved.count
                    running.insert(index)
                    let (start, end) = (archive.rangeStart, archive.rangeEnd)
                    group.addTask {
                        do {
                            let status = try await scanChannel(id: channelID, after: resumeID, from: start, to: end,
                                                               includeReactors: includeReactors) { messages, users in
                                sink.yield(.page(index: index, messages: messages, users: users))
                            }
                            sink.yield(.finished(index: index, status: status))
                        } catch {
                            sink.yield(.failed(error))
                        }
                    }
                }
            }
            func reportProgress() async {
                await onProgress(ScanProgress(
                    channelNames: running.sorted().map { archive.channels[$0].name },
                    channelsDone: archive.channels.filter { $0.status != .pending }.count,
                    channelsTotal: total, messagesCollected: archive.messages.count))
            }

            try Task.checkCancellation()
            startChannels()
            guard !running.isEmpty else { return }
            await reportProgress()
            eventLoop: for await event in events {
                switch event {
                case let .page(index, messages, users):
                    // Merged page by page, so a stopped scan keeps everything fetched so far.
                    archive.channels[index].messageCount += messages.count
                    archive.messages += messages
                    users.forEach { remember($0, in: &archive) }
                    archive.lastUpdated = Date()
                    await onCheckpoint(archive)
                    await reportProgress()
                case let .failed(error):
                    throw error // leaving the group cancels the other channels
                case let .finished(index, status):
                    running.remove(index)
                    archive.channels[index].status = status
                    archive.lastUpdated = Date()
                    await onCheckpoint(archive)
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
        /// One page of messages, oldest first, plus authors and reactors seen for the first time.
        case page(index: Int, messages: [ArchivedMessage], users: [DiscordUser])
        case finished(index: Int, status: ArchivedChannel.Status)
        case failed(any Error)
    }

    /// Fetches one channel's messages (and reactors) after `resumeID` without touching the archive,
    /// handing each page to `onPage`. A channel the bot can't read finishes as `.noAccess`.
    private func scanChannel(id channelID: String, after resumeID: String?, from start: Date, to end: Date,
                             includeReactors: Bool,
                             onPage: @Sendable ([ArchivedMessage], [DiscordUser]) -> Void) async throws -> ArchivedChannel.Status {
        var seen = Set<String>()
        let status: ArchivedChannel.Status
        do {
            try await client.messages(channelID: channelID, after: resumeID, from: start, to: end) { page in
                var collected: [ArchivedMessage] = []
                var users: [DiscordUser] = []
                func see(_ user: DiscordUser) {
                    if seen.insert(user.id).inserted { users.append(user) }
                }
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
                onPage(collected, users)
            }
            status = .complete
        } catch let error as DiscordError {
            guard case .http(let code, _) = error, code == 403 || code == 404 else { throw error }
            status = .noAccess
        }
        return status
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
        // Threads in an age-restricted channel are age-restricted too.
        let nsfwParents = Set(topLevel.filter { $0.nsfw == true }.map(\.id))
        for index in result.indices where result[index].nsfw == nil {
            result[index].nsfw = result[index].parentId.map(nsfwParents.contains) ?? false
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
