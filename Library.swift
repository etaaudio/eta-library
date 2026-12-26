// The music library: finds the albums in folders, and searches and sorts them. SPDX-License-Identifier: MIT
//
// Needs Cover, CoverHue and DSDTags from ETA Player (from-eta/ has copies for this repo's own app and tests).
import AppKit
import AudioToolbox
import AVFoundation

struct LibrarySong: Codable, Hashable, Identifiable {
    var path: String, changed: Double
    var title = "", artist = "", album = "", albumArtist = "", genre = "", composer = ""
    var year: Int?, track: Int?, seconds = 0.0
    var bpm: Double?, heard = false   // heard: the tempo comes from listening (Tempo.swift), not from a tag
    var id: String { path }
    var url: URL { URL(fileURLWithPath: path) }
}

/// What a cover looks like. No hue: black, white or grey.
struct Look: Codable, Hashable {
    var hue: Double?
    var light: Double
}

struct Album: Identifiable, Hashable {
    let id: String
    var title: String, artist: String, songs: [LibrarySong], look: Look?
    var bpm: Double?, heard = false
    var text: [String] = []   // for each song, what a search looks through

    init(id: String, songs: [LibrarySong], look: Look?) {
        self.id = id; self.look = look
        self.songs = songs.sorted { ($0.folder, $0.track ?? 0, $0.path) < ($1.folder, $1.track ?? 0, $1.path) }
        let s = self.songs[0], artists = Set(songs.map(\.artist))
        title = s.album.isEmpty ? s.url.deletingLastPathComponent().lastPathComponent : s.album
        artist = !s.albumArtist.isEmpty ? s.albumArtist : artists.count == 1 ? s.artist : "Various Artists"
        // The middle song's tempo. Tags count before what was heard.
        let tagged = songs.filter { !$0.heard }.compactMap(\.bpm).sorted(), all = songs.compactMap(\.bpm).sorted()
        heard = tagged.isEmpty && !all.isEmpty
        bpm = (tagged.isEmpty ? all : tagged).middle
        text = self.songs.map { Search.plain([$0.title, $0.artist, $0.album, $0.albumArtist, $0.genre, $0.composer, $0.year.map(String.init) ?? "", $0.url.lastPathComponent].joined(separator: "\n")) }
    }

    static func gather(_ songs: some Sequence<LibrarySong>, looks: [String: Look]) -> [Album] {
        Dictionary(grouping: songs, by: \.albumID).map { Album(id: $0, songs: $1, look: looks[$0]) }
    }
}

extension Array { var middle: Element? { isEmpty ? nil : self[count / 2] } }

extension LibrarySong {
    var folder: String { (path as NSString).deletingLastPathComponent }
    /// Songs with the same album name in the same folder; "CD 1" and "Disc 2" folders count as the one they are in.
    var albumID: String {
        let last = (folder as NSString).lastPathComponent
        let disc = last.range(of: #"^(cd|dis[ck])[ _-]*\d+\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        return (disc ? (folder as NSString).deletingLastPathComponent : folder) + "\n" + album.lowercased()
    }

    static let kinds: Set<String> = ["flac", "m4a", "alac", "wav", "wave", "aif", "aiff", "aifc", "caf", "dsf", "dff"]   // what ETA Player plays

    /// The song's tags and length.
    static func read(_ url: URL, changed: Double) async -> LibrarySong {
        var s = LibrarySong(path: url.path, changed: changed)
        let named = DSDTags.fromName(url)
        if ["dsf", "dff"].contains(url.pathExtension.lowercased()) {   // ponytail: no tempo, year or length for DSD, DSDTags doesn't read them
            let t = DSDTags.read(url)
            s.title = t.title ?? ""; s.artist = t.artist ?? named.artist ?? ""; s.album = t.album ?? named.album ?? ""
        } else {
            var f: AudioFileID?
            if AudioFileOpenURL(url as CFURL, .readPermission, 0, &f) == noErr, let f {
                defer { AudioFileClose(f) }
                var n = UInt32(MemoryLayout<Double>.size), info: Unmanaged<CFDictionary>?
                AudioFileGetProperty(f, kAudioFilePropertyEstimatedDuration, &n, &s.seconds)
                n = UInt32(MemoryLayout<Unmanaged<CFDictionary>?>.size)
                if AudioFileGetProperty(f, kAudioFilePropertyInfoDictionary, &n, &info) == noErr, let i = info?.takeRetainedValue() as? [String: Any] {
                    let t = { (k: String) in (i[k] as? String ?? (i[k] as? NSNumber)?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
                    s.title = t(kAFInfoDictionary_Title); s.artist = t(kAFInfoDictionary_Artist); s.album = t(kAFInfoDictionary_Album)
                    s.genre = t(kAFInfoDictionary_Genre); s.composer = t(kAFInfoDictionary_Composer)
                    s.year = Int((t(kAFInfoDictionary_Year).isEmpty ? t(kAFInfoDictionary_RecordedDate) : t(kAFInfoDictionary_Year)).prefix(4))
                    s.track = Int(t(kAFInfoDictionary_TrackNumber).prefix { $0.isNumber })
                    s.bpm = tempo(t(kAFInfoDictionary_Tempo))
                }
            }
            for m in (try? await AVURLAsset(url: url).load(.metadata)) ?? [] {   // what AudioToolbox leaves out
                let key = (m.identifier?.rawValue ?? "").removingPercentEncoding?.lowercased() ?? "", last = key.split(separator: "/").last.map(String.init) ?? ""
                guard ["tbpm", "tmpo", "bpm", "tempo", "tpe2", "aart", "albumartist", "album artist", "tcon", "©gen", "genre", "tyer", "tdrc", "©day", "date"].contains(last) else { continue }
                var v = (try? await m.load(.stringValue)) ?? nil
                if v == nil { v = ((try? await m.load(.numberValue)) ?? nil)?.stringValue }
                guard let v, !v.isEmpty else { continue }
                switch last {
                case "tbpm", "tmpo", "bpm", "tempo": s.bpm = s.bpm ?? tempo(v)
                case "tpe2", "aart", "albumartist", "album artist": s.albumArtist = v
                case "tcon", "©gen", "genre": if s.genre.isEmpty { s.genre = v }
                default: s.year = s.year ?? Int(v.prefix(4))
                }
            }
        }
        if s.title.isEmpty { s.title = named.title ?? url.deletingPathExtension().lastPathComponent }
        return s
    }

    private static func tempo(_ s: String) -> Double? { Double(s).flatMap { (20...400).contains($0) ? $0 : nil } }   // 0 is how some programs write "unknown"
}

// MARK: - Search

/// "miles blue": albums with a song that has every word somewhere in its tags or file name.
/// Also `artist:"miles davis"`, `title:`, `album:`, `genre:`, `composer:`, `year:1959` or `1950-1960`, `bpm:120`, `118-126`, `>140`, and `color:blue`.
struct Search {
    enum Term { case word(String), field(KeyPath<LibrarySong, String>, String), artist(String), bpm(ClosedRange<Double>), year(ClosedRange<Double>), colour(String) }
    var terms: [Term] = []

    static func plain(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil) }

    init(_ s: String) {
        var words = [""], quoted = false
        for c in Self.plain(s) {
            if "\"“”".contains(c) { quoted.toggle() } else if c.isWhitespace, !quoted { words.append("") } else { words[words.count - 1].append(c) }
        }
        for w in words where !w.isEmpty {
            let p = w.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard p.count == 2 else { terms.append(.word(w)); continue }
            let v = p[1]
            switch p[0] {   // a field that isn't finished yet ("bpm:") finds everything
            case "artist": if !v.isEmpty { terms.append(.artist(v)) }
            case "title": if !v.isEmpty { terms.append(.field(\.title, v)) }
            case "album": if !v.isEmpty { terms.append(.field(\.album, v)) }
            case "genre": if !v.isEmpty { terms.append(.field(\.genre, v)) }
            case "composer": if !v.isEmpty { terms.append(.field(\.composer, v)) }
            case "bpm", "tempo": if let r = Self.range(v, near: 2) { terms.append(.bpm(r)) }   // heard tempos are a little off
            case "year": if let r = Self.range(v, near: 0) { terms.append(.year(r)) }
            case "color", "colour": if !v.isEmpty { terms.append(.colour(v == "gray" ? "grey" : v)) }
            default: terms.append(.word(w))
            }
        }
    }

    static func range(_ s: String, near: Double) -> ClosedRange<Double>? {
        if let c = s.first, "<>".contains(c) { return Double(s.dropFirst()).map { c == "<" ? -.infinity...$0.nextDown : $0.nextUp...(.infinity) } }
        let n = s.split(separator: "-", omittingEmptySubsequences: false).map { Double($0) }
        if n.count == 1, let a = n[0] { return a - near...a + near }
        if n.count == 2, let a = n[0] { let b = n[1] ?? a; return min(a, b)...max(a, b) }
        return nil
    }

    /// The songs of the album that fit.
    func songs(in a: Album) -> [LibrarySong] { terms.isEmpty ? a.songs : a.songs.indices.filter { fits(a, $0) }.map { a.songs[$0] } }

    private func fits(_ a: Album, _ i: Int) -> Bool {
        let s = a.songs[i]
        return terms.allSatisfy {
            switch $0 {
            case .word(let w): a.text[i].contains(w)
            case .field(let k, let v): Self.plain(s[keyPath: k]).contains(v)
            case .artist(let v): Self.plain(s.artist).contains(v) || Self.plain(s.albumArtist).contains(v)
            case .bpm(let r): (s.bpm ?? a.bpm).map(r.contains) ?? false
            case .year(let r): s.year.map { r.contains(Double($0)) } ?? false
            case .colour(let c): a.look.map { $0.name.lowercased().hasPrefix(c) } ?? false
            }
        }
    }
}

// MARK: - Order

extension Look {
    /// Red first, round the colour wheel; then covers without colour, light to dark.
    var place: Double { hue.map { ($0 + 1.0 / 24).truncatingRemainder(dividingBy: 1) } ?? 2 - light }
    var name: String {
        guard let hue else { return light > 0.7 ? "White" : light < 0.25 ? "Black" : "Grey" }
        return ["Red", "Orange", "Yellow", "Green", "Green", "Green", "Cyan", "Blue", "Blue", "Purple", "Pink", "Pink"][Int((hue + 1.0 / 24) * 12) % 12]
    }

    static func of(_ i: CGImage) -> Look {
        let n = 24
        var px = [UInt8](repeating: 0, count: n * n * 4)
        px.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(i, in: CGRect(x: 0, y: 0, width: n, height: n))
        }
        var light = 0.0, coloured = 0
        for k in stride(from: 0, to: px.count, by: 4) {
            light += (0.3 * Double(px[k]) + 0.59 * Double(px[k + 1]) + 0.11 * Double(px[k + 2])) / 255
            if px[k...(k + 2)].max()! - px[k...(k + 2)].min()! > 30 { coloured += 1 }
        }
        // A white cover with a little gold text stands with the white ones; ETA Player's window would turn gold.
        return Look(hue: coloured * 6 < n * n ? nil : CoverHue.strongest(px), light: light / Double(n * n))
    }
}

enum Order: String, CaseIterable, Identifiable {
    case tempo = "Tempo", colour = "Color", both = "Tempo + Color"
    var id: Self { self }

    /// The shelf an album stands on.
    func shelf(_ a: Album) -> String {
        let t = a.bpm.map { "\(Int($0 / 10) * 10)–\(Int($0 / 10) * 10 + 9) BPM" } ?? "No tempo", c = a.look?.name ?? "No cover"
        return self == .tempo ? t : self == .colour ? c : "\(t) · \(c)"
    }

    /// Both: shelves of 10 BPM, each by colour. What isn't known comes last.
    func sort(_ albums: [Album]) -> [Album] {
        func key(_ a: Album) -> (Double, Double, String, String, String) {
            let t = a.bpm ?? .infinity, c = a.look?.place ?? .infinity
            let k = self == .tempo ? (t, c) : self == .colour ? (c, t) : ((t / 10).rounded(.down), c)
            return (k.0, k.1, a.artist, a.title, a.id)
        }
        return albums.map { (key($0), $0) }.sorted { $0.0 < $1.0 }.map(\.1)
    }
}

// MARK: - The library

@MainActor final class MusicLibrary: ObservableObject {
    @Published private(set) var albums: [Album] = []
    @Published private(set) var doing: String?   // what it is busy with
    @Published private(set) var missing: [String] = []   // folders that can't be read now: a NAS that is off
    @Published private(set) var folders: [String] = []

    // Where the view is, so that it is there again after another one took its place.
    @Published var query = ""
    var picked: Album.ID?   // the album you went to: stays in the middle when the order changes

    private struct Kept: Codable { var folders: [String] = [], songs: [String: LibrarySong] = [:], looks: [String: Look] = [:] }
    private var kept = Kept()
    private let file: URL
    private var work: Task<Void, Never>?, shown = Date.distantPast

    /// What was found before shows at once; then the folders are looked through for changes.
    init(file: URL = .applicationSupportDirectory.appending(path: "ETA Library/index.json")) {
        self.file = file
        if let d = try? Data(contentsOf: file), let k = try? JSONDecoder().decode(Kept.self, from: d) { kept = k }
        folders = kept.folders
        show()
        scan()
    }

    func add(_ urls: [URL]) {
        // The real path, not a link's: the songs are found under it, and are looked for there while the folder is away.
        for p in urls.map({ u in realpath(u.path, nil).map { defer { free($0) }; return String(cString: $0) } ?? u.path }) where !kept.folders.contains(p) { kept.folders.append(p) }
        scan()
    }

    func remove(_ folder: String) { kept.folders.removeAll { $0 == folder }; scan() }

    /// Look for new, changed and deleted files; `again` reads every tag, cover and tempo anew.
    func scan(again: Bool = false) {
        folders = kept.folders
        if again { for k in kept.songs.keys { kept.songs[k]?.changed = -1 }; kept.looks = [:] }   // songs that can't be reached now stay as they are
        let before = work
        before?.cancel()
        work = Task { await before?.value; if !Task.isCancelled { await look() } }
    }

    func done() async { while let w = work { await w.value; if w == work { return } } }

    nonisolated static func inside(_ path: String, _ folder: String) -> Bool { path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/") }

    private func look() async {
        doing = "Looking for music…"
        defer { show(); save(); doing = nil }
        let dirs = kept.folders
        let (found, gone) = await Task.detached { Self.files(dirs) }.value
        if Task.isCancelled { return }
        missing = gone
        kept.songs = kept.songs.filter { s in found[s.key] != nil || gone.contains { Self.inside(s.key, $0) } }   // a NAS that is off keeps its songs
        let new = found.filter { kept.songs[$0.key]?.changed != $0.value }.sorted { $0.key < $1.key }
        await each(new, "Reading tags", { await LibrarySong.read(URL(fileURLWithPath: $0.key), changed: $0.value) }) { self.kept.songs[$0.path] = $0 }

        let ids = Set(kept.songs.values.map(\.albumID))
        kept.looks = kept.looks.filter { ids.contains($0.key) }
        let here = { (a: Album) in !gone.contains { Self.inside(a.songs[0].path, $0) } }
        await each(gather().filter { $0.look == nil && here($0) }, "Looking at covers", { a -> (String, Look)? in
            await Cover.of(a.songs[0].url)?.cgImage(forProposedRect: nil, context: nil, hints: nil).map { (a.id, Look.of($0)) }
        }) { if let l = $0 { self.kept.looks[l.0] = l.1 } }

        // ponytail: three songs speak for an album without tempo tags; all of them if that ever sorts badly.
        let quiet = gather().filter { $0.bpm == nil && here($0) }.flatMap { $0.songs.prefix(3) }.filter { !$0.heard }
        await each(quiet, "Listening for tempo", { ($0.path, await Tempo.of($0.url, seconds: $0.seconds)) }) {
            self.kept.songs[$0.0]?.heard = true; self.kept.songs[$0.0]?.bpm = $0.1
        }
    }

    /// Four at a time, so that a NAS keeps up. Shows and saves what there is every few seconds.
    private func each<T: Sendable, R: Sendable>(_ items: [T], _ what: String, _ job: @escaping @Sendable (T) async -> R, got: (R) -> Void) async {
        guard !items.isEmpty, !Task.isCancelled else { return }
        await withTaskGroup(of: R.self) { g in
            var next = items.makeIterator(), n = 0
            for _ in 0..<4 { if let i = next.next() { g.addTask(priority: .utility) { await job(i) } } }
            for await r in g {
                if Task.isCancelled { break }   // a job cut short may be wrong: not kept
                got(r); n += 1
                if shown.timeIntervalSinceNow < -3 { doing = "\(what): \(n) of \(items.count)"; show(); save() }
                if let i = next.next() { g.addTask(priority: .utility) { await job(i) } }
            }
        }
    }

    private func gather() -> [Album] { Album.gather(kept.songs.values, looks: kept.looks) }
    // ponytail: gathers everything anew, on the main thread; by album when a library of 50,000 songs stutters while it is read.
    private func show() { albums = gather(); shown = Date() }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(kept).write(to: file, options: .atomic)
        } catch { NSLog("ETA Library: can't save the index: \(error.localizedDescription)") }
    }

    /// Every song in the folders with its date, and the folders that can't be read.
    nonisolated private static func files(_ dirs: [String]) -> (found: [String: Double], gone: [String]) {
        var found: [String: Double] = [:], gone: [String] = []
        for d in dirs {
            guard (try? FileManager.default.contentsOfDirectory(atPath: d)) != nil else { gone.append(d); continue }
            var failed = false
            let all = FileManager.default.enumerator(at: URL(fileURLWithPath: d), includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) { _, _ in failed = true; return true }
            while let u = all?.nextObject() as? URL, !Task.isCancelled {
                guard LibrarySong.kinds.contains(u.pathExtension.lowercased()) else { continue }
                found[u.path] = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970 ?? 0
            }
            if failed { gone.append(d) }   // part of it couldn't be read: forget nothing there
        }
        return (found, gone)
    }
}
