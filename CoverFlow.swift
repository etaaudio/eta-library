// The library as a row of covers to flick through, by tempo, by colour, by both or by genre. SPDX-License-Identifier: MIT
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
    private var opened: Album? { album?.id == library.opened ? album : nil }   // shown by itself, with its songs
    private var place: Int { found.firstIndex { $0.id == album?.id } ?? 0 }   // the middle one's in the whole row

    var body: some View {
        VStack(spacing: 0) {
            if field { top }
            if let opened { page(opened).id(opened.cover).transition(.opacity) } else if let album {
                GeometryReader { g in row(side: min(g.size.height / 1.3, g.size.width * 0.4)).frame(width: g.size.width, height: g.size.height) }
                    .frame(minHeight: 150)
                about(album).frame(maxWidth: .infinity).overlay(alignment: .bottomLeading) { if !library.chosen.isEmpty { selection } }
                Shelves(albums: found, chosen: library.chosen, genre: order == .genre ? album.genreID : nil, middle: place) { i in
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
        .onChange(of: album?.id) { picks = [] }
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
                if !field { Text(query).lineLimit(1) } else { TextField("Search", text: $library.query, prompt: Text("Search, or bpm:118-126  color:blue  year:1970-1979")).textFieldStyle(.plain).onExitCommand { library.query = "" } }
                if !query.isEmpty {
                    Button { library.query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear Search")
                }
            }
            .padding(.horizontal, 10).frame(maxWidth: field ? 420 : 260, minHeight: 30).fixedSize(horizontal: !field, vertical: false).background(.primary.opacity(0.08), in: Capsule())
            .help("Words from titles, artists, albums, genres, composers and file names.\nFields: artist: title: album: genre: composer: year: bpm: color:\nExamples: artist:\"miles davis\"  bpm:>140  year:1959") }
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

    private func about(_ a: Album) -> some View {
        VStack(spacing: 2) {
            Text(a.title).font(.title2.bold())
            Text(a.artist).font(.title3)
            facts(a).font(.callout)
        }.lineLimit(1).padding(.horizontal, 28)
    }

    /// Its colour, genre, tempo and year.
    private func facts(_ a: Album) -> some View {
        HStack(spacing: 6) {
            if let hue = a.look?.hue { Canvas { c, size in c.glass(Path(ellipseIn: CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5)), Color(hue: hue, saturation: 0.75, brightness: 0.85), light: scheme == .light) }.frame(width: 11, height: 11) }
            Text([a.genre.isEmpty ? order == .genre ? "No genre" : nil : a.genre, a.bpm.map { bpm($0, a.heard) } ?? "No tempo", a.look?.name, a.songs.compactMap(\.year).min().map(String.init)].compactMap { $0 }.joined(separator: " · "))
        }.foregroundStyle(.secondary).monospacedDigit()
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
                    Text(a.artist).font(.system(size: 24)).lineLimit(1)
                    facts(a).font(.callout.weight(.semibold)).lineLimit(1)
                }.onTapGesture {}
                Button { playAlbum() } label: {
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
                }.lineLimit(1).monospacedDigit().opacity(fit.contains(s.id) ? 1 : 0.4).frame(minHeight: large ? 42 : nil).listRowInsets(large ? EdgeInsets(top: 0, leading: 28, bottom: 0, trailing: 28) : nil)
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
    }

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

/// The library's orders on a glass slider, for the bar of a player, too: click one, or drag the glass. A double-click on Tempo or Color sorts by both, with the glass over the two.
struct OrderSlider: View {
    @AppStorage("libraryOrder") private var order = Order.tempo
    @GestureState private var moved: CGFloat?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityReduceTransparency) private var plain
    private let all: [Order] = [.tempo, .colour, .genre], w: CGFloat = 68, h: CGFloat = 28

    var body: some View {
        let start = CGFloat(all.firstIndex(of: order) ?? 0) * w, place = { (by: CGFloat) in min(max(start + by, 0), CGFloat(all.count - 1) * w) }
        ZStack(alignment: .leading) {
            glass.frame(width: order == .both && moved == nil ? 2 * w : w, height: h).scaleEffect(moved == nil ? 1 : 1.06).offset(x: place(moved ?? 0))
            HStack(spacing: 0) {
                ForEach(all) { o in
                    Button { order = o != .genre && twice ? .both : o } label: { Text(o.rawValue).fontWeight(on(o) ? .semibold : .regular).frame(width: w, height: h).contentShape(Rectangle()) }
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

    private func on(_ o: Order) -> Bool { o == order || order == .both && o != .genre }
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
        let near = max(0, Int(at) - 9)..<max(0, min(albums.count, Int(at) + 11))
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

extension GraphicsContext {
    /// Coloured glass, only drawn: light from the top, a fine bright edge, and in light mode a dark one around it for white covers.
    func glass(_ shape: Path, _ ink: Color, light: Bool) {
        let b = shape.boundingRect, top = CGPoint(x: b.midX, y: b.minY), end = CGPoint(x: b.midX, y: b.maxY)
        func down(_ stops: [Gradient.Stop]) -> Shading { .linearGradient(Gradient(stops: stops), startPoint: top, endPoint: end) }
        fill(shape, with: down([.init(color: ink.opacity(0.95), location: 0), .init(color: ink.opacity(0.85), location: 1)]))
        fill(shape, with: down([.init(color: .white.opacity(0.42), location: 0), .init(color: .white.opacity(0.06), location: 0.45), .init(color: .clear, location: 0.7), .init(color: .white.opacity(0.16), location: 1)]))
        if light { stroke(shape, with: .color(.black.opacity(0.22)), lineWidth: 1.5) }
        stroke(shape, with: down([.init(color: .white.opacity(0.85), location: 0), .init(color: .white.opacity(0.25), location: 0.5), .init(color: .white.opacity(0.4), location: 1)]), lineWidth: 0.75)
    }
}

/// Every album as a line: its cover's colour, higher the faster it is. Click to go there, drag to show only a stretch, drag again for all. The covers follow the drag.
/// Lit: what is dragged over or chosen, else the genre you are in.
struct Shelves: View {
    let albums: [Album], chosen: Set<Album.ID>, genre: String?, middle: Int, go: (Int) -> Void, follow: (Double) -> Void, drag: (ClosedRange<Int>) -> Void
    @GestureState private var marked: ClosedRange<Int>?   // while dragging
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { g in
            let strip = Strip(width: g.size.width, count: albums.count), w = strip.line, left = strip.left
            Canvas { c, size in
                for (i, a) in albums.enumerated() {
                    let h = size.height * (a.bpm.map { min(max(($0 - 50) / 130, 0.15), 1) * 0.8 } ?? 0.08)
                    let x = left + w * CGFloat(i), line = CGRect(x: x, y: size.height - h - 5, width: max(w - (w > 3 ? 1.5 : 0), 0.5), height: h)
                    let ink = a.look.map { l in l.hue.map { Color(hue: $0, saturation: 0.7, brightness: 0.85) } ?? Color(white: 0.25 + 0.65 * l.light) } ?? Color.gray
                    let lit = marked?.contains(i) ?? (chosen.isEmpty ? genre.map { $0 == a.genreID } : chosen.contains(a.id))
                    var c = c; c.opacity = lit.map { $0 ? 1 : 0.2 } ?? (i == middle ? 1 : 0.85)
                    if w < 6 { c.fill(Path(line), with: .color(ink)) } else { c.glass(Path(roundedRect: line.insetBy(dx: 0.5, dy: 0.5), cornerRadius: min(4, line.width / 4, h / 2)), ink, light: scheme == .light) }   // too narrow to see it, and thousands of them
                    c.opacity = 1
                    if i == middle { c.fill(Path(ellipseIn: CGRect(x: line.midX - 2, y: size.height - 4, width: 4, height: 4)), with: .color(.primary)) }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).updating($marked) { v, m, _ in
                m = chosen.isEmpty && abs(v.translation.width) >= 4 ? strip.stretch(v.startLocation.x, v.location.x) : nil
            }.onChanged {
                if abs($0.translation.width) >= 4 { follow(strip.place($0.location.x)) }
            }.onEnded {
                if abs($0.translation.width) >= 4 { follow(strip.place($0.location.x)); drag(strip.stretch($0.startLocation.x, $0.location.x)) } else { go(strip.album($0.location.x)) }
            })
        }.accessibilityHidden(true)   // the covers go to every album too
    }
}
