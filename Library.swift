// The music library: finds the albums in folders, and searches and sorts them. SPDX-License-Identifier: MIT
//
// Its innermost loops are in LibraryCore.c. Needs Cover, CoverHue and DSDTags from ETA Player (from-eta/ has copies for this repo's own app and tests).
import AppKit
import AudioToolbox
import AVFoundation
import Vision

struct LibrarySong: Codable, Hashable, Identifiable {
    var path: String, changed: Double
    var title = "", artist = "", album = "", albumArtist = "", genre = "", composer = ""
    var year: Int?, track: Int?, seconds = 0.0
    var bpm: Double?, heard = false   // heard: the tempo comes from listening (Tempo.swift), not from a tag
    var format: SoundFormat?   // nil: read before ETA Player had it
    var id: String { path }
    var url: URL { URL(fileURLWithPath: path, isDirectory: false) }   // told, or it asks the NAS
}

/// What a cover looks like. No hue: black, white or grey.
struct Look: Codable, Hashable {
    var hue: Double?
    var light: Double
    var things: [String]? = []   // what is on it, such as "hat"; nil: not looked for yet, see Things
}

struct Album: Identifiable, Hashable {
    let id: String
    var title: String, artist: String, songs: [LibrarySong], look: Look?
    var bpm: Double?, heard = false
    var genre = "", genreID = ""   // the ID is for shelves: "Hip-Hop", "hip hop" and "HipHop" stand together
    var format = "", section = "", worth = -1.0   // "96 kHz / 24-bit", "Hi-Res"; see SoundFormat
    var text: [String] = []   // for each song, what a search looks through

    init(id: String, songs: [LibrarySong], look: Look?) {
        self.id = id; self.look = look
        self.songs = songs.map { (key: ($0.folder, $0.track ?? 0, $0.path), song: $0) }.sorted { $0.key < $1.key }.map(\.song)
        let s = self.songs[0], artists = Set(songs.map(\.artist))
        title = s.album.isEmpty ? s.url.deletingLastPathComponent().lastPathComponent : s.album
        artist = !s.albumArtist.isEmpty ? s.albumArtist : artists.count == 1 ? s.artist : "Various Artists"
        // The middle song's tempo. Tags count before what was heard.
        let tagged = songs.filter { !$0.heard }.compactMap(\.bpm).sorted(), all = songs.compactMap(\.bpm).sorted()
        heard = tagged.isEmpty && !all.isEmpty
        bpm = (tagged.isEmpty ? all : tagged).middle
        // The genre most of its songs have; of "Jazz; Fusion" the first.
        let genres = self.songs.compactMap { $0.genre.split(separator: ";").lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } }.map { ($0, Self.genreID($0)) }
        let count = Dictionary(genres.map { ($0.1, 1) }, uniquingKeysWith: +)
        if let most = count.values.max(), let g = genres.first(where: { count[$0.1] == most }) { (genre, genreID) = g }
        // The format most of its songs have; of two as frequent, the better one.
        func most(_ f: [SoundFormat], _ k: (SoundFormat) -> String) -> [SoundFormat] { Dictionary(grouping: f, by: k).values.max { ($0.count, $0[0].worth) < ($1.count, $1[0].worth) } ?? [] }
        if let f = self.songs[0].format, self.songs.allSatisfy({ $0.format == f }) { if !f.section.isEmpty { (format, section, worth) = (f.label, f.section, f.worth) } } else   // nearly always, and quicker
        if let f = most(most(self.songs.compactMap(\.format).filter { !$0.label.isEmpty }, \.section), \.label).first { (format, section, worth) = (f.label, f.section, f.worth) }
        var known: [String: String] = [:]   // most songs of an album share these
        func plain(_ s: String) -> String { if let p = known[s] { return p }; let p = Search.plain(s); known[s] = p; return p }
        text = self.songs.map { [Search.plain($0.title), plain($0.artist), plain($0.album), plain($0.albumArtist), plain($0.genre), plain($0.composer), $0.year.map(String.init) ?? "", Search.plain($0.name)].joined(separator: "\n") }
    }

    /// The first song, to ask Cover for its picture. That keeps what it found for each URL until the player quits: with the look in it, a changed cover is a new one.
    var cover: URL { look.flatMap { URL(string: "#\($0.hue ?? -1),\($0.light)", relativeTo: songs[0].url)?.absoluteURL } ?? songs[0].url }

    private static func genreID(_ s: String) -> String { let p = Search.plain(s), l = p.filter { $0.isLetter || $0.isNumber }; return l.isEmpty ? p : l }

    static func gather(_ songs: some Sequence<LibrarySong>, looks: [String: Look]) -> [Album] {
        let all = Array(Dictionary(grouping: songs, by: \.albumID)), n = min(16, all.count)   // on several cores: this is a third of what opening a large library takes
        var parts = [[Album]](repeating: [], count: n)
        parts.withUnsafeMutableBufferPointer { p in
            nonisolated(unsafe) let p = p   // each its own part
            DispatchQueue.concurrentPerform(iterations: n) { i in p[i] = all[(i * all.count / n)..<((i + 1) * all.count / n)].map { Album(id: $0.key, songs: $0.value, look: looks[$0.key]) } }
        }
        return parts.flatMap { $0 }
    }
}

extension Array { var middle: Element? { isEmpty ? nil : self[count / 2] } }

extension LibrarySong {
    var folder: String { Self.split(path).folder }
    var name: String { Self.split(path).name }   // the file's

    private static func split(_ path: String) -> (folder: String, name: String) {
        var p = path
        return p.withUTF8 { b in
            let i = eta_slash(b.baseAddress, b.count)
            return i < 0 ? nil : (String(decoding: b[..<max(i, 1)], as: UTF8.self), String(decoding: b[(i + 1)...], as: UTF8.self))
        } ?? ((path as NSString).deletingLastPathComponent, (path as NSString).lastPathComponent)
    }

    /// Songs with the same album name in the same folder; "CD 1" and "Disc 2" folders count as the one they are in.
    var albumID: String {
        let folder = folder
        var (above, last) = Self.split(folder)
        let disc = switch last.withUTF8({ eta_disc($0.baseAddress, $0.count) }) {
        case -1: last.range(of: #"^(cd|dis[ck])[ _-]*\d+\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        case let yes: yes == 1
        }
        return (disc ? above : folder) + "\n" + album.lowercased()
    }

    static let kinds: Set<String> = ["flac", "m4a", "alac", "wav", "wave", "aif", "aiff", "aifc", "caf", "dsf", "dff"]   // what ETA Player plays

    /// The song's tags and length.
    static func read(_ url: URL, changed: Double) async -> LibrarySong {
        var (s, more) = start(url, changed)
        if more { await s.readRest() }
        return s
    }

    /// What can be read on the thread it is called on, and whether there is more: for a NAS, where any read can hang, and
    /// Swift's own few threads must not.
    static func start(_ url: URL, _ changed: Double) -> (LibrarySong, more: Bool) {
        var more = false
        var s = LibrarySong(path: url.path, changed: changed)
        let named = DSDTags.fromName(url)
        if url.pathExtension.lowercased() == "flac", let h = FLACHeader(url) {
            let t = { (k: String) in h.tags[k] ?? "" }
            s.format = h.format; s.seconds = h.seconds; s.title = t("TITLE"); s.artist = t("ARTIST"); s.album = t("ALBUM"); s.genre = t("GENRE"); s.composer = t("COMPOSER")
            s.albumArtist = h.tags["ALBUMARTIST"] ?? t("ALBUM ARTIST"); s.year = Int((h.tags["DATE"] ?? t("YEAR")).prefix(4))
            s.track = Int(t("TRACKNUMBER").prefix { $0.isNumber }); s.bpm = tempo(h.tags["BPM"] ?? t("TEMPO"))
        } else if ["dsf", "dff"].contains(url.pathExtension.lowercased()) {   // ponytail: no tempo, year or length for DSD, DSDTags doesn't read them
            let t = DSDTags.read(url)
            s.format = DSDHeader(url)?.format ?? SoundFormat()
            s.title = t.title ?? ""; s.artist = t.artist ?? named.artist ?? ""; s.album = t.album ?? named.album ?? ""
        } else {
            more = true
            s.format = SoundFormat()
            var f: AudioFileID?
            if AudioFileOpenURL(url as CFURL, .readPermission, 0, &f) == noErr, let f {
                defer { AudioFileClose(f) }
                s.format = .of(f, url)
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
        }
        if s.title.isEmpty { s.title = named.title ?? url.deletingPathExtension().lastPathComponent }
        return (s, more)
    }

    mutating func readRest() async {
        for m in (try? await AVURLAsset(url: url).load(.metadata)) ?? [] {   // what AudioToolbox leaves out
            let key = (m.identifier?.rawValue ?? "").removingPercentEncoding?.lowercased() ?? "", last = key.split(separator: "/").last.map(String.init) ?? ""
            guard ["tbpm", "tmpo", "bpm", "tempo", "tpe2", "aart", "albumartist", "album artist", "tcon", "©gen", "genre", "tyer", "tdrc", "©day", "date"].contains(last) else { continue }
            var v = (try? await m.load(.stringValue)) ?? nil
            if v == nil { v = ((try? await m.load(.numberValue)) ?? nil)?.stringValue }
            guard let v, !v.isEmpty else { continue }
            switch last {
            case "tbpm", "tmpo", "bpm", "tempo": bpm = bpm ?? Self.tempo(v)
            case "tpe2", "aart", "albumartist", "album artist": albumArtist = v
            case "tcon", "©gen", "genre": if genre.isEmpty { genre = v }
            default: year = year ?? Int(v.prefix(4))
            }
        }
    }

    private static func tempo(_ s: String) -> Double? { Double(s).flatMap { (20...400).contains($0) ? $0 : nil } }   // 0 is how some programs write "unknown"
}

// MARK: - Search

/// "miles blue": albums with a song that has every word somewhere in its tags or file name.
/// Also `artist:"miles davis"`, `title:`, `album:`, `genre:`, `composer:`, `year:1959` or `1950-1960`, `bpm:120`, `118-126`, `>140`, `color:blue`, `format:dsd`, and `cover:hat` for what is on the cover.
/// A colour, with `color:` or without, is that of the cover or a word like any other: "blue" finds blue covers first, then "Kind of Blue".
struct Search {
    enum Term { case word(String), thing(String), format(String), field(KeyPath<LibrarySong, String>, String), artist(String), bpm(ClosedRange<Double>), year(ClosedRange<Double>), colour(String, word: String?) }
    var terms: [Term] = []
    /// How many letters of a long word may be wrong; see `matches`.
    private var typos = 0
    /// From the word list: for each term, how far each song is from having its word. nil: look in the song's text.
    private var away: [[UInt8]?] = []

    /// Without capitals and accents, and each letter written in one way only: file names from a Mac's disk have others than tags.
    static func plain(_ s: String) -> String {
        if s.isEmpty { return s }
        var s = s
        let ascii = s.withUTF8 { b in String(unsafeUninitializedCapacity: b.count) { eta_fold(b.baseAddress, b.count, $0.baseAddress) ? b.count : 0 } }
        if !ascii.isEmpty { return ascii }
        var p = s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).precomposedStringWithCanonicalMapping
        p.makeContiguousUTF8()
        return p
    }

    /// Is this word, already plain, in this plain text?
    private func has(_ text: String, _ word: String) -> Bool {
        var t = text, w = word
        return t.withUTF8 { t in w.withUTF8 { w in
            let k = may(w.count)
            return eta_find(t.baseAddress, t.count, w.baseAddress, w.count) || k > 0 && eta_near(t.baseAddress, t.count, w.baseAddress, w.count, Int32(k))
        } }
    }

    /// The same for a text as it is in the tag.
    private func hasPlain(_ text: String, _ word: String) -> Bool {
        if typos > 0 { return has(Self.plain(text), word) }
        var t = text, w = word
        let r = t.withUTF8 { t in w.withUTF8 { eta_find_folded(t.baseAddress, t.count, $0.baseAddress, $0.count) } }
        return r < 0 ? has(Self.plain(text), word) : r == 1
    }

    init(_ s: String) {
        var words = [""], quoted = false
        for c in Self.plain(s) {
            if "\"“”".contains(c) { quoted.toggle() } else if c.isWhitespace, !quoted { words.append("") } else { words[words.count - 1].append(c) }
        }
        for w in words where !w.isEmpty {
            let p = w.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard p.count == 2 else { let c = w == "gray" ? "grey" : w; terms.append(Look.names.contains(c) ? .colour(c, word: w) : .word(w)); continue }
            let v = p[1]
            switch p[0] {   // a field that isn't finished yet ("bpm:") finds everything
            case "artist": if !v.isEmpty { terms.append(.artist(v)) }
            case "title": if !v.isEmpty { terms.append(.field(\.title, v)) }
            case "album": if !v.isEmpty { terms.append(.field(\.album, v)) }
            case "genre": if !v.isEmpty { terms.append(.field(\.genre, v)) }
            case "composer": if !v.isEmpty { terms.append(.field(\.composer, v)) }
            case "cover": if !v.isEmpty { terms.append(.thing(v)) }
            case "format": if !v.isEmpty { terms.append(.format(v)) }
            case "bpm", "tempo": if let r = Self.range(v, near: 2) { terms.append(.bpm(r)) }   // heard tempos are a little off
            case "year": if let r = Self.range(v, near: 0) { terms.append(.year(r)) }
            case "color", "colour":   // half typed, only covers: "bl" is in too many words
                let c = v == "gray" ? "grey" : v
                if !v.isEmpty { terms.append(.colour(c, word: Look.names.contains(c) || !Look.names.contains { $0.hasPrefix(c) } ? v : nil)) }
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

    /// The albums with something that fits, each with those songs, on all cores. Only when nothing fits, the same with a letter wrong, then two:
    /// a search without a typo costs nothing extra and never finds more than it says.
    func matches(in all: [Album], words: WordList? = nil) -> [(album: Album, songs: [LibrarySong])] {
        if terms.isEmpty { return all.map { ($0, $0.songs) } }
        var me = self
        let words = words?.albums == all.count ? words : nil
        if let words { me.away = terms.map { switch $0 { case .word(let w), .colour(_, let w?): words.away(w); default: nil } } }
        let looked = me
        for typos in 0...2 {
            var s = looked; s.typos = typos
            let one = s, n = min(64, all.count)
            var parts = [[(album: Album, songs: [LibrarySong])]](repeating: [], count: n)
            parts.withUnsafeMutableBufferPointer { p in
                nonisolated(unsafe) let p = p   // each its own part
                DispatchQueue.concurrentPerform(iterations: n) { i in
                    p[i] = ((i * all.count / n)..<((i + 1) * all.count / n)).compactMap { k in let f = one.songs(in: all[k], from: words?.first[k] ?? 0); return f.isEmpty ? nil : (all[k], f) }
                }
            }
            let found = parts.flatMap { $0 }
            if !found.isEmpty { return found }
        }
        return []
    }

    /// The songs of the album that fit, without typos.
    func songs(in a: Album) -> [LibrarySong] { songs(in: a, from: 0) }
    private func songs(in a: Album, from: Int) -> [LibrarySong] { terms.isEmpty ? a.songs : a.songs.indices.filter { fits(a, $0, from + $0) }.map { a.songs[$0] } }

    /// How many letters of a word may be wrong: one from 5 letters, two from 8. With fewer letters it would fit almost any song.
    private func may(_ letters: Int) -> Int { min(typos, letters < 5 ? 0 : letters < 8 ? 1 : 2) }

    /// Is the word of term `n` in the text of song `i`, number `song` of the library?
    private func has(_ n: Int, _ w: String, _ a: Album, _ i: Int, _ song: Int) -> Bool {
        if away.indices.contains(n), let near = away[n] { return Int(near[song]) <= may(w.utf8.count) }
        return has(a.text[i], w)
    }

    private func fits(_ a: Album, _ i: Int, _ song: Int) -> Bool {
        let s = a.songs[i]
        return terms.indices.allSatisfy { n in
            switch terms[n] {
            case .word(let w): has(n, w, a, i, song)
            case .thing(let v): a.look?.things?.contains { (" " + $0).contains(" " + v) } ?? false
            case .format(let v): s.format?.fits(v) ?? false
            case .field(let k, let v): hasPlain(s[keyPath: k], v)
            case .artist(let v) where v.hasPrefix("="): [s.artist, s.albumArtist, a.artist].contains { let n = Self.plain($0); return n == v.dropFirst() || n.split(separator: ";").contains { $0.trimmingCharacters(in: .whitespaces) == v.dropFirst() } }   // the whole name: "Air" isn't Fairport Convention
            case .artist(let v): hasPlain(s.artist, v) || hasPlain(s.albumArtist, v)
            case .bpm(let r): (s.bpm ?? a.bpm).map(r.contains) ?? false
            case .year(let r): s.year.map { r.contains(Double($0)) } ?? false
            case .colour(let c, let w): Self.isColour(a, c) || w.map { has(n, $0, a, i, song) } ?? false
            }
        }
    }
}

// MARK: - The search bubble (SearchBubble.swift)

extension Search {
    private static func isColour(_ a: Album, _ c: String) -> Bool { a.look.map { $0.name.lowercased().hasPrefix(c) } ?? false }

    /// The colours asked for; nil without any.
    var colours: [String]? { var c: [String] = []; for case .colour(let n, _) in terms where !c.contains(n) { c.append(n) }; return c.isEmpty ? nil : c }

    /// The albums with something that fits, in this order; with a colour, those whose cover has it come first.
    func albums(in all: [Album], words: WordList? = nil, by order: Order) -> [Album] { sort(matches(in: all, words: words).map(\.album), by: order, words) }

    private func sort(_ fit: [Album], by order: Order, _ words: WordList?) -> [Album] {
        let row: [Album]
        if let p = words?.place[order], fit.allSatisfy({ p[$0.id] != nil }) { row = fit.map { (p[$0.id]!, $0) }.sorted { $0.0 < $1.0 }.map(\.1) } else { row = order.sort(fit) }
        guard let colours else { return row }
        func has(_ a: Album) -> Bool { colours.allSatisfy { Self.isColour(a, $0) } }
        return row.filter(has) + row.filter { !has($0) }
    }

    /// What the bubble lists. An album is one line, however many of its songs fit; only a song that fits alone stands by itself.
    struct Found {
        var colour: String?, covers: [Hit] = [], albums: [Hit] = [], songs: [Hit] = []
        var isEmpty: Bool { covers.isEmpty && albums.isEmpty && songs.isEmpty }
    }
    struct Hit: Identifiable { var album: Album, songs: [LibrarySong]; var id: Album.ID { album.id } }

    func found(in all: [Album], words: WordList? = nil) -> Found {
        guard !terms.isEmpty else { return Found() }
        var f = Found(colour: colours.map { $0.map(\.capitalized).joined(separator: ", ") + " covers" })
        let fit = matches(in: all, words: words), songs = Dictionary(fit.map { ($0.album.id, $0.songs) }) { a, _ in a }
        for a in sort(fit.map(\.album), by: .genre, words) {
            let hit = Hit(album: a, songs: songs[a.id] ?? [])
            if let colours, colours.allSatisfy({ Self.isColour(a, $0) }) { f.covers.append(hit) } else if hit.songs.count > 1 || a.songs.count == 1 { f.albums.append(hit) } else { f.songs.append(hit) }
        }
        return f
    }

    /// Something to click instead of typing it. `query` is the whole search with it. A filter has a note, a value the number of its albums.
    struct Hint: Equatable { var label: String, query: String, icon: String, note = "", look: Look?, count = 0 }

    /// The colour that leads: of those suggested the one with the most albums, else the last one asked for.
    static func tint(_ q: String, _ hints: [Hint]) -> Look? {
        hints.first?.look ?? Search(q).colours?.last.flatMap { c in Look.names.firstIndex { $0.hasPrefix(c) }.map { Look.samples[$0] } }
    }

    private static let fields = [
        ("Color", "color:", "paintpalette", "Blue covers first, then blue in names"), ("Cover", "cover:", "photo", "Things on it, such as a hat"),
        ("Genre", "genre:", "guitars", "Jazz, electronic and others you have"),
        ("Year", "year:", "calendar", "A decade, or a year such as 1959"), ("Tempo", "bpm:", "metronome", "Slow to fast, or beats a minute"),
        ("Artist", "artist:", "music.mic", "Albums by an artist"), ("Format", "format:", "waveform", "DSD256, hi-res, CD or a type such as FLAC"), ("Composer", "composer:", "pianokeys", "Albums with a composer's music"),
        ("Album", "album:", "square.stack", "Only in album names"), ("Title", "title:", "music.note", "Only in song titles"),
    ]

    /// The search cut into words, spaces at the end of each included. Quotes keep words together.
    private static func cut(_ q: String) -> [Substring] {
        var out: [Substring] = [], start = q.startIndex, quoted = false
        for i in q.indices { if "\"“”".contains(q[i]) { quoted.toggle() } else if q[i].isWhitespace, !quoted { out.append(q[start...i]); start = q.index(after: i) } }
        return start < q.endIndex ? out + [q[start...]] : out
    }

    /// For people: without the sign for a whole name.
    static func shown(_ q: String) -> String { q.replacingOccurrences(of: ":\"=", with: ":\"").trimmingCharacters(in: .whitespaces) }

    /// The search as its field shows it: everything up to the last filter in boxes, and the rest to type in. Together they are the search again.
    static func boxes(_ q: String) -> (boxes: [String], text: String) {
        var words = cut(q).map(String.init)
        func filter(_ w: String) -> Bool { fields.contains { w.lowercased().hasPrefix($0.1) } || ["colour:", "tempo:"].contains { w.lowercased().hasPrefix($0) } }
        guard let last = words.lastIndex(where: filter) else { return ([], q) }
        if last == words.count - 1, words[last].last?.isWhitespace != true, let c = words[last].firstIndex(of: ":") {   // still being typed: only its name in a box
            let w = words[last]
            words[last] = String(w[...c]); words.append(String(w[w.index(after: c)...]))
        }
        return (Array(words[...last]), words[(last + 1)...].joined())
    }

    /// For what is being typed, the last word: "col" suggests `color:`, and `color:` the colours in the library, those with the most albums first.
    /// With nothing typed yet, the filters.
    static func hints(_ q: String, _ all: [Album], words list: WordList? = nil) -> [Hint] {
        let words = cut(q), open = words.last.flatMap { $0.last?.isWhitespace == true ? nil : String($0) } ?? "", head = String(q.dropLast(open.count))
        let p = plain(open).split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map { $0.filter { !"\"“”".contains($0) } }
        guard p.count == 2 else {
            let t = p.first ?? ""
            let some = t.isEmpty ? head.isEmpty ? Array(fields.prefix(6)) : [] : t.count < 2 ? [] : fields.filter { $0.0.lowercased().hasPrefix(t) || $0.1.hasPrefix(t) }
            // "hat" finds names; the covers with a hat are a click away.
            let seen: [Hint] = t.count < 3 ? [] : hints(head + "cover:" + t, all, words: list).prefix(2).map { h in var h = h; h.label += " on the cover"; return h }
            let formats: [Hint] = t.count < 3 && t != "cd" ? [] : hints(head + "format:" + t, all, words: list).prefix(5).map { h in var h = h; h.note = "Format"; return h }
            return some.map { Hint(label: $0.0, query: head + $0.1, icon: $0.2, note: $0.3, look: nil) } + formats + seen
        }
        let albums = Search(head).matches(in: all, words: list).map(\.album), v = p[1]
        guard let icon = fields.first(where: { $0.1 == (["colour": "color", "tempo": "bpm"][p[0]] ?? p[0]) + ":" })?.2 else { return [] }

        /// Each album counts once for each of these, under its plain name.
        func count(_ values: (Album) -> [(key: String, label: String, value: String)]) -> [Hint] {
            var n: [String: Hint] = [:]
            for a in albums {
                var seen = Set([""])
                for (k, label, value) in values(a) where seen.insert(k).inserted {
                    n[k, default: Hint(label: label, query: "\(head)\(p[0]):\(value.contains(" ") ? "\"\(value)\"" : value) ", icon: icon, look: nil)].count += 1
                }
            }
            return n.sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }.prefix(40).map(\.value)
        }
        func names(_ k: @escaping (Album) -> [String]) -> [Hint] { count { a in Set(k(a)).map { (plain($0), $0, $0) }.filter { v.isEmpty || $0.0.contains(v) } } }

        switch p[0] {
        case "color", "colour":
            return count { a in a.look.map { [($0.name.lowercased(), $0.name, $0.name.lowercased())] }?.filter { $0.0.hasPrefix(v == "gray" ? "grey" : v) } ?? [] }
                .map { h in var h = h; h.look = Look.names.firstIndex(of: h.label.lowercased()).map { Look.samples[$0] }; return h }
        case "cover": return count { a in (a.look?.things ?? []).filter { (" " + $0).contains(" " + v) }.map { ($0, $0.prefix(1).uppercased() + $0.dropFirst(), $0) } }
        case "format":
            return count { a in Set(a.songs.compactMap(\.format).flatMap { [$0.section, $0.kind] }).filter { SoundFormat.rank($0) < .infinity && (v.isEmpty || SoundFormat(kind: $0).fits(v)) }.map { ($0, $0, $0.lowercased()) } }.sorted { SoundFormat.rank($0.label) < SoundFormat.rank($1.label) }
        case "genre": return count { a in v.isEmpty || plain(a.genre).contains(v) ? [(a.genreID, a.genre, a.genre)] : [] }
        case "artist": return names { [$0.artist] + $0.songs.map(\.artist) }
        case "composer": return names { $0.songs.map(\.composer) }
        case "year" where v.isEmpty: return count { a in a.songs.compactMap(\.year).min().map { let d = $0 / 10 * 10; return [("\(d)", "\(d)s", "\(d)-\(d + 9)")] } ?? [] }
        case "bpm" where v.isEmpty, "tempo" where v.isEmpty:
            return count { a in a.bpm.map { $0 < 90 ? ("a", "Under 90", "<90") : $0 <= 120 ? ("b", "90–120", "90-120") : $0 <= 150 ? ("c", "120–150", "120-150") : ("d", "Over 150", ">150") }.map { [$0] } ?? [] }
        default: return []
        }
    }
}

// MARK: - Order

extension Look {
    static let names = ["red", "orange", "yellow", "green", "cyan", "blue", "purple", "pink", "white", "grey", "black"]
    static let samples = [0, 1, 2, 4, 6, 7.5, 9, 10.5].map { Look(hue: $0 / 12, light: 0.5) } + [0.95, 0.5, 0.05].map { Look(hue: nil, light: $0) }   // in the same order

    /// Red first, round the colour wheel; then covers without colour, light to dark.
    var place: Double { hue.map { ($0 + 1.0 / 24).truncatingRemainder(dividingBy: 1) } ?? 2 - light }
    var name: String {
        guard let hue else { return light > 0.7 ? "White" : light < 0.25 ? "Black" : "Grey" }
        return ["Red", "Orange", "Yellow", "Green", "Green", "Green", "Cyan", "Blue", "Blue", "Purple", "Pink", "Pink"][Int((hue + 1.0 / 24) * 12) % 12]
    }

    static func of(_ i: CGImage, _ song: URL? = nil) -> Look {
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
        return Look(hue: coloured * 6 < n * n ? nil : CoverHue.strongest(px), light: light / Double(n * n), things: Things.may(song) ? Things.on(i) : nil)
    }
}

/// What is on the covers. While music plays, only on those of the albums in the queue: the others get their turn after it.
enum Things {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var folders: Set<String>?   // those of the queue while it plays
    static func only(_ songs: Set<String>?) { let f = songs.map { Set($0.map { ($0 as NSString).deletingLastPathComponent }) }; lock.withLock { folders = f } }
    static func may(_ song: URL?) -> Bool { lock.withLock { folders.map { f in song.map { f.contains($0.deletingLastPathComponent().path) } ?? false } ?? true } }

    /// Apple's own recognition, on the neural engine where there is one: about 10 ms a cover. Half sure at least: below that it saw a guitar in a trumpet.
    static func on(_ i: CGImage) -> [String] {
        let r = VNClassifyImageRequest()
        if let d = try? r.supportedComputeStageDevices[.main]?.first(where: { if case .neuralEngine = $0 { true } else { false } }) { r.setComputeDevice(d, for: .main) }
        try? VNImageRequestHandler(cgImage: i).perform([r])
        return (r.results ?? []).filter { $0.confidence >= 0.5 && !vague.contains($0.identifier) }.map { $0.identifier.replacingOccurrences(of: "_", with: " ") }.sorted()
    }
    private static let vague: Set = ["adult", "structure", "sign", "document", "printed_page", "screenshot", "art", "outdoor", "land", "liquid", "container", "media", "cd", "material", "recreation", "wood_processed", "wood_natural",
                                     "music", "headgear", "clothing", "optical_equipment", "flame", "decoration"]
}

enum Order: String, CaseIterable, Identifiable {
    case tempo = "Tempo", colour = "Color", both = "Tempo + Color", genre = "Genre", format = "Format"
    var id: Self { self }

    /// What stands together, for the orders that have as much room for each shelf as for the next.
    func shelfID(_ a: Album) -> String? { self == .genre ? a.genreID : self == .format ? a.section : nil }

    /// The shelf an album stands on.
    func shelf(_ a: Album) -> String {
        if self == .genre { return a.genre.isEmpty ? "No genre" : a.genre }
        if self == .format { return a.section.isEmpty ? "No format" : a.section }
        let t = a.bpm.map { "\(Int($0 / 10) * 10)–\(Int($0 / 10) * 10 + 9) BPM" } ?? "No tempo", c = a.look?.name ?? "No cover"
        return self == .tempo ? t : self == .colour ? c : "\(t) · \(c)"
    }

    /// Both: shelves of 10 BPM, each by colour. Genre: A to Z, each by artist. Format: DSD, Hi-Res, CD, the best first, each by artist, then year. What isn't known comes last.
    func sort(_ albums: [Album]) -> [Album] {
        func key(_ a: Album) -> (Double, Double, String, String, String, String) {
            if self == .genre { return (a.genreID.isEmpty ? 1 : 0, 0, a.genreID, a.artist, a.title, a.id) }
            if self == .format { return (-a.worth, 0, a.format, a.artist, String(format: "%05d", a.songs.compactMap(\.year).min() ?? 99999) + a.title, a.id) }
            let t = a.bpm ?? .infinity, c = a.look?.place ?? .infinity
            let k = self == .tempo ? (t, c) : self == .colour ? (c, t) : ((t / 10).rounded(.down), c)
            return (k.0, k.1, "", a.artist, a.title, a.id)
        }
        return albums.map { (key($0), $0) }.sorted { $0.0 < $1.0 }.map(\.1)
    }
}

/// Where the albums are on the slab below the covers, from 0 to 1: by colour round the wheel, then white to black; by tempo; or each genre or format with as much room as the next.
/// So it is crowded in some places and empty in others.
struct Strip {
    let at: [Double]   // for each album, in order
    private(set) var shelves: [Range<Int>] = []   // the albums of each genre or format

    init(_ row: [Album], _ order: Order) {
        func colour(_ a: Album) -> Double { a.look.map { l in l.hue == nil ? 0.9 + 0.09 * (1 - min(max(l.light, 0), 1)) : 0.86 * min(max(l.place, 0), 1) } ?? 1 }
        let known = row.compactMap(\.bpm), low = known.min() ?? 0, span = max((known.max() ?? 0) - low, 1)
        switch order {
        case .colour: at = row.map(colour)
        case .tempo: at = row.map { a in a.bpm.map { 0.01 + 0.93 * ($0 - low) / span } ?? 0.99 }
        case .both:
            let first = (low / 10).rounded(.down), n = ((low + span) / 10).rounded(.down) - first + 2
            at = row.map { a in ((a.bpm.map { ($0 / 10).rounded(.down) - first } ?? n - 1) + colour(a)) / n }
        case .genre, .format:
            let id = row.map { order.shelfID($0) }
            var parts: [Range<Int>] = [], from = 0
            for i in row.indices where i + 1 == row.count || id[i + 1] != id[i] { parts.append(from..<i + 1); from = i + 1 }
            at = parts.enumerated().flatMap { n, s in s.map { (Double(n) + (Double($0 - s.lowerBound) + 0.5) / Double(s.count)) / Double(parts.count) } }
            shelves = parts
        }
    }

    /// Where the row is with this place in the middle: 2.5 is between the third and the fourth album.
    func place(_ x: Double) -> Double {
        guard let last = at.indices.last else { return 0 }
        if !shelves.isEmpty {   // not on the next shelf before x is there
            let s = shelves[min(max(Int(x * Double(shelves.count)), 0), shelves.count - 1)]
            return min(max(between(x), Double(s.lowerBound) - 0.49, 0), Double(s.upperBound) - 0.51, Double(last))
        }
        return between(x)
    }
    private func between(_ x: Double) -> Double {
        guard let last = at.indices.last, x > at[0] else { return 0 }
        var a = 0, b = last + 1   // the first one after x
        while a < b { let m = (a + b) / 2; if at[m] > x { b = m } else { a = m + 1 } }
        return a > last ? Double(last) : Double(a - 1) + (x - at[a - 1]) / (at[a] - at[a - 1])
    }
    func album(_ x: Double) -> Int { Int(place(x).rounded()) }
    func stretch(_ a: Double, _ b: Double) -> ClosedRange<Int> { album(min(a, b))...album(max(a, b)) }

    /// How many albums are around each of `n` places, 1 where it is crowded: in the fullest tenth, so that one very full place doesn't pale the others.
    func crowd(_ n: Int) -> [Double] {
        var count = [Double](repeating: 0, count: n)
        for x in at { count[min(Int(x * Double(n)), n - 1)] += 1 }
        let soft = (0..<n).map { i in (-9...9).reduce(0) { $0 + (count.indices.contains(i + $1) ? count[i + $1] * exp(-Double($1 * $1) / 8) : 0) } }, full = max(soft.sorted()[n * 9 / 10], (soft.max() ?? 0) * 0.35, 1e-9)
        return soft.map { min($0 / full, 1) }
    }

    /// The main colour of the albums around each of `n` places, and how clearly it is that one, 0 to 1. Those with none, black or white, don't count.
    func hues(_ row: [Album], _ n: Int) -> [(hue: Double, clear: Double)] {
        var sum = [SIMD3<Double>](repeating: .zero, count: n)   // on the wheel, where red is next to pink; and how many
        for (x, a) in zip(at, row) { if let h = a.look?.hue { sum[min(Int(x * Double(n)), n - 1)] += [cos(2 * .pi * h), sin(2 * .pi * h), 1] } }
        let wide = n / 24, far = 3 * wide, weight = (-far...far).map { exp(-Double($0 * $0) / Double(2 * wide * wide)) }
        return (0..<n).map { i in
            var v = SIMD3<Double>.zero
            for d in max(-far, -i)...min(far, n - 1 - i) { v += sum[i + d] * weight[d + far] }
            let turn = atan2(v.y, v.x) / (2 * .pi)
            return v.z < 1e-6 ? (0, 0) : (turn < 0 ? turn + 1 : turn, 0.5 + 0.5 * min((v.x * v.x + v.y * v.y).squareRoot() / v.z, 1))
        }
    }
}

// MARK: - Files that hang

/// Runs this on a thread of its own. Swift has only a few for everybody, and they must never wait for a NAS.
func onThread<R>(_ job: @escaping @Sendable () -> R) async -> R {
    await withCheckedContinuation { c in
        let t = Thread { c.resume(returning: autoreleasepool { job() }) }
        t.qualityOfService = .utility
        t.start()
    }
}

/// What the job returns, or nil once it takes longer than `limit` seconds or isn't wanted any more: a hung read can't be cancelled, only left behind.
func within<R: Sendable>(_ limit: Double, _ job: @escaping @Sendable () async -> R) async -> R? {
    let first = First<R?>()
    let t = Task.detached(priority: .utility) { first.give(await job()) }
    DispatchQueue.global().asyncAfter(deadline: .now() + limit) { first.give(nil) }
    defer { t.cancel() }
    return await withTaskCancellationHandler { await withCheckedContinuation { first.wait($0) } } onCancel: { first.give(nil) }
}

/// Passes on the first answer only.
private final class First<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var answer: T?, waiting: CheckedContinuation<T, Never>?

    func give(_ a: T) {
        let w: CheckedContinuation<T, Never>? = lock.withLock { if answer != nil { return nil }; answer = a; defer { waiting = nil }; return waiting }
        w?.resume(returning: a)
    }
    func wait(_ c: CheckedContinuation<T, Never>) {
        if let a: T = lock.withLock({ if answer == nil { waiting = c }; return answer }) { c.resume(returning: a) }
    }
}

// MARK: - The library

@MainActor final class MusicLibrary: ObservableObject {
    @Published private(set) var albums: [Album] = [] {
        didSet {   // the search looks through the songs themselves until their word list is there
            words = nil; listing?.cancel()
            listing = Task { [albums] in
                guard (try? await Task.sleep(for: .seconds(0.3))) != nil else { return }   // while folders are read, this changes all the time
                let w = await Task.detached(priority: .utility) { WordList(albums) }.value
                if !Task.isCancelled { words = w }
            }
        }
    }
    private(set) var words: WordList?
    private var listing: Task<Void, Never>?
    @Published private(set) var doing: String?   // what it is busy with
    @Published private(set) var missing: [String] = []   // folders that can't be read now: a NAS that is off
    @Published private(set) var folders: [String] = []

    var patience = 30.0   // seconds until a file counts as hung; a sleeping NAS disk needs about 15
    var look: @Sendable (URL, FLACHeader?) -> Look? = { Read.look($0, $1) }, hear: @Sendable (URL, Double) async -> Double? = { await Tempo.of($0, seconds: $1) }   // the tests have some that hang

    // Where the view is, so that it is there again after another one took its place.
    @Published var query = ""
    var picked: Album.ID?   // the album you went to: stays in the middle when the order changes
    @Published var opened: Album.ID?   // the album shown by itself; none: the covers
    @Published private(set) var asked = 0
    @Published var chosen: Set<Album.ID> = []   // the albums selected on the strip; none: all of them show

    /// Opens this album; a new one goes to the middle of the covers, as soon as it is read.
    func show(_ id: Album.ID) { query = ""; chosen = []; picked = id; opened = albums.contains { $0.id == id } ? id : nil; asked += 1 }

    /// Shows only this artist's albums, as a search that can be cleared. False, and nothing happens, if there are none.
    func show(artist: String) -> Bool {
        let q = "artist:\"=\(artist.filter { !"\"“”".contains($0) })\" ", s = Search(q)
        guard !artist.isEmpty, albums.contains(where: { !s.songs(in: $0).isEmpty }) else { return false }
        opened = nil; chosen = []; query = q
        return true
    }

    /// The one album here that all of these are: its folder, or songs of it. Nil for anything new, and for several albums.
    func album(of urls: [URL]) -> Album.ID? {
        let paths = urls.map(Self.real), here = { (s: String, p: String) in s == p || Self.inside(s, p) }
        guard paths.allSatisfy({ p in kept.folders.contains { here(p, $0) } }) else { return nil }
        let hit = albums.filter { $0.songs.contains { s in paths.contains { here(s.path, $0) } } }
        return hit.count == 1 && paths.allSatisfy { p in hit[0].songs.contains { here($0.path, p) } } ? hit[0].id : nil
    }

    /// A drag along the strip selects this stretch of the row; with a selection, it undoes that instead. Stays as near as it can to number `middle`.
    func drag(_ stretch: ClosedRange<Int>, of row: [Album], middle: Int) {
        chosen = chosen.isEmpty ? Set(row[stretch].map(\.id)) : []
        picked = nearest(middle, in: row)
    }

    /// What shows of the row. A selection with nothing in it is cleared, but not by a search that finds nothing: that may be half typed ("year:19").
    func narrow(_ row: [Album]) -> [Album] {
        if row.isEmpty || chosen.isEmpty { return row }
        let some = row.filter { chosen.contains($0.id) }
        if some.isEmpty { chosen = []; return row }
        return some
    }

    /// The album that shows nearest to number `i` of the row.
    func nearest(_ i: Int, in row: [Album]) -> Album.ID? {
        row.indices.filter { chosen.isEmpty || chosen.contains(row[$0].id) }.min { abs($0 - i) < abs($1 - i) }.map { row[$0].id }
    }

    private struct Kept: Codable, Equatable {
        var folders: [String] = [], songs: [String: LibrarySong] = [:], looks: [String: Look] = [:]
        var dates: [String: Double]?   // of every folder with all its songs known: only those with another date are read

        /// `songs` also has those of folders that were removed, in case they come back. These are the others.
        // ponytail: kept for good, about 200 bytes a song; forget the oldest if that ever adds up
        var current: [LibrarySong] {
            let roots = folders.map { $0.hasSuffix("/") ? $0 : $0 + "/" }
            return songs.values.filter { s in roots.contains { s.path.hasPrefix($0) } }
        }
    }

    /// `Kept` as it is in the file, a list for each field: opens in about 60% of the time that an object for each song takes, and saves three times as fast.
    private struct Columns: Codable {
        var folders: [String]
        var path, title, artist, album, albumArtist, genre, composer: [String]
        var changed, seconds: [Double], year, track: [Int?], bpm: [Double?], heard: [Bool]
        var formats: [SoundFormat]?, format: [Int]?   // each different one once, and for each song which; -1: not known. Since the order by format
        var version: Int?   // of the ETA Player that wrote it; nil: 1.2.11 or older
        var whole: Bool?    // nothing is missing that `fill` could find
        var lookID: [String], hue: [Double?], light: [Double], things: [[String]?]?
        var dated: [String]?, date: [Double]?

        static let now = 1

        init(_ k: Kept, whole: Bool) {
            version = Self.now; self.whole = whole
            let s = Array(k.songs.values), l = Array(k.looks), d = k.dates.map(Array.init)
            folders = k.folders
            path = s.map(\.path); title = s.map(\.title); artist = s.map(\.artist); album = s.map(\.album); albumArtist = s.map(\.albumArtist)
            genre = s.map(\.genre); composer = s.map(\.composer); changed = s.map(\.changed); seconds = s.map(\.seconds)
            year = s.map(\.year); track = s.map(\.track); bpm = s.map(\.bpm); heard = s.map(\.heard)
            let f = Array(Set(s.compactMap(\.format))), number = Dictionary(uniqueKeysWithValues: zip(f, f.indices))
            formats = f; format = s.map { $0.format.flatMap { number[$0] } ?? -1 }
            lookID = l.map(\.key); hue = l.map(\.value.hue); light = l.map(\.value.light); things = l.map(\.value.things)
            dated = d?.map(\.key); date = d?.map(\.value)
        }

        /// Nil if the lists don't fit together: a damaged file.
        var kept: Kept? {
            let n = path.count
            guard [title, artist, album, albumArtist, genre, composer].allSatisfy({ $0.count == n }), [changed.count, seconds.count, year.count, track.count, bpm.count, heard.count].allSatisfy({ $0 == n }),
                  format.map({ $0.count == n }) ?? true, hue.count == lookID.count, light.count == lookID.count, things.map({ $0.count == lookID.count }) ?? true, dated?.count == date?.count else { return nil }
            var k = Kept(); k.folders = folders
            let formats = formats ?? [], format = format
            k.songs = Dictionary(path.indices.map { i in
                (path[i], LibrarySong(path: path[i], changed: changed[i], title: title[i], artist: artist[i], album: album[i], albumArtist: albumArtist[i], genre: genre[i], composer: composer[i],
                                      year: year[i], track: track[i], seconds: seconds[i], bpm: bpm[i], heard: heard[i],
                                      format: format.flatMap { formats.indices.contains($0[i]) ? formats[$0[i]] : nil }))
            }) { $1 }
            k.looks = Dictionary(lookID.indices.map { (lookID[$0], Look(hue: hue[$0], light: light[$0], things: things?[$0])) }) { $1 }
            if let dated, let date { k.dates = Dictionary(zip(dated, date)) { $1 } }
            return k
        }
    }
    private var kept = Kept(), saved = Kept()
    private let file: URL
    private var copy: URL { file.deletingPathExtension().appendingPathExtension("before.json") }   // the index as the last version left it, should this one spoil it
    private enum Before { case copy, aside }
    private var before: Before?   // what to do with the file there before the first save: keep it beside the new one, or, if it can't be read, move it out of the way
    private var work: Task<Void, Never>?, shown = Date.distantPast

    /// What was found before shows at once and is taken to be right. Only after `wait`, with the player long open, are the
    /// folders that changed since read, quietly.
    init(file: URL = .applicationSupportDirectory.appending(path: "ETA Library/library.json"), wait: Duration = .seconds(15)) {
        self.file = file
        func open(_ u: URL) -> Columns? { (try? Data(contentsOf: u)).flatMap { try? JSONDecoder().decode(Columns.self, from: $0) } }
        if let c = open(file), let k = c.kept {
            kept = k; saved = k; whole = c.whole == true
            if c.version != Columns.now { before = .copy }
        } else {
            if FileManager.default.fileExists(atPath: file.path) { before = .aside }
            if let k = open(copy)?.kept { kept = k }   // not `saved`: the first look saves it
            // In ETA Player 1.2.6 it was index.json, with an object for each song. Left as it is: that version can't read the new one, and would start anew over it.
            else if let d = try? Data(contentsOf: file.deletingLastPathComponent().appending(path: "index.json")), let k = try? JSONDecoder().decode(Kept.self, from: d) { kept = k }
        }
        folders = kept.folders
        albums = Album.gather(kept.current, looks: kept.looks)
        if !folders.isEmpty { work = Task { try? await Task.sleep(for: wait); if !Task.isCancelled { await look() } } }
    }

    func add(_ urls: [URL]) {
        for p in urls.map(Self.real) where !kept.folders.contains(where: { $0 == p || Self.inside(p, $0) }) {
            kept.folders.removeAll { Self.inside($0, p) }   // now part of the new one
            kept.folders.append(p)
        }
        scan()
    }

    /// What was read from its songs is kept: added again, they show at once, and only changed files are read.
    func remove(_ folder: String) { kept.folders.removeAll { $0 == folder }; scan() }

    /// Reads the folders where something was added, deleted or renamed. `everyFile` also finds files that were only written
    /// to, such as by some tag editors; `again` reads every tag, cover and tempo anew.
    func scan(everyFile: Bool = false, again: Bool = false) {
        if everyFile || again { kept.dates = nil }
        folders = kept.folders
        if again { for k in kept.songs.keys { kept.songs[k]?.changed = -1 }; kept.looks = [:] }   // songs that can't be reached now stay as they are
        let before = work
        before?.cancel(); filling?.cancel()   // it starts again after this
        work = Task { await before?.value; if !Task.isCancelled { await look() } }
    }

    func done() async { while let w = work { await w.value; if w == work { break } }; while let n = filling { await n.value; if n == filling { return } } }

    /// The songs in the player's queue while it plays, else nil. The neural engine leaves the covers of other albums for later then.
    var playing: Set<String>? { didSet { if playing != oldValue { Things.only(playing); if looked { fill() } } } }
    private var filling: Task<Void, Never>?, looked = false
    private var whole = false   // see Columns
    /// The albums on screen: they get what they lack first.
    var near: [Album.ID] = []

    /// What songs and covers lack that were read by an older ETA Player, or while music played. One album after the other, each file opened once, and while music plays only those in the queue.
    private func fill() {
        if whole { return }
        let last = filling
        last?.cancel()
        filling = Task { [look] in
            await last?.value
            @MainActor func lacks(_ a: Album) -> Bool { a.songs.contains { kept.songs[$0.path]?.format == nil } || a.look != nil && kept.looks[a.id].map { $0.things == nil } == true }
            var left = albums.filter { a in lacks(a) && playing.map { q in a.songs.contains { q.contains($0.path) } } ?? true }.map(\.id)
            let all = Dictionary(albums.map { ($0.id, $0) }) { a, _ in a }, many = left.count
            var todo = Set(left), away = missing, saved = Date() - 9, told = Date.distantPast, some = false
            left.reverse()   // from the end is quick
            // `saved`: what is on screen shows after a second, the rest every ten
            while !Task.isCancelled, let id = near.first(where: todo.contains) ?? left.popLast() {
                guard todo.remove(id) != nil, let a = all[id], !away.contains(where: { Self.inside(a.songs[0].path, $0) }) else { continue }
                if told.timeIntervalSinceNow < -0.5 { doing = "Updating library, \((many - todo.count).formatted()) of \(many.formatted())"; told = Date() }
                let new = a.songs.filter { $0.format == nil }.map(\.url), first = a.look != nil && a.look?.things == nil ? a.songs[0].url : nil
                let got = await within(patience) { await onThread {
                    let h = first.flatMap { $0.pathExtension.lowercased() == "flac" ? FLACHeader($0, picture: true) : nil }
                    return (new.map { ($0.path, $0 == first && h != nil ? h!.format : SoundFormat.read($0)) }, first.map { u in look(u, h) ?? (FileManager.default.isReadableFile(atPath: u.path) ? Look(light: -1, things: []) : nil) })
                } }
                guard let (formats, l) = got else { away += kept.folders.filter { Self.inside(a.songs[0].path, $0) }; continue }   // it hung: the others in its folder at the next start
                for case let (p, f?) in formats where kept.songs[p]?.format == nil { kept.songs[p]?.format = f; some = true }
                if let l = l ?? nil, l.things != nil, kept.looks[id] != nil {   // all of it: if it isn't the cover that was there, its colour is another too
                    if l.light < 0 { kept.looks[id]?.things = [] } else { kept.looks[id] = l }   // below 0: there is no picture any more, and none to look for again
                    some = true
                }
                if saved.timeIntervalSinceNow < -10, some { await show(); await save(); saved = Date(); some = false }
            }
            if some { await show() }
            whole = !Task.isCancelled && !albums.contains { lacks($0) }
            if some || whole { await save() }   // whole: anew in this version's form, even if little was missing
            if !Task.isCancelled { doing = nil }
        }
    }

    /// The real path, not a link's: the songs are found under it, and are looked for there while the folder is away.
    nonisolated static func real(_ u: URL) -> String { realpath(u.path, nil).map { defer { free($0) }; return String(cString: $0) } ?? u.path }
    nonisolated static func inside(_ path: String, _ folder: String) -> Bool { path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/") }

    private func look() async {
        if kept.dates == nil { doing = "Looking for music…" }   // else it is a moment's work, and mostly for nothing
        if kept.folders != saved.folders { await show(); await save() }   // the player may be closed before anything is read
        await lookThrough()
        if kept != saved { await show(); await save() }
        if !Task.isCancelled { doing = nil; looked = true; fill() }
    }

    private func lookThrough() async {
        let old = kept.dates ?? [:], every = kept.dates == nil, had = kept.looks
        var dates: [String: Double] = [:], listed: Set<String> = []
        var gone: [String] = [], unlisted: [String] = [], found: Set<String> = []
        for d in kept.folders.filter({ old[$0] == nil }) + kept.folders.filter({ old[$0] != nil }) {   // what was just added first
            do {
                let f = try await read(d)
                found.formUnion(f.files); listed.formUnion(f.listed); dates.merge(f.dates) { $1 }
                if !f.unlisted.isEmpty { gone.append(d); unlisted += f.unlisted }
                if !f.listed.isEmpty { await show() }   // the next folder can take long: a NAS that is off
            } catch {
                if Task.isCancelled { return }
                gone.append(d); unlisted.append(d)
                dates.merge(old.filter { $0.key == d || Self.inside($0.key, d) }) { $1 }
            }
        }
        missing = gone
        if listed.isEmpty, dates == old { return }   // as it was
        whole = false
        let folders = kept.folders
        kept.songs = kept.songs.filter { s in found.contains(s.key) || unlisted.contains { Self.inside(s.key, $0) } || !folders.contains { Self.inside(s.key, $0) } }   // a NAS that is off keeps its songs
        kept.dates = kept.dates?.filter { dates[$0.key] != nil }   // with their songs, or a folder that comes back would count as known

        let all = await gathered(), songs = kept.songs, ids = await Task.detached { Set(songs.values.map(\.albumID)) }.value
        kept.looks = kept.looks.filter { ids.contains($0.key) }
        let here = { (a: Album) in !gone.contains { Self.inside(a.songs[0].path, $0) } }
        // When its folder changed, and with `everyFile`, an album gets another look: its cover may be new, or gone. Not if it was read just now, or its folder was only added again.
        let again = all.filter { a in here(a) && a.songs.contains { listed.contains($0.folder) && (a.look == nil || had[a.id] != nil && (every || old[$0.folder] != nil)) } }
        await each(again, "Looking at covers", limit: patience, { [look] a in await onThread { let u = a.songs[0].url, l = look(u, nil); return (l, l != nil || FileManager.default.isReadableFile(atPath: u.path)) } }) { a, seen in
            if let (l, read) = seen, read { self.kept.looks[a.id] = l } else { dates[a.songs[0].folder] = -1 }   // it hung, or the NAS went off: next time
        }

        // ponytail: three songs speak for an album without tempo tags; all of them if that ever sorts badly.
        let quiet = all.filter { $0.bpm == nil && here($0) }.flatMap { $0.songs.prefix(3) }.filter { !$0.heard }
        await each(quiet, "Listening for tempo", limit: 4 * patience, { [hear] s -> (Double?, Bool) in   // a minute of a large file, over Wi-Fi
            let t = await hear(s.url, s.seconds)
            if t != nil { return (t, true) }
            return (nil, await onThread { FileManager.default.isReadableFile(atPath: s.path) })
        }) { s, heard in
            if let (t, read) = heard, read { self.kept.songs[s.path]?.heard = true; self.kept.songs[s.path]?.bpm = t } else { dates[s.folder] = -1 }   // it hung, or the NAS went off: next time
        }
        if !Task.isCancelled { kept.dates = dates }   // only now is everything in them known
    }

    /// Reads what is new or changed in a folder. An album's cover comes with its first song, so that both show at once.
    private func read(_ dir: String) async throws -> FolderScan<Read>.Found {
        enum News { case read([Read], Int, Int), end(FolderScan<Read>.Found) }
        let covers = Claims(kept.looks.keys), songs = kept.songs, dates = kept.dates ?? [:], patience = patience, look = look
        let (news, send) = AsyncThrowingStream.makeStream(of: News.self)
        Thread.detachNewThread {   // of its own: it waits all the time
            let scan = FolderScan(dir, kinds: LibrarySong.kinds, known: songs.filter { Self.inside($0.key, dir) }.mapValues(\.changed), dates: dates, patience: patience) { Read($0, $1, covers, patience / 2) { look($0, nil) } }
            send.onTermination = { _ in scan.stop() }
            do { send.yield(.end(try scan.run { send.yield(.read($0, $1, $2)) })); send.finish() } catch { send.finish(throwing: error) }
        }
        var pause = 0.0, saved = Date()
        for try await n in news {
            switch n {
            case .end(let f): return f
            case .read(let new, let n, let all):
                whole = false
                for r in new { kept.songs[r.song.path] = r.song; if let l = r.look { kept.looks[r.song.albumID] = l } }
                guard -shown.timeIntervalSinceNow > pause else { continue }
                doing = "Reading songs: \(n.formatted()) of \(all.formatted())"
                let t = Date()
                await show()
                pause = max(0.5, -4 * t.timeIntervalSinceNow)   // a large library takes longer to show: less often then
                if saved.timeIntervalSinceNow < -3 { await save(); saved = Date() }
            }
        }
        throw CancellationError()
    }

    /// Four at a time, so that a NAS keeps up. Shows and saves what there is every few seconds. `got` has nil for one that took
    /// longer than `limit` seconds. After four of those the NAS counts as gone, and what is left gets nil untried.
    private func each<T: Sendable, R: Sendable>(_ items: [T], _ what: String, limit: Double, _ job: @escaping @Sendable (T) async -> R, got: (T, R?) -> Void) async {
        guard !items.isEmpty, !Task.isCancelled else { return }
        await withTaskGroup(of: (T, R?).self) { g in
            var next = items.makeIterator(), n = 0, hung = 0
            for _ in 0..<4 { if let i = next.next() { g.addTask(priority: .utility) { (i, await within(limit) { await job(i) }) } } }
            for await (i, r) in g {
                if Task.isCancelled { break }   // a job cut short may be wrong: not kept
                got(i, r); n += 1
                if case .none = r { hung += 1 }
                if hung == 4 { while let i = next.next() { got(i, nil) } }
                if shown.timeIntervalSinceNow < -3 { doing = "\(what): \(n) of \(items.count)"; await show(); await save() }
                if let i = next.next() { g.addTask(priority: .utility) { (i, await within(limit) { await job(i) }) } }
            }
        }
    }

    // Both away from the main thread: with 50,000 songs each takes about a second. ponytail: always all albums; only the changed ones if that is ever too slow.
    private func gathered() async -> [Album] {
        let k = kept
        return await Task.detached { Album.gather(k.current, looks: k.looks) }.value
    }
    private func show() async { albums = await gathered(); shown = Date() }

    /// One after the other: the first one has to do something with the old file.
    private func save() async {
        let last = saving, t = Task { await last?.value; await write() }
        saving = t
        await t.value
    }
    private var saving: Task<Void, Never>?

    private func write() async {
        let k = kept, file = file, copy = copy, before = before, whole = whole
        do {
            try await Task.detached {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                switch before {
                case .copy:   // in one step, so that there always is one
                    let new = copy.appendingPathExtension("new")
                    try? FileManager.default.removeItem(at: new)
                    try FileManager.default.copyItem(at: file, to: new)
                    if rename(new.path, copy.path) != 0 { throw CocoaError(.fileWriteUnknown) }
                case .aside: try FileManager.default.moveItem(at: file, to: file.deletingPathExtension().appendingPathExtension("damaged \(Int(Date().timeIntervalSince1970)).json"))
                case nil: break
                }
                try JSONEncoder().encode(Columns(k, whole: whole)).write(to: file, options: .atomic)
            }.value
            saved = k; self.before = nil
        } catch { NSLog("ETA Library: can't save the index: \(error.localizedDescription)") }
    }
}

/// A song as FolderScan's threads read it, and its album's cover if no other song brought that yet.
private struct Read: Sendable {
    let song: LibrarySong
    var look: Look?

    /// Nil if the file can't be opened. Blocks the thread it is on, but for the cover no longer than `limit` seconds: the song counts without it.
    init?(_ url: URL, _ changed: Double, _ covers: Claims, _ limit: Double, _ cover: @escaping @Sendable (URL) -> Look?) {
        let (first, more) = LibrarySong.start(url, changed)
        guard first.seconds > 0 || FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        song = more ? Self.wait { var s = first; await s.readRest(); return s } : first
        if covers.claim(song.albumID) {
            let box = Box<Look?>(), done = DispatchSemaphore(value: 0), t = Thread { box.it = autoreleasepool { cover(url) }; done.signal() }
            t.qualityOfService = Thread.current.qualityOfService   // someone may be waiting for the first albums
            t.start()
            if done.wait(timeout: .now() + limit) == .success { look = box.it ?? nil }
        }
    }

    private static func wait<T>(_ job: @escaping @Sendable () async -> T) -> T {
        let box = Box<T>(), done = DispatchSemaphore(value: 0)
        Task.detached { box.it = await job(); done.signal() }
        done.wait()
        return box.it!
    }

    /// What the song's cover looks like: the one in the file, else the picture in its folder. Blocks the thread it is on.
    /// `read`: its header with the picture, if someone has it already.
    static func look(_ url: URL, _ read: FLACHeader? = nil) -> Look? {
        guard let h = read ?? (url.pathExtension.lowercased() == "flac" ? FLACHeader(url, picture: true) : nil) else {
            return wait { await Cover.large(url)?.cgImage(forProposedRect: nil, context: nil, hints: nil) }.map { Look.of($0, url) }   // not `of`: that may have the old one
        }
        if let d = h.picture, let i = small(CGImageSourceCreateWithData(d as CFData, nil)) { return Look.of(i, url) }
        let dir = url.deletingLastPathComponent()   // the same names as in Cover.swift
        return ["cover.jpg", "cover.png", "folder.jpg", "folder.png", "front.jpg"].lazy.compactMap { small(CGImageSourceCreateWithURL(dir.appendingPathComponent($0) as CFURL, nil)) }.first.map { Look.of($0, url) }
    }

    /// Nil for more than 50 million pixels: some pictures of a few MB need gigabytes to open.
    private static func small(_ s: CGImageSource?) -> CGImage? {
        guard let s, let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any], let w = p[kCGImagePropertyPixelWidth] as? Double, let h = p[kCGImagePropertyPixelHeight] as? Double,
              w * h <= 50e6 else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 300] as CFDictionary)
    }
}

private final class Box<T>: @unchecked Sendable { var it: T? }

private final class Claims: @unchecked Sendable {
    private let lock = NSLock()
    private var taken: Set<String>
    init(_ taken: some Sequence<String>) { self.taken = Set(taken) }
    func claim(_ id: String) -> Bool { lock.withLock { taken.insert(id).inserted } }
}
