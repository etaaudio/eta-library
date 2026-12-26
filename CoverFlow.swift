// The library as a row of covers to flick through, by colour, by tempo, by both, by genre or by format. SPDX-License-Identifier: MIT
import SwiftUI

struct LibraryView: View {
    @ObservedObject var library: MusicLibrary
    /// Play these songs, starting with this one.
    let play: ([URL], Int) -> Void
    /// What to do with files and folders dropped here; without it, the folders join the library.
    var drop: (([URL]) -> Void)?
    /// Told of a folder that was removed from the library, such as to take its songs off a playlist.
    var removed: ((String) -> Void)?
    /// False for a player with a SearchBubble in its bar: with LibraryFolders and OrderSlider there too, the covers have the whole height, and what is searched for floats over them.
    var field = true

    @AppStorage("libraryOrder") private var order = Order.tempo
    @State private var found: [Album] = []   // the whole row: what the search finds, in order
    @State private var shown: [Album] = []   // of these the selected ones, or all
    @State private var at = 0.0            // where the row is: 2.5 is between the third and the fourth cover
    @State private var from: Double?       // where a drag began
    @State private var picks = Set<LibrarySong.ID>()
    @State private var settle: Task<Void, Never>?
    @State private var wheel: Any?
    @State private var over = false
    @FocusState private var keys: Bool     // the covers have the arrow keys
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still

    private var query: String { library.query }
    private var middle: Int { min(max(Int(at.rounded()), 0), max(shown.count - 1, 0)) }
    private var album: Album? { shown.indices.contains(middle) ? shown[middle] : nil }
    private var opened: Album? { library.opened.flatMap { id in album?.id == id ? album : library.albums.first { $0.id == id } } }   // shown by itself, with its songs; it stays while you search for others
    private var place: Int { found.firstIndex { $0.id == album?.id } ?? 0 }   // the middle one's in the whole row

    var body: some View {
        VStack(spacing: 0) {
            if field { top }
            if let opened { page(opened).id(opened.cover).transition(.opacity) } else if let album {
                GeometryReader { g in row(side: min(g.size.height / 1.3, g.size.width * 0.4)).frame(width: g.size.width, height: g.size.height) }
                    .frame(minHeight: 150)
                about(album).frame(maxWidth: .infinity).overlay(alignment: .bottomLeading) { if !library.chosen.isEmpty { selection } }
                Shelves(albums: found, order: order, chosen: library.chosen, shelf: order.shelfID(album), middle: place) { i in
                    let id = library.nearest(i, in: found)
                    if let i = shown.firstIndex(where: { $0.id == id }) { go(Double(i), animated: false) }
                } follow: { x in
                    if library.chosen.isEmpty { go(x, animated: false); return }   // between two covers too
                    let id = library.nearest(Int(x.rounded()), in: found)
                    if let i = shown.firstIndex(where: { $0.id == id }) { go(Double(i), animated: false) }
                } drag: { library.drag($0, of: found, middle: place) }
                    .frame(height: 34).padding(.horizontal, 28).padding(.top, 14)
                songs(album).padding(.horizontal, 14).padding(.top, 8).frame(minHeight: 70, idealHeight: 170, maxHeight: 190)
            } else { empty.frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .overlay(alignment: .topLeading) { if !field, opened == nil, !query.isEmpty || library.doing != nil { top.fixedSize().background(.regularMaterial, in: Capsule()).padding(.leading, 28).padding(.top, 4) } }
        .background { floor.ignoresSafeArea().animation(still ? nil : .easeInOut(duration: 0.6), value: album?.id) }
        .onAppear { sort(); wheel = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { scrolled($0) ? nil : $0 } }
        .onDisappear { if let wheel { NSEvent.removeMonitor(wheel) }; wheel = nil }
        .onChange(of: library.albums) { sort() }
        .onChange(of: order) { sort() }
        .onChange(of: library.query) { sort() }
        .onChange(of: library.asked) { sort() }
        .onChange(of: library.chosen) { sort() }
        .onChange(of: album?.id) { picks = []; near() }
        .dropDestination(for: URL.self) { urls, _ in
            let dirs = urls.filter(\.hasDirectoryPath)
            if let id = library.album(of: urls) { if !dirs.isEmpty { library.add(dirs) }; library.show(id); return true }   // here already: opens
            if let drop { drop(urls); return true }
            library.add(dirs); return !dirs.isEmpty
        }
    }

    /// The middle cover's colour, deep in dark mode and pale in light mode, as in ETA Player.
    private var floor: Color {
        let hue = album?.look?.hue, dark = scheme == .dark
        return Color(hue: hue ?? 0, saturation: hue == nil ? 0 : dark ? 0.75 : 0.34, brightness: dark ? (hue == nil ? 0.16 : 0.26) : 0.92)
    }

    // MARK: Parts

    private var top: some View {
        HStack(spacing: 12) {
            if field || !query.isEmpty { HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").fontWeight(.semibold)
                if !field { Text(Search.shown(query)).lineLimit(1) } else { TextField("Search", text: $library.query, prompt: Text("Search, or bpm:118-126  color:blue  year:1970-1979")).textFieldStyle(.plain).onExitCommand { library.query = "" } }
                if !query.isEmpty {
                    Button { library.query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear Search")
                }
            }
            .padding(.horizontal, 10).frame(maxWidth: field ? 420 : 260, minHeight: 30).fixedSize(horizontal: !field, vertical: false).background(.primary.opacity(0.08), in: Capsule())
            .help("Words from titles, artists, albums, genres, composers and file names.\nFields: artist: title: album: genre: composer: year: bpm: color: format:\nExamples: artist:\"miles davis\"  bpm:>140  year:1959") }
            if field { OrderSlider() }
            if field { LibraryFolders(library: library, removed: removed).menuStyle(.borderlessButton).fixedSize() }
            if let d = library.doing { ProgressView().controlSize(.small); Text(d).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
            if field { Spacer(minLength: 0) }
        }.padding(.horizontal, field ? 28 : 6).padding(.vertical, field ? 12 : 3)
    }

    private func row(side: CGFloat) -> some View {
        Covers(at: at, albums: shown, side: side, floor: floor, flat: still) { i in if i == middle { open() } else { go(Double(i)) } }
            .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle()).clipped()
            .onHover { over = $0 }
            .gesture(DragGesture(minimumDistance: 4).onChanged {
                let start = from ?? at
                from = start
                go(start - $0.translation.width / (side * 0.3), animated: false)
            }.onEnded {
                go(((from ?? at) - $0.predictedEndTranslation.width / (side * 0.3)).rounded()); from = nil
            })
            .focusable().focused($keys).focusEffectDisabled()
            .onKeyPress(.leftArrow) { go((at - 1).rounded()); return .handled }
            .onKeyPress(.rightArrow) { go((at + 1).rounded()); return .handled }
            .onKeyPress(.home) { go(0); return .handled }
            .onKeyPress(.end) { go(Double(shown.count - 1)); return .handled }
            .onKeyPress(.return) { open(); return .handled }
            .accessibilityElement().accessibilityLabel("Albums").accessibilityValue(album.map { "\($0.title), \($0.artist), \(order.shelf($0)), \(middle + 1) of \(shown.count)" } ?? "")
            .accessibilityAdjustableAction { go((at + ($0 == .increment ? 1 : -1)).rounded()) }
            .accessibilityAction { open() }
    }

    /// The name leads to all of the artist's albums.
    private func artist(_ a: Album) -> some View {
        Button(a.artist) { withAnimation(still ? nil : .easeOut(duration: 0.2)) { _ = library.show(artist: a.artist) } }.buttonStyle(.plain).help("Show only this artist")
    }

    private func about(_ a: Album) -> some View {
        VStack(spacing: 2) {
            Text(a.title).font(.title2.bold())
            artist(a).font(.title3)
            facts(a).font(.callout)
        }.lineLimit(1).padding(.horizontal, 28)
    }

    /// Its colour, genre, tempo and year, and by format that too.
    private func facts(_ a: Album) -> some View {
        HStack(spacing: 6) {
            if a.look?.hue != nil { CoverGlass.drop(a.look, 11) }
            Text(line(a))
        }.foregroundStyle(.secondary).monospacedDigit()
    }

    private func line(_ a: Album) -> String {
        var all: [String?] = order == .format ? [order.shelf(a), a.format == a.section ? nil : a.format] : []
        all += [a.genre.isEmpty ? order == .genre ? "No genre" : nil : a.genre, a.bpm.map { bpm($0, a.heard) } ?? "No tempo", a.look?.name, a.songs.compactMap(\.year).min().map(String.init)]
        return all.compactMap { $0 }.joined(separator: " · ")
    }

    /// An open album, as ETA Player's playlist shows one. A click beside it goes back to the covers.
    private func page(_ a: Album) -> some View {
        songs(a, large: true)
            .overlay { Beside(click: close).ignoresSafeArea(edges: .bottom) }
            .background { Button("Close") { close() }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
    }

    private func header(_ a: Album) -> some View {
        HStack(spacing: 32) {
            CoverArt(album: a, side: 230, sharp: true).shadow(color: .black.opacity(0.35), radius: 14, y: 8).onTapGesture {}
            VStack(alignment: .leading, spacing: 4) {
                Group {
                    Text(a.title).font(.system(size: 28, weight: .bold)).lineLimit(3)
                    artist(a).font(.system(size: 24)).lineLimit(1)
                    facts(a).font(.callout.weight(.semibold)).lineLimit(1)
                }.onTapGesture {}
                Button { play(a.songs.map(\.url), 0) } label: {
                    Label("Play", systemImage: "play.fill").font(.title3.weight(.semibold))
                        .foregroundStyle(scheme == .dark ? .black : .white).frame(width: 130, height: 36).background(.primary, in: Capsule())
                }.buttonStyle(.plain).padding(.top, 24)
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 28).padding(.vertical, 16).contentShape(Rectangle()).onTapGesture { close() }
    }

    private var selection: some View {
        HStack(spacing: 6) {
            Text("\(shown.count.formatted()) of \(found.count.formatted()) albums").monospacedDigit()
            Button { library.picked = album?.id; library.chosen = [] } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).accessibilityLabel("Clear Selection")
        }.font(.callout).foregroundStyle(.secondary).padding(.leading, 28)
    }

    private func bpm(_ b: Double, _ heard: Bool) -> String { "\(heard ? "≈ " : "")\(Int(b.rounded())) BPM" }

    private func songs(_ a: Album, large: Bool = false) -> some View {
        let fit = Set(Search(query).matches(in: [a]).first?.songs.map(\.id) ?? [])
        return List(selection: $picks) {
            if large { header(a).listRowSeparator(.hidden).selectionDisabled().listRowInsets(EdgeInsets()) }
            ForEach(Array(a.songs.enumerated()), id: \.element.id) { i, s in
                HStack(spacing: 14) {
                    Text("\(s.track ?? i + 1)").foregroundStyle(.secondary).frame(width: 26, alignment: .trailing)
                    Text(s.title).frame(maxWidth: .infinity, alignment: .leading)
                    if s.artist != a.artist { Text(s.artist).foregroundStyle(.secondary).frame(maxWidth: 220, alignment: .leading) }
                    Text(s.bpm.map { bpm($0, s.heard) } ?? "").foregroundStyle(.secondary).frame(width: 80, alignment: .trailing)
                    Text(s.seconds > 0 ? Duration.seconds(s.seconds).formatted(.time(pattern: .minuteSecond)) : "").foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
                }.lineLimit(1).monospacedDigit().opacity(fit.isEmpty || fit.contains(s.id) ? 1 : 0.4).frame(minHeight: large ? 42 : nil).listRowInsets(large ? EdgeInsets(top: 0, leading: 28, bottom: 0, trailing: 28) : nil)
            }
            if large {
                Text("\(a.songs.count) song\(a.songs.count == 1 ? "" : "s"), \(Int(a.songs.map(\.seconds).reduce(0, +) / 60)) minutes").onTapGesture {}
                    .foregroundStyle(.secondary).padding(.horizontal, 28).padding(.vertical, 16).frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle()).onTapGesture { close() }.listRowSeparator(.hidden).selectionDisabled().listRowInsets(EdgeInsets())
            }
        }
        .listStyle(.inset).scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: LibrarySong.ID.self) { ids in if !ids.isEmpty { Button("Play") { playSong(a, ids) } } } primaryAction: { playSong(a, $0) }
    }

    @ViewBuilder private var empty: some View {
        if library.folders.isEmpty {
            ContentUnavailableView { Label("No music yet", systemImage: "square.stack") } description: { Text("Add the folder your music is in, on this Mac or on a NAS.") } actions: { Button("Add Folder…") { LibraryFolders(library: library).choose() } }
        } else if !query.isEmpty { ContentUnavailableView.search(text: query) } else if library.doing == nil {
            ContentUnavailableView("No music found", systemImage: "square.stack", description: Text("The library reads FLAC, ALAC, WAV, AIFF, CAF, DSF and DFF files."))
        }
    }

    // MARK: Moves

    private func go(_ to: Double, animated: Bool = true) {
        let to = min(max(to, 0), Double(max(shown.count - 1, 0)))
        withAnimation(animated && !still ? .spring(duration: 0.45, bounce: 0.1) : nil) { at = to }
        library.picked = album?.id
    }

    /// The second click of a double-click: the first one was for the other view.
    private var again: Bool { NSApp.currentEvent.map { [.leftMouseDown, .leftMouseUp].contains($0.type) && $0.clickCount > 1 } ?? false }

    private func open() {
        guard let album, !again else { return }
        settle?.cancel(); go(at.rounded()); over = false
        withAnimation(still ? nil : .easeOut(duration: 0.2)) { library.opened = album.id }
    }

    private func close() {
        if again { return }
        withAnimation(still ? nil : .easeOut(duration: 0.2)) { library.opened = nil }
        Task { keys = true }
    }

    private func sort() {
        found = Search(query).albums(in: library.albums, words: library.words, by: order)
        shown = library.narrow(found)
        at = Double(shown.firstIndex { $0.id == library.picked } ?? 0)   // not found in this search: the first, and back to it afterwards
        if library.opened != nil, opened == nil { library.opened = nil }
        near()
    }

    /// Tells the library what is on screen, from the middle out.
    private func near() { library.near = (max(middle - 9, 0)..<max(min(middle + 10, shown.count), max(middle - 9, 0))).sorted { abs($0 - middle) < abs($1 - middle) }.map { shown[$0].id } }

    /// Over the covers, two fingers or a wheel move the row; it comes to rest on a cover.
    private func scrolled(_ e: NSEvent) -> Bool {
        guard over, opened == nil, !shown.isEmpty else { return false }
        let d = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.scrollingDeltaY
        go(e.hasPreciseScrollingDeltas ? at - d / 70 : (at - (d == 0 ? 0 : d > 0 ? 1 : -1)).rounded(), animated: !e.hasPreciseScrollingDeltas)
        settle?.cancel()
        settle = Task { try? await Task.sleep(for: .seconds(0.12)); if !Task.isCancelled { go(at.rounded()) } }
        return true
    }

    private func playAlbum() { if let a = album { play(a.songs.map(\.url), 0) } }
    private func playSong(_ a: Album, _ ids: Set<LibrarySong.ID>) { if let i = a.songs.firstIndex(where: { ids.contains($0.id) }) { play(a.songs.map(\.url), i) } }

}

/// The library's folders, to add, read again and remove: for the bar of a player with a SearchBubble, too.
struct LibraryFolders: View {
    @ObservedObject var library: MusicLibrary
    var removed: ((String) -> Void)?

    var body: some View {
        Menu {
            Button("Add Folder…") { choose() }
            Button("Look for Changed Files") { library.scan(everyFile: true) }.disabled(library.folders.isEmpty)
            Button("Read Everything Again") { library.scan(again: true) }.disabled(library.folders.isEmpty)
            if !library.folders.isEmpty { Section("Remove from Library") { ForEach(library.folders, id: \.self) { f in Button(f) { library.remove(f); removed?(f) } } } }
        } label: { Label("Folders", systemImage: "folder") }.labelStyle(.iconOnly)   // no warning when a NAS is off: its albums still show
            .help(library.missing.isEmpty ? "Music folders" : "Can't be read completely now: \(library.missing.joined(separator: ", ")). What was found there before still shows.")
    }

    func choose() {
        let o = NSOpenPanel()
        o.canChooseFiles = false; o.canChooseDirectories = true; o.allowsMultipleSelection = true; o.prompt = "Add"
        if o.runModal() == .OK { library.add(o.urls) }
    }
}

private extension Order { var half: Bool { self == .colour || self == .tempo } }   // of the order by both

/// The library's orders on a glass slider, for the bar of a player, too: click one, or drag the glass. A double-click on Tempo or Color sorts by both, with the glass over the two.
struct OrderSlider: View {
    @AppStorage("libraryOrder") private var order = Order.tempo
    @GestureState private var moved: CGFloat?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityReduceTransparency) private var plain
    private let all: [Order] = [.colour, .tempo, .genre, .format], w: CGFloat = 68, h: CGFloat = 28

    var body: some View {
        let start = CGFloat(all.firstIndex(of: order) ?? 0) * w, place = { (by: CGFloat) in min(max(start + by, 0), CGFloat(all.count - 1) * w) }
        ZStack(alignment: .leading) {
            glass.frame(width: order == .both && moved == nil ? 2 * w : w, height: h).scaleEffect(moved == nil ? 1 : 1.06).offset(x: place(moved ?? 0))
            HStack(spacing: 0) {
                ForEach(all) { o in
                    Button { order = o.half && twice ? .both : o } label: { Text(o.rawValue).fontWeight(on(o) ? .semibold : .regular).frame(width: w, height: h).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityAddTraits(on(o) ? .isSelected : [])
                }
            }
        }
        .contentShape(Rectangle())
        .highPriorityGesture(DragGesture(minimumDistance: 3).updating($moved) { v, m, _ in m = v.translation.width }
            .onEnded { v in order = all[Int((place(v.translation.width) / w).rounded())] })
        .animation(still ? nil : .spring(duration: 0.35, bounce: 0.25), value: order).animation(still ? nil : .spring(duration: 0.3), value: moved == nil)
        .padding(3).background(.primary.opacity(0.09), in: Capsule()).fixedSize()
        .accessibilityElement(children: .contain).accessibilityLabel("Sort by").accessibilityAction(named: "Tempo and Color") { order = .both }
    }

    private func on(_ o: Order) -> Bool { o == order || order == .both && o.half }
    private var twice: Bool { NSApp.currentEvent.map { [.leftMouseDown, .leftMouseUp].contains($0.type) && $0.clickCount == 2 } ?? false }

    private var glass: some View {
        Group {
            if #available(macOS 26, *), !plain { Color.white.opacity(scheme == .dark ? 0.1 : 0.35).clipShape(Capsule()).glassEffect(.clear.interactive(), in: Capsule()) } else { Capsule().fill(scheme == .dark ? Color(white: 0.4) : .white) }
        }
        .overlay { Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.7), .white.opacity(0.1)], startPoint: .top, endPoint: .bottom), lineWidth: 1) }
        .shadow(color: .black.opacity(0.22), radius: 5, y: 2).allowsHitTesting(false)
    }
}

/// Takes the clicks beside and below an open album's songs, which the list would keep to itself.
struct Beside: NSViewRepresentable {
    let click: () -> Void
    func makeNSView(context: Context) -> Spot { Spot() }
    func updateNSView(_ v: Spot, context: Context) { v.click = click }

    final class Spot: NSView {
        var click: () -> Void = {}
        override func mouseDown(with e: NSEvent) { click() }

        override func hitTest(_ p: NSPoint) -> NSView? {
            guard let e = NSApp.currentEvent, e.type == .leftMouseDown, super.hitTest(p) != nil, let list = sequence(first: self, next: \.superview).lazy.compactMap(Self.list).first else { return nil }
            let q = list.convert(e.locationInWindow, from: nil), row = list.row(at: q)
            if row < 0 { return self }
            guard row == 0 || row == list.numberOfRows - 1, let cell = list.view(atColumn: 0, row: row, makeIfNecessary: false) else { return nil }   // a song
            return cell.bounds.contains(cell.convert(q, from: list)) ? nil : self   // the album and the last line see to their own
        }
        private static func list(in v: NSView) -> NSTableView? { v as? NSTableView ?? v.subviews.lazy.compactMap(list).first }
    }
}

/// The covers: the middle one faces you, the others lean against each other at its sides. Only those in view exist.
struct Covers: View, Animatable {
    var at: Double
    let albums: [Album], side: CGFloat, floor: Color, flat: Bool, tap: (Int) -> Void
    var animatableData: Double { get { at } set { at = newValue } }

    var body: some View {
        let end = max(0, min(albums.count, Int(at) + 11)), near = min(max(0, Int(at) - 9), end)..<end   // still gliding, it can be past the end of a row that just got shorter
        ZStack {
            ForEach(near.map { (i: $0, a: albums[$0]) }, id: \.a.cover) { i, a in   // a changed cover starts anew
                let d = Double(i) - at, c = min(max(d, -1), 1)
                VStack(spacing: 2) {
                    CoverArt(album: a, side: side, sharp: abs(d) < 2.5)
                    CoverArt(album: a, side: side, sharp: false).scaleEffect(y: -1).opacity(0.28)   // the shiny floor
                        .frame(height: side * 0.22, alignment: .top).clipped()
                        .overlay { LinearGradient(colors: [floor.opacity(0.2), floor], startPoint: .top, endPoint: .bottom) }.background(floor)
                }
                .overlay { Color.black.opacity(0.35 * abs(c)).padding(.bottom, side * 0.22 + 2) }   // the light is on the middle one
                .contentShape(Rectangle()).onTapGesture { tap(i) }
                .rotation3DEffect(.degrees(flat ? 0 : -c * 62), axis: (0, 1, 0), perspective: 0.45)
                .scaleEffect(1 - 0.16 * abs(c))
                .offset(x: side * (c * 0.68 + (d - c) * 0.24))
                .zIndex(-abs(d))
            }
        }
    }
}

struct CoverArt: View {
    let album: Album, side: CGFloat, sharp: Bool
    @State private var image: NSImage?
    @State private var large: NSImage?
    private static let kept: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 60; return c }()

    var body: some View {
        ZStack {
            if let i = large ?? image { Image(nsImage: i).resizable().scaledToFill() } else {
                Rectangle().fill(Color(white: 0.24))
                if side < 80 { Image(systemName: "music.note").foregroundStyle(.white.opacity(0.7)) } else { VStack(spacing: 6) { Text(album.title).font(.system(size: side * 0.08, weight: .semibold)); Text(album.artist).font(.system(size: side * 0.055)).opacity(0.7) }
                    .multilineTextAlignment(.center).foregroundStyle(.white).padding(side * 0.08) }
            }
        }
        .frame(width: side, height: side).clipped()
        .task(id: album.cover) { image = await Cover.of(album.cover) }
        .task(id: sharp) {
            guard sharp, large == nil else { return }
            let k = album.cover.absoluteString as NSString
            if let i = Self.kept.object(forKey: k) { large = i; return }
            guard (try? await Task.sleep(for: .seconds(0.1))) != nil, let i = await Cover.large(album.songs[0].url) else { return }   // not for covers that rush by
            Self.kept.setObject(i, forKey: k); large = i
        }
    }
}

/// The covers' colours as glass: Apple's system colours, as they are in dark or in light mode, blended round the wheel.
struct CoverGlass {
    private let wheel: [(at: Double, rgb: SIMD3<Double>)]   // where Look.name has them

    init(_ e: EnvironmentValues) {
        let all: [(Double, Color)] = [(0, .red), (30, .orange), (55, .yellow), (120, .green), (160, .mint), (180, .teal), (195, .cyan), (215, .blue), (245, .indigo), (275, .purple), (325, .pink), (360, .red)]
        wheel = all.map { d, c in let r = c.resolve(in: e); return (d / 360, SIMD3(Double(r.red), Double(r.green), Double(r.blue))) }
    }

    func ink(_ look: Look?) -> Color {
        guard let hue = look?.hue else { return Color(white: 0.08 + 0.92 * (look?.light ?? 0.5)) }
        let i = max(wheel.firstIndex { $0.at >= hue } ?? wheel.count - 1, 1), a = wheel[i - 1], b = wheel[i], v = a.rgb + (b.rgb - a.rgb) * min(max((hue - a.at) / (b.at - a.at), 0), 1)
        return Color(red: v.x, green: v.y, blue: v.z)
    }

    /// A drop of it: light from the top left, a glow inside the bottom, and its own light below.
    static func drop(_ look: Look?, _ d: CGFloat) -> some View {
        Canvas { c, size in
            let r = CGRect(x: 4, y: 4, width: d, height: d), shape = Path(ellipseIn: r), ink = CoverGlass(c.environment).ink(look)
            c.drawLayer { l in l.addFilter(.blur(radius: 1.5)); l.fill(Path(ellipseIn: r.offsetBy(dx: 0, dy: 1.5)), with: .color(ink.opacity(0.55))) }
            c.fill(shape, with: .color(ink.opacity(0.92)))
            c.fill(shape, with: .linearGradient(Gradient(colors: [.white.opacity(0.3), .clear, .white.opacity(0.35)]), startPoint: r.origin, endPoint: CGPoint(x: r.midX, y: r.maxY)))
            c.stroke(Path(ellipseIn: r.insetBy(dx: 0.4, dy: 0.4)), with: .linearGradient(Gradient(colors: [.white.opacity(0.9), .white.opacity(0.1)]), startPoint: r.origin, endPoint: CGPoint(x: r.maxX, y: r.maxY)), lineWidth: 0.8)
        }.frame(width: d + 8, height: d + 8).padding(-4)
    }
}

/// The whole library as one slab of coloured glass: dense where there are many albums, clear where there are few. The bubble is where you are: drag it, and the covers follow. Click to go there; drag elsewhere to show only a stretch, and the bubble covers that; drag beside it again for all.
/// Lit: what is dragged over or chosen, else the genre or format you are in.
struct Shelves: View {
    let albums: [Album], order: Order, chosen: Set<Album.ID>, shelf: String?, middle: Int, go: (Int) -> Void, follow: (Double) -> Void, drag: (ClosedRange<Int>) -> Void
    @GestureState private var marked: ClosedRange<Int>?   // while dragging beside the bubble
    @GestureState private var held: CGFloat?   // while dragging the bubble: it stays under the pointer
    @State private var grip: (from: CGPoint, bubble: Bool)?   // what this drag took hold of
    @Environment(\.accessibilityReduceMotion) private var still
    private let end: CGFloat = 12   // the bubble stays inside

    var body: some View {
        let strip = Strip(albums, order)
        GeometryReader { g in
            let room = max(g.size.width - 2 * end, 1), here = end + (strip.at.indices.contains(middle) ? strip.at[middle] : 0) * room
            let at = { (x: CGFloat) in Double((x - end) / room) }, picked = picked
            let from = picked.map { min(end + strip.at[$0.lowerBound] * room, here) } ?? here, to = picked.map { max(end + strip.at[$0.upperBound] * room, here) } ?? here   // the bubble's middle, or its two ends
            // By genre or format the bubble is as long as the one it is in. In the hand it reaches into the next one before the dot is there, whichever way it goes, and then draws its other end after it.
            let ends = { (x: CGFloat, loose: Bool) -> (CGFloat, CGFloat)? in
                let n = CGFloat(strip.shelves.count), wide = room / max(n, 1), i = min(max(((x - end) / wide).rounded(.down), 0), n - 1), part = (x - end) / wide - i, reach = 0.35
                if n < 2 || wide < 44 { return nil }
                let a = i > 0 && loose ? i - max(1 - part / reach, 0) : i, b = i < n - 1 && loose ? i + 1 + max(1 - (1 - part) / reach, 0) : i + 1
                return (end + a * wide + 14 - end * max(1 - a, 0), end + b * wide - 14 + end * max(b - n + 1, 0))
            }
            let bubble = { (v: DragGesture.Value) in
                let (a, b) = chosen.isEmpty ? ends(here, false) ?? (here, here) : (from, to)
                return grip.flatMap { $0.from == v.startLocation ? $0.bubble : nil } ?? (a - 16...b + 16 ~= v.startLocation.x)
            }
            let moved = { (v: DragGesture.Value) in abs(v.translation.width) >= (bubble(v) ? 1 : 4) }
            Canvas { c, size in slab(c, CGRect(x: 0, y: 5, width: size.width, height: 22), strip) }
                .overlay(alignment: .topLeading) {
                    let drop = held.map { min(max($0, chosen.isEmpty ? end : from), chosen.isEmpty ? end + room : to) } ?? here, (a, b) = picked != nil ? (from, to) : ends(drop, held != nil) ?? (drop, drop)
                    ZStack(alignment: .topLeading) {
                        knob(b - a + 28).scaleEffect(held != nil && a == b ? 1.12 : 1).position(x: (a + b) / 2, y: 16)
                        CoverGlass.drop(albums.indices.contains(middle) ? albums[middle].look : nil, 14).scaleEffect(held == nil ? 1 : 1.12).position(x: drop, y: 16)
                        if held != nil || marked != nil, shelf != nil, albums.indices.contains(middle) {   // the name of the section you are over
                            Text(order.shelf(albums[middle])).font(.callout.weight(.semibold)).fixedSize().padding(.horizontal, 10).padding(.vertical, 3).background(.regularMaterial, in: Capsule()).position(x: min(max(drop, 50), g.size.width - 50), y: 46)
                        }
                    }
                    .animation(still || held != nil || marked != nil ? nil : .spring(duration: 0.3, bounce: 0.2), value: [here, a, b]).animation(still ? nil : .spring(duration: 0.2), value: held == nil)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).updating($marked) { v, m, _ in
                    m = chosen.isEmpty && !bubble(v) && moved(v) ? strip.stretch(at(v.startLocation.x), at(v.location.x)) : nil
                }.updating($held) { v, x, _ in x = bubble(v) && moved(v) ? v.location.x : nil }.onChanged { v in
                    if grip?.from != v.startLocation { grip = (v.startLocation, bubble(v)) }
                    if moved(v) { follow(strip.place(at(v.location.x))) }
                }.onEnded { v in
                    let x = at(v.location.x), on = bubble(v); grip = nil
                    if !moved(v) { if abs(v.location.x - here) > 16 { go(strip.album(x)) } } else if on { go(strip.album(x)) } else { follow(strip.place(x)); drag(strip.stretch(at(v.startLocation.x), x)) }
                })
        }.accessibilityHidden(true)   // the covers go to every album too
    }

    /// What is dragged over or chosen, from the first to the last.
    private var picked: ClosedRange<Int>? {
        if let marked { return marked }
        guard !chosen.isEmpty, let a = albums.firstIndex(where: { chosen.contains($0.id) }), let b = albums.lastIndex(where: { chosen.contains($0.id) }) else { return nil }
        return a...b
    }

    /// Clear glass, the clearer the wider: the colours under it are what is chosen.
    private func knob(_ width: CGFloat) -> some View {
        let tint = width > 40 ? 0.04 : 0.18
        return Color.clear.frame(width: width, height: 28)
            .background {
                if #available(macOS 26, *) { Color.white.opacity(tint).clipShape(Capsule()).glassEffect(.clear, in: Capsule()) } else if width > 40 { Capsule().fill(.white.opacity(0.12)) } else { Capsule().fill(.regularMaterial) }
            }
            .overlay { Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.95), .white.opacity(0.45)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.5) }
            .shadow(color: .black.opacity(0.3), radius: 3, y: 1.5)
    }

    private func slab(_ c: GraphicsContext, _ r: CGRect, _ strip: Strip) {
        let n = 160, crowd = strip.crowd(n), glass = CoverGlass(c.environment), shape = Path(roundedRect: r, cornerRadius: 8, style: .continuous)
        var lit = picked.map { strip.at[$0.lowerBound] - 0.5 / Double(n)...strip.at[$0.upperBound] + 0.5 / Double(n) }
        let many = Double(strip.shelves.count)
        if lit == nil, let i = strip.shelves.firstIndex(where: { $0.contains(middle) }) { lit = Double(i) / many...Double(i + 1) / many }
        var one = albums.indices.contains(middle) ? albums[middle].look : nil   // by tempo, genre or format all of it has the middle cover's colour, and faintly over it the main colour of the albums around each place: a plain mix would be mud
        if let l = one, l.hue == nil { one?.light = c.environment.colorScheme == .dark ? max(l.light, 0.7) : min(l.light, 0.3) }   // a black cover would hide on a dark window
        func colours(_ most: Double, _ own: [(hue: Double, clear: Double)]? = nil) -> GraphicsContext.Shading {
            .linearGradient(Gradient(stops: (0..<n).map { i in
                let x = (Double(i) + 0.5) / Double(n)
                let look = own.map { Look(hue: $0[i].hue, light: 0) } ?? (order != .colour ? one : x < 0.88 ? Look(hue: (x / 0.86 + 23.0 / 24).truncatingRemainder(dividingBy: 1), light: 0) : Look(hue: nil, light: min(max(1 - (x - 0.9) / 0.09, 0), 1)))
                let dim = lit.map { $0.contains(x) ? 1 : own == nil ? 0.3 : 0.6 } ?? 1
                return .init(color: glass.ink(look).opacity(most * (own?[i].clear ?? 1) * pow(crowd[i], 0.5) * dim), location: x)
            }), startPoint: CGPoint(x: r.minX + end, y: 0), endPoint: CGPoint(x: r.maxX - end, y: 0))
        }
        func down(_ stops: [Gradient.Stop]) -> GraphicsContext.Shading { .linearGradient(Gradient(stops: stops), startPoint: CGPoint(x: 0, y: r.minY), endPoint: CGPoint(x: 0, y: r.maxY)) }
        c.drawLayer { l in l.addFilter(.blur(radius: 3)); l.fill(Path(roundedRect: r.insetBy(dx: 3, dy: 2).offsetBy(dx: 0, dy: 4), cornerRadius: 8), with: colours(0.6)) }   // its light on the ground
        c.fill(shape, with: .color(.white.opacity(0.08)))   // clear glass
        c.fill(shape, with: colours(0.96))
        if order != .colour, !albums.isEmpty { c.drawLayer { l in l.clip(to: shape); l.addFilter(.blur(radius: 12)); l.fill(Path(r.insetBy(dx: -24, dy: -24)), with: colours(0.6, strip.hues(albums, n))) } }
        c.fill(shape, with: down([.init(color: .white.opacity(0.3), location: 0), .init(color: .white.opacity(0.07), location: 0.45), .init(color: .clear, location: 0.6), .init(color: .white.opacity(0.2), location: 1)]))
        c.stroke(Path(roundedRect: r.insetBy(dx: 0.4, dy: 0.4), cornerRadius: 8, style: .continuous), with: down([.init(color: .white.opacity(0.8), location: 0), .init(color: .white.opacity(0.15), location: 0.6), .init(color: .white.opacity(0.35), location: 1)]), lineWidth: 0.8)
    }
}
