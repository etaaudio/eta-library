// The search as a bubble, for a player's bar: suggests filters while you type, and adds what it finds to a playlist. SPDX-License-Identifier: MIT
import SwiftUI

struct SearchBubble: View {
    @ObservedObject var library: MusicLibrary
    /// Is this song on the playlist already?
    let has: (LibrarySong) -> Bool
    let add: ([URL]) -> Void
    /// Show this album in the library.
    let open: (Album) -> Void

    @State private var found = Search.Found()
    @State private var hints: [Search.Hint] = []
    @State private var tint: Look?   // the leading colour, on the bubble's glass
    @State private var tall: CGFloat = 0
    @FocusState private var typing: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    /// How tall the results are: a lazy list only knows it for what it has shown.
    private var lines: CGFloat { let s = [found.covers, found.albums, found.songs].filter { !$0.isEmpty }; return CGFloat(s.map(\.count).reduce(0, +) * 50 + s.count * 30) }
    private var picking: Bool { hints.contains { $0.note.isEmpty } }   // a value of a filter

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            field
            if !hints.isEmpty {
                ScrollView { VStack(spacing: 0) { ForEach(hints, id: \.query) { hint($0) } }.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tall = $0 } }.frame(height: min(tall, 380))
            }
            if picking { EmptyView() } else if !found.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        section(found.colour ?? "", found.covers)
                        section("Albums", found.albums)
                        section("Songs", found.songs)
                    }
                }.frame(height: min(lines, hints.isEmpty ? 380 : 240))
            } else if library.folders.isEmpty { Text("Add your music folder in the Library first.").foregroundStyle(.secondary) } else if hints.isEmpty, !library.query.isEmpty {
                Text("Nothing found").foregroundStyle(.secondary).padding(.horizontal, 14)
            }
        }
        .buttonStyle(.plain).padding(16).frame(width: 420)
        .background { (tint?.ink ?? .clear).opacity(0.35).ignoresSafeArea().animation(still ? nil : .easeInOut(duration: 0.3), value: tint) }   // its arrow too
        .onAppear { look(); typing = true }
        .onChange(of: library.query) { look() }
        .onChange(of: library.albums) { look() }
    }

    private func look() { found = Search(library.query).found(in: library.albums, words: library.words); hints = Search.hints(library.query, library.albums, words: library.words); tint = Search.tint(library.query, hints) }

    /// The magnifying glass, the filters in boxes, and the rest to type in.
    private var field: some View {
        let (boxes, text) = Search.boxes(library.query), head = String(library.query.dropLast(text.count))
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.title2.weight(.semibold))
            ForEach(Array(boxes.enumerated()), id: \.offset) { i, b in
                Button { library.query = boxes.enumerated().filter { $0.offset != i }.map(\.element).joined() + text; typing = true } label: {
                    Text(b.trimmingCharacters(in: .whitespaces)).lineLimit(1).padding(.horizontal, 8).frame(height: 26).background(.primary.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
                }.help("Remove").accessibilityLabel("Remove \(b)")
            }
            TextField("Search", text: Binding { text } set: { library.query = head + $0 }, prompt: Text(boxes.isEmpty ? "Songs, artists, colors…" : "")).textFieldStyle(.plain).font(.title3).focused($typing)
                .onKeyPress(characters: ["\u{7f}", "\u{8}"]) { _ in if !text.isEmpty || boxes.isEmpty { return .ignored }; library.query = boxes.dropLast().joined(); return .handled }
            if !library.query.isEmpty {
                Button { library.query = ""; typing = true } label: { Image(systemName: "xmark.circle.fill") }.foregroundStyle(.secondary).accessibilityLabel("Clear Search")
            }
        }.padding(.horizontal, 14).frame(height: 40).background(.primary.opacity(0.08), in: Capsule())
    }

    /// A filter with what it does, or one of its values with the number of albums.
    private func hint(_ h: Search.Hint) -> some View {
        Button { library.query = h.query; typing = true } label: {
            HStack(spacing: 14) {
                Group {
                    if let l = h.look { Circle().fill(l.ink).overlay { Circle().strokeBorder(.primary.opacity(0.25)) }.frame(width: 16, height: 16) } else { Image(systemName: h.icon).font(.title3).foregroundStyle(.secondary) }
                }.frame(width: 26)
                VStack(alignment: .leading, spacing: 1) { Text(h.label).fontWeight(h.note.isEmpty ? .regular : .semibold); if !h.note.isEmpty { Text(h.note).font(.callout).foregroundStyle(.secondary) } }
                Spacer(minLength: 0)
                if h.count > 0 { Text(h.count == 1 ? "1 album" : "\(h.count.formatted()) albums").monospacedDigit().foregroundStyle(.secondary) }
            }.lineLimit(1).padding(.horizontal, 10).padding(.vertical, 7).contentShape(Rectangle())
        }
    }

    @ViewBuilder private func section(_ name: String, _ hits: [Search.Hit]) -> some View {
        if !hits.isEmpty { Text(name).font(.callout.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 8).padding(.bottom, 2) }
        ForEach(hits) { h in
            let n = h.songs.count, all = h.album.songs.count
            if n == 1, all > 1 { row(h.album, h.songs[0].title, [h.songs[0].artist, h.album.title], h.songs) }
            else { row(h.album, h.album.title, [h.album.artist, n < all ? "\(n) of \(all) songs" : all == 1 ? "1 song" : "\(all) songs"], h.songs) }
        }
    }

    private func row(_ a: Album, _ name: String, _ more: [String], _ songs: [LibrarySong]) -> some View {
        let there = songs.allSatisfy(has)
        return HStack(spacing: 12) {
            Button { open(a) } label: {
                HStack(spacing: 12) {
                    CoverArt(album: a, side: 40, sharp: false)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name)
                        Text(more.filter { !$0.isEmpty }.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary)
                    }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }.help("Show in the Library")
            Button { add(songs.map(\.url)) } label: { Image(systemName: there ? "checkmark" : "plus").font(.body.weight(.semibold)).frame(width: 30, height: 30).background(.primary.opacity(there ? 0 : 0.1), in: Circle()).contentShape(Circle()) }
                .disabled(there).help(there ? "On the playlist" : "Add to the playlist").accessibilityLabel(there ? "\(name) is on the playlist" : "Add \(name) to the playlist")
        }.padding(.vertical, 4)
    }
}

extension Look { var ink: Color { hue.map { Color(hue: $0, saturation: 0.7, brightness: 0.85) } ?? Color(white: light) } }
