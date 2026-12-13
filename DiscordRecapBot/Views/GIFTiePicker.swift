import SwiftUI

/// The Recaps page's sheet for picking someone's favorite GIF: every GIF they posted, most posted first, then most
/// reactions, each playing with its count. Clicking one makes it their favorite (on the page and in `!recap`) and closes the sheet.
struct GIFTiePicker: View {
    let name: String
    let favorites: PersonalRecap.Favorites
    let onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    private static let tile = CGSize(width: 240, height: 135)

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(twemoji: "\(name)’s favorite GIF").font(.title2.bold())
                Text(subtitle)
                    .foregroundStyle(.secondary)
            }
            // Someone can have dozens of GIFs, so the grid scrolls (and loads lazily).
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.tile.width + 16), spacing: 16)], spacing: 16) {
                    ForEach(favorites.gifChoices, id: \.ref.key) { choice in
                        option(choice)
                    }
                }
            }
            .frame(minHeight: 230, idealHeight: favorites.gifChoices.count > 3 ? 520 : 230, maxHeight: 620)
            HStack {
                Text("Until you pick, their most posted GIF is shown (most reacted if none repeat).")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(minWidth: 560)
    }

    private var subtitle: String {
        if favorites.hasGIFTie {
            return "\(favorites.tiedGIFs.count) GIFs are tied at \(times(favorites.gifCount)) each (listed first). Pick the one their recap shows."
        }
        return "Pick the one their recap shows. Most posted first, then most reactions."
    }

    private func option(_ choice: PersonalRecap.GIFChoice) -> some View {
        let gif = choice.ref
        let isCurrent = gif.key == favorites.gif?.key
        return Button {
            onPick(gif.key)
            dismiss()
        } label: {
            VStack(spacing: 8) {
                StageGIF(ref: gif, width: Self.tile.width, height: Self.tile.height)
                    .clipShape(.rect(cornerRadius: 12))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(isCurrent ? Color.yellow : .clear, lineWidth: 3)
                    }
                VStack(spacing: 2) {
                    Text(gif.label)
                        .fontWeight(.medium)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(isCurrent ? "\(choice.detail) · showing now" : choice.detail)
                        .font(.caption)
                        .foregroundStyle(isCurrent ? .primary : .secondary)
                }
                .frame(width: Self.tile.width)
            }
            .padding(8)
            .background(.black.opacity(0.85), in: .rect(cornerRadius: 16))
            .foregroundStyle(.white)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(gif.label), posted \(choice.detail)\(isCurrent ? ", showing now" : "")")
    }

    private func times(_ count: Int) -> String {
        "\(count.formatted()) \(count == 1 ? "time" : "times")"
    }
}

#Preview("GIF tie picker") {
    GIFTiePicker(name: "Alice", favorites: RecapPreviewData.tiedFavorites, onPick: { _ in })
        .environment(\.stageGIFs, StagePreviewData.gifCache)
        .frame(width: 860)
}

extension RecapPreviewData {
    /// A favorite GIF three ways tied at 12 posts, the second one picked, plus their other GIFs to pick from.
    static var tiedFavorites: PersonalRecap.Favorites {
        let gifs = StagePreviewData.previewGIFs
        let tied = Array(gifs.prefix(3))
        let choices = gifs.enumerated().map { index, gif in
            PersonalRecap.GIFChoice(ref: gif, count: index < 3 ? 12 : max(1, 6 - index), reactions: index * 3 % 7)
        }
        return PersonalRecap.Favorites(emoji: "😭", emojiCount: 40, gif: tied[1], gifCount: 12, tiedGIFs: tied,
                                       gifChoices: choices)
    }
}

#Preview("Recaps page slide, tied GIF") {
    // The Recaps page's preview pane (the full page preview trips a List crash in the canvas).
    var recap = RecapPreviewData.full
    recap.favorites = RecapPreviewData.tiedFavorites
    return RecapSlideView(recap: recap, onPickGIF: {})
        .environment(\.stageGIFs, StagePreviewData.gifCache)
        .frame(width: RecapSlideView.size.width, height: RecapSlideView.size.height)
        .scaleEffect(0.5)
        .frame(width: RecapSlideView.size.width / 2, height: RecapSlideView.size.height / 2)
        .clipShape(.rect(cornerRadius: 8))
        .padding(20)
}
