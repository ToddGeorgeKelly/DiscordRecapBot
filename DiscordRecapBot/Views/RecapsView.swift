import SwiftUI

/// The Recaps page: every member who gets a `!recap` slide, and the selected one's slide scaled to fit, for the host to review.
struct RecapsView: View {
    let results: ServerResults
    @State private var selectedID: String?

    var body: some View {
        let members = results.recapMembers
        HStack(spacing: 0) {
            List(members, id: \.id, selection: $selectedID) { user in
                HStack(spacing: 10) {
                    AvatarCircle(userID: user.id, name: user.displayName, colorID: user.id, size: 28)
                    Text(twemoji: user.displayName)
                        .lineLimit(1)
                }
                .padding(.vertical, 2)
            }
            .frame(width: 240)
            Divider()
            preview(members: members)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("Recaps (\(members.count))")
        .onAppear {
            if selectedID == nil { selectedID = members.first?.id }
        }
    }

    @ViewBuilder
    private func preview(members: [ArchivedUser]) -> some View {
        if members.isEmpty {
            ContentUnavailableView("No recaps yet", systemImage: "person.crop.rectangle",
                                   description: Text("Everyone here is omitted or has nothing to show."))
        } else if let id = selectedID, let recap = results.recap(for: id) {
            VStack(alignment: .leading, spacing: 12) {
                GeometryReader { proxy in
                    let size = RecapSlideView.size
                    let scale = min(proxy.size.width / size.width, proxy.size.height / size.height)
                    RecapSlideView(recap: recap)
                        .frame(width: size.width, height: size.height)
                        .scaleEffect(scale)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                }
                .aspectRatio(RecapSlideView.size.width / RecapSlideView.size.height, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 8))
                Text("This is what \(recap.name) gets when they type !recap.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView("Pick someone", systemImage: "person.crop.rectangle",
                                   description: Text("Choose a member on the left to see their recap slide."))
        }
    }
}

#Preview("Recaps page") {
    RecapsView(results: ServerResults(archive: LikesPreviewData.archive, omitted: [], nsfwOverride: nil))
        .frame(width: 1100, height: 560)
}
