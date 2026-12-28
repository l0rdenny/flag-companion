import ChallengeLibrary
import SwiftUI

struct LibraryBrowser: View {
    @Bindable var model: LibraryModel
    @Environment(\.appTheme) private var theme
    @State private var position: ScrollPosition
    @State private var query: String
    @FocusState private var rowFocus: URL?
    @ScaledMetric(relativeTo: .body) private var cardWidth = 206
    @ScaledMetric private var inset = 22

    private var collapsed: Set<URL> {
        get { model.collapsedFolders }
        nonmutating set { model.collapsedFolders = newValue }
    }

    init(model: LibraryModel) {
        self.model = model
        _query = State(initialValue: model.searchText)
        _position = State(initialValue: ScrollPosition(y: model.scrollOffset))
    }

    var body: some View {
        let folders = model.filteredCTFs(query)
        let noResults = folders.isEmpty && !query.isEmpty && model.creation == nil
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if query.isEmpty && !model.recentChallenges.isEmpty {
                        Text("Recent challenges").font(.title2.bold())
                        recents
                            .padding(.bottom, 10)
                    }
                    HStack {
                        if !noResults {
                            Text(query.isEmpty ? "CTFs" : "Search results").font(.title2.bold())
                        }
                        Spacer()
                        Button("New CTF", systemImage: "folder.badge.plus") {
                            model.creation = .ctf
                        }
                        .buttonStyle(PrimaryActionStyle())
                        .help("New CTF (⇧⌘N)")
                    }
                    .id(LibraryCreation.ctf)
                    if model.creation == .ctf {
                        LibraryCreationForm(model: model, ctf: nil)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    ForEach(folders) { folder in
                        folderCard(folder)
                            .id(LibraryCreation.challenge(folder.folder))
                    }
                }
                .padding(inset)
            }
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                max(0, geometry.contentOffset.y + geometry.contentInsets.top)
            } action: { _, offset in
                if model.activeChallengeFolder == nil { model.scrollOffset = offset }
            }
            .overlay {
                if noResults {
                    VStack(spacing: 12) {
                        Image(systemName: "magnifyingglass")
                            .font(.largeTitle).foregroundStyle(theme.accent)
                        Text("No results for “\(query)”").font(.title2.weight(.semibold))
                            .lineLimit(2).truncationMode(.middle)
                        Text("Try another challenge, CTF or category.")
                            .foregroundStyle(Color(rgb: theme.palette.secondary))
                        Button("Clear search") { query = "" }
                            .buttonStyle(.borderless).padding(.top, 4)
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
                    .padding(.horizontal, inset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if model.scan.ctfs.isEmpty && model.creation == nil {
                    ContentUnavailableView(
                        "No CTFs yet", systemImage: "folder",
                        description: Text("Create a CTF to start in \(model.rootFolder.path)."))
                }
            }
            .onChange(of: model.creation, initial: true) {
                guard let target = model.creation else { return }
                query = ""
                rowFocus = nil
                model.selectedChallengeFolder = nil
                if case .challenge(let url) = target { collapsed.remove(url) }
                DispatchQueue.main.async { proxy.scrollTo(target, anchor: .top) }
            }
            .onChange(of: rowFocus) {
                if let rowFocus {
                    model.selectedChallengeFolder = rowFocus
                    proxy.scrollTo(rowFocus)
                }
            }
        }
        .searchable(text: $query, prompt: "Search challenges, CTFs or categories")
        .onChange(of: query) {
            guard model.activeChallengeFolder == nil else { return }
            model.searchText = query
            collapsed.removeAll()
            model.selectedChallengeFolder = nil
            if !query.isEmpty { model.creation = nil }
        }
        .onChange(of: model.rootFolder) {
            query = ""
            collapsed.removeAll()
        }
        .onSubmit(of: .search) {
            if !query.isEmpty, let first = visibleRows.first { model.openChallenge(first) }
        }
    }

    private var recents: some View {
        let items = model.recentChallenges
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                ForEach(items) { item in
                    recentCard(item, compact: false).frame(minWidth: cardWidth)
                }
                ForEach(items.count..<3, id: \.self) { _ in
                    Color.clear.frame(minWidth: cardWidth, maxWidth: .infinity).frame(height: 1)
                }
            }
            VStack(spacing: 8) {
                ForEach(items) { item in recentCard(item, compact: true) }
            }
        }
    }

    private func recentCard(_ challenge: LibraryChallenge, compact: Bool) -> some View {
        let ctf = model.scan.ctfs.first {
            $0.folder == challenge.folder.deletingLastPathComponent()
        }
        return Button {
            model.openChallenge(challenge)
        } label: {
            RecentChallengeCard(
                challenge: challenge, ctf: ctf?.metadata.name ?? "",
                date: model.lastOpened(challenge), compact: compact)
        }
        .buttonStyle(.plain)
        .help(challenge.metadata.name)
        .contextMenu { ChallengeMenu(challenge: challenge, model: model) }
    }

    private func folderCard(_ ctf: LibraryCTF) -> some View {
        let expanded = !collapsed.contains(ctf.folder)
        let editing = model.creation == .challenge(ctf.folder)
        let shape = RoundedRectangle(cornerRadius: 12)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button {
                    if expanded {
                        collapsed.insert(ctf.folder)
                        if editing { model.creation = nil }
                        if model.selectedChallengeFolder?.deletingLastPathComponent() == ctf.folder
                        {
                            model.selectedChallengeFolder = nil
                        }
                    } else {
                        collapsed.remove(ctf.folder)
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.footnote).frame(width: 12)
                        Image(systemName: expanded ? "folder.fill" : "folder")
                            .font(.title3).foregroundStyle(theme.accent)
                        Text(ctf.metadata.name).font(.title3.weight(.semibold)).lineLimit(2)
                        Text(ctf.challenges.count, format: .number).font(.callout)
                            .foregroundStyle(Color(rgb: theme.palette.secondary))
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                Button("New challenge", systemImage: "plus") {
                    model.creation = .challenge(ctf.folder)
                }
                .buttonStyle(.plain).foregroundStyle(theme.accent).fixedSize()
                .help("New challenge in \(ctf.metadata.name)")
            }
            .padding(.horizontal, 18).padding(.vertical, 13)
            .background(theme.surface)
            .contextMenu {
                Button("Show in Finder", systemImage: "folder") { model.showInFinder(ctf.folder) }
                Divider()
                Button("Move CTF to Trash…", systemImage: "trash", role: .destructive) {
                    model.itemToTrash = .ctf(ctf)
                }
            }
            if editing {
                Divider()
                LibraryCreationForm(model: model, ctf: ctf)
                Divider()
            }
            if expanded {
                if ctf.challenges.isEmpty && !editing {
                    Text("No challenges yet").foregroundStyle(.secondary).padding()
                }
                ForEach(ctf.sections, id: \.name) { section in
                    CategoryHeading(category: section.name)
                        .padding(.leading, inset * 2).padding(.top, 14).padding(.bottom, 4)
                    ForEach(section.items) { item in
                        challengeRow(item)
                    }
                }
                if !ctf.challenges.isEmpty { Color.clear.frame(height: 10) }
            }
        }
        .background(theme.base)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color(rgb: theme.palette.edge)).allowsHitTesting(false))
    }

    private func challengeRow(_ item: LibraryChallenge) -> some View {
        ChallengeLine(challenge: item, date: model.lastOpened(item))
            .padding(.leading, inset * 3).padding(.trailing, inset)
            .padding(.vertical, 8)
            .background(
                model.selectedChallengeFolder == item.folder ? theme.accent.opacity(0.16) : .clear
            )
            .contentShape(Rectangle())
            .focusable()
            .focusEffectDisabled()
            .focused($rowFocus, equals: item.folder)
            .overlay {
                if rowFocus == item.folder {
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(theme.accent.opacity(0.75), lineWidth: 1)
                        .padding(.horizontal, 2)
                        .allowsHitTesting(false)
                }
            }
            .onTapGesture(count: 2) { model.openChallenge(item) }
            .onTapGesture {
                model.selectedChallengeFolder = item.folder
                rowFocus = item.folder
            }
            .onKeyPress(.return) {
                model.openChallenge(item)
                return .handled
            }
            .onKeyPress(keys: [.upArrow, .downArrow]) { key in
                let rows = visibleRows
                if let index = rows.firstIndex(of: item) {
                    let next = index + (key.key == .upArrow ? -1 : 1)
                    if rows.indices.contains(next) { rowFocus = rows[next].folder }
                }
                return .handled
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.openChallenge(item) }
            .contextMenu { ChallengeMenu(challenge: item, model: model) }
            .id(item.folder)
    }

    private var visibleRows: [LibraryChallenge] {
        model.filteredCTFs(query).filter { !collapsed.contains($0.folder) }
            .flatMap(\.sections).flatMap(\.items)
    }
}

extension LibraryCTF {
    var sections: [(name: String, items: [LibraryChallenge])] {
        Dictionary(grouping: challenges) { $0.metadata.category.lowercased() }
            .sorted { $0.key < $1.key }
            .map { (name: $0.key, items: $0.value) }
    }
}
