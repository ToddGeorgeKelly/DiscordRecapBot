import SwiftUI

/// One background download as a slim determinate bar with "Downloading profiles 12 / 40" under it. Once finished it
/// says how it went (a check, or how many couldn't load) until the model takes it away.
struct DownloadProgressView: View {
    let progress: DownloadProgress
    /// Which server it's for, when that isn't obvious from the page.
    var serverName: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                .progressViewStyle(.linear)
                .tint(progress.isFinished && progress.failed > 0 ? .orange : nil)
            HStack(spacing: 4) {
                if progress.isFinished {
                    Image(systemName: progress.failed > 0 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(progress.failed > 0 ? .orange : .green)
                }
                Text(progress.label)
                    .monospacedDigit()
                if let serverName {
                    Text("· \(serverName)")
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(progress.isFinished ? "" : "\(progress.done) of \(progress.total)")
    }
}

/// Every running background download, stacked, for the bottom of the sidebar. Empty (and takes no room) when nothing runs.
struct DownloadsFooter: View {
    let entries: [DownloadTracker.Entry]
    /// A server's name by guild ID.
    let serverName: (String) -> String?

    var body: some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(entries, id: \.self) { entry in
                    DownloadProgressView(progress: entry.progress, serverName: serverName(entry.guildID))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

// MARK: Previews

#Preview("Downloads") {
    var running = DownloadProgress(job: .profiles, total: 40)
    for _ in 0..<12 { running.record(succeeded: true) }
    var gifs = DownloadProgress(job: .showGIFs, total: 8)
    for succeeded in [true, true, false, true, true, false, true, false] { gifs.record(succeeded: succeeded) }
    gifs.finish()
    return VStack(spacing: 0) {
        Spacer()
        DownloadsFooter(entries: [.init(guildID: "g1", progress: running), .init(guildID: "g1", progress: gifs)]) { _ in "Friends" }
    }
    .frame(width: 320, height: 200)
}
