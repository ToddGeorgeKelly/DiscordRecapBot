import SwiftUI

struct ContentView: View {
    @State private var model = RecapModel()
    @State private var selection: SidebarItem?

    private var selectedAward: Award? {
        guard case .award(let id) = selection else { return nil }
        return Award.all.first { $0.id == id }
    }

    private var selectedBoard: Leaderboard? {
        switch selection {
        case .award: model.boards.first { $0.id == selectedAward?.boardID }
        case .board(let id): model.boards.first { $0.id == id }
        case .haikus, nil: nil
        }
    }

    var body: some View {
        NavigationSplitView {
            SidebarView(model: model, selection: $selection)
                .navigationSplitViewColumnWidth(min: 280, ideal: 320)
        } detail: {
            if selection == .haikus {
                HaikuListView(haikus: model.haikus)
            } else if let board = selectedBoard {
                // New identity per selection so the Most/Least toggle resets to the award's direction.
                LeaderboardView(board: board, award: selectedAward,
                                singleMessages: model.boards.first { $0.id == selectedAward?.singleMessageBoardID })
                    .id(selection)
            } else if model.archive == nil {
                SetupGuideView()
            } else {
                ContentUnavailableView("Pick an award", systemImage: "trophy",
                                       description: Text("Choose an award or stat on the left to see who's on top (or bottom)."))
            }
        }
    }
}

#Preview {
    ContentView()
}
