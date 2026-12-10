import SwiftUI

/// Cut awards with too little data, and force any award shown or hidden. Applies to the sidebar and the show.
struct ManageAwardsView: View {
    /// The server's awards: built-ins as renamed, custom awards, and After Hours.
    let awards: [Award]
    /// Every board after omitting people, After Hours included.
    let boards: [Leaderboard]
    let settings: AwardSettings
    let onChange: (AwardSettings) -> Void

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Manage awards")
                        .font(.largeTitle.bold())
                    Text("Awards with fewer people than the minimum are cut from the sidebar and the show. Awards nobody qualifies for are always cut. Raw Stats still shows every board.")
                        .foregroundStyle(.secondary)
                }
                Stepper("Minimum people per award: \(settings.minimumPeople)", value: Binding(
                    get: { settings.minimumPeople },
                    set: { minimum in
                        var changed = settings
                        changed.minimumPeople = max(1, minimum)
                        onChange(changed)
                    }), in: 1...100)
            }

            ForEach(Award.Column.allCases, id: \.self) { column in
                let awards = column.awards(from: awards)
                if !awards.isEmpty {
                    Section {
                        ForEach(awards) { award in
                            row(award)
                        }
                    } header: {
                        Text(twemoji: column.title)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: 700)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func row(_ award: Award) -> some View {
        let count = AwardFilter.peopleCount(for: award, in: boards)
        let visibility = AwardFilter.visibility(for: award, boards: boards, settings: settings)
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(twemoji: "\(award.emoji)  \(award.name)")
                // Cut statuses already say how many people there are.
                Text(visibility.isShown || visibility == .hiddenByHost
                     ? "\(count) \(AwardFilter.noun(for: award, count: count)) · \(AwardFilter.status(visibility, for: award))"
                     : AwardFilter.status(visibility, for: award))
                    .font(.caption)
                    .foregroundStyle(visibility.isShown ? .secondary : Color.orange)
            }
            Spacer()
            Picker("Show \(award.name)", selection: Binding(
                get: { settings.overrides[award.id] },
                set: { override in
                    var changed = settings
                    changed.overrides[award.id] = override
                    onChange(changed)
                })) {
                Text("Auto").tag(AwardSettings.Override?.none)
                Text("Show").tag(AwardSettings.Override?.some(.show))
                Text("Hide").tag(AwardSettings.Override?.some(.hide))
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
    }
}

#Preview {
    @Previewable @State var settings = AwardSettings(minimumPeople: 3, overrides: ["night_owl": .hide, "duo": .show])
    let entries = { (values: [Double]) in
        values.enumerated().map { Leaderboard.Entry(id: "p\($0.offset)", label: "Person \($0.offset)", value: $0.element) }
    }
    ManageAwardsView(awards: Award.all + Award.afterHours, boards: [
        Leaderboard(id: "messages", title: "Messages", blurb: "", category: .activity, entries: entries([120, 80, 40, 9])),
        Leaderboard(id: "nightOwl", title: "Night owl", blurb: "", category: .timing, entries: entries([12, 3, 1])),
        Leaderboard(id: "earlyBird", title: "Early bird", blurb: "", category: .timing, entries: entries([4, 2])),
        Leaderboard(id: "duos", title: "Duos", blurb: "", category: .pairs, entries: entries([30, 5])),
    ], settings: settings) { settings = $0 }
    .frame(width: 700, height: 600)
}
