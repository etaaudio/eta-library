// Songs, albums, and how they are searched and sorted: nothing here reads a music file. SPDX-License-Identifier: MIT
//
// The innermost loops are in LibraryCore.c.
import Foundation

struct LibrarySong: Codable, Hashable, Identifiable {
    var path: String, changed: Double
    var title = "", artist = "", album = "", albumArtist = "", genre = "", composer = ""
    var year: Int?, track: Int?, seconds = 0.0
    var bpm: Double?, heard = false   // heard: the tempo comes from listening (Tempo.swift), not from a tag
    var format: SoundFormat?   // nil: read before ETA Player had it
    var key: Int?   // the musical key, heard: 0 is C major, 11 B major, 12 C minor, 23 B minor; -1: none found; nil: not listened for yet
    var id: String { path }
    var url: URL { URL(fileURLWithPath: path, isDirectory: false) }   // told, or it asks the NAS
}

/// What a cover looks like. No hue: black, white or grey.
struct Look: Codable, Hashable {
    var hue: Double?
    var light: Double
    var things: [String]? = []   // what is on it, such as "hat"; nil: not looked for yet, see Things
    var small: Data?   // the cover as 12 x 12 spots of red, green and blue, to know it again (SameCover.swift); nil: read before ETA Player had it
}

struct Album: Identifiable, Hashable {
    let id: String
    var title: String, artist: String, songs: [LibrarySong], look: Look?
    var bpm: Double?, heard = false
    var key: Int?   // the one most of its songs have, as in LibrarySong
    var genre = "", genreID = ""   // the ID is for shelves: "Hip-Hop", "hip hop" and "HipHop" stand together
    var format = "", kind = "", section = "", worth = -1.0   // "96 kHz / 24-bit", "FLAC", "96 kHz"; see SoundFormat
    var text: [String] = []   // for each song, what a search looks through

    var face: URL?   // the song with its cover, if that isn't the first
    var versions = [0]   // where each begins in `songs`; more than one: the same songs in several formats, see SameCover.swift

    init(id: String, songs: [LibrarySong], look: Look?, sorted: Bool = false) {
        self.id = id; self.look = look
        self.songs = sorted ? songs : songs.map { (key: ($0.folder, $0.track ?? 0, $0.path), song: $0) }.sorted { $0.key < $1.key }.map(\.song)
        let s = self.songs[0], artists = Set(songs.map(\.artist))
        title = s.album.isEmpty ? s.url.deletingLastPathComponent().lastPathComponent : s.album
        artist = !s.albumArtist.isEmpty ? s.albumArtist : artists.count == 1 ? s.artist : "Various Artists"
        // The middle song's tempo. Tags count before what was heard.
        let tagged = songs.filter { !$0.heard }.compactMap(\.bpm).sorted(), all = songs.compactMap(\.bpm).sorted()
        heard = tagged.isEmpty && !all.isEmpty
        bpm = (tagged.isEmpty ? all : tagged).middle
        let keys = self.songs.compactMap(\.key).filter { $0 >= 0 }, often = Dictionary(keys.map { ($0, 1) }, uniquingKeysWith: +)
        key = keys.first { often[$0] == often.values.max() }
        // The genre most of its songs have; of "Jazz; Fusion" the first.
        let genres = self.songs.compactMap { $0.genre.split(separator: ";").lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } }.map { ($0, Self.genreID($0)) }
        let count = Dictionary(genres.map { ($0.1, 1) }, uniquingKeysWith: +)
        if let most = count.values.max(), let g = genres.first(where: { count[$0.1] == most }) { (genre, genreID) = g }
        // The format most of its songs have; of two as frequent, the better one.
        func most(_ f: [SoundFormat], _ k: (SoundFormat) -> String) -> [SoundFormat] { Dictionary(grouping: f, by: k).values.max { ($0.count, $0[0].worth) < ($1.count, $1[0].worth) } ?? [] }
        if let f = self.songs[0].format, self.songs.allSatisfy({ $0.format == f }) { if !f.section.isEmpty { (format, kind, section, worth) = (f.label, f.kind, f.section, f.worth) } } else   // nearly always, and quicker
        if let f = most(most(most(self.songs.compactMap(\.format).filter { !$0.label.isEmpty }, \.section), \.kind), \.label).first { (format, kind, section, worth) = (f.label, f.kind, f.section, f.worth) }
        var known: [String: String] = [:]   // most songs of an album share these
        func plain(_ s: String) -> String { if let p = known[s] { return p }; let p = Search.plain(s); known[s] = p; return p }
        text = self.songs.map { [Search.plain($0.title), plain($0.artist), plain($0.album), plain($0.albumArtist), plain($0.genre), plain($0.composer), $0.year.map(String.init) ?? "", Search.plain($0.name)].joined(separator: "\n") }
    }

    /// The song to ask Cover for its picture, the first one. That keeps what it found for each URL until the player quits: with the look in it, a changed cover is a new one.
    var cover: URL { look.flatMap { URL(string: "#\($0.hue ?? -1),\($0.light)", relativeTo: pictured)?.absoluteURL } ?? pictured }
    var pictured: URL { face ?? songs[0].url }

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
            return count { a in Set(a.songs.compactMap(\.format).flatMap { [$0.quality, $0.kind] }).filter { SoundFormat.rank($0) < .infinity && (v.isEmpty || SoundFormat(kind: $0).fits(v)) }.map { ($0, $0, $0.lowercased()) } }.sorted { SoundFormat.rank($0.label) < SoundFormat.rank($1.label) }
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

/// The musical keys as DJs number them: neighbours on this wheel go well together. 8A is A minor, 8B C major.
enum Camelot {
    static func place(_ key: Int) -> Int { ((key % 12 + (key < 12 ? 0 : 3)) * 7 + 7) % 12 * 2 + (key < 12 ? 1 : 0) }   // 0 is 1A, 1 is 1B, 23 is 12B
    static func name(_ key: Int) -> String { "\(place(key) / 2 + 1)\(key < 12 ? "B" : "A")" }
    static func tint(_ key: Int) -> SIMD3<Double> { (key < 12 ? major : minor)[place(key) / 2] }
    private static let major: [SIMD3<Double>] = [[0.55, 1.00, 0.82], [0.63, 1.00, 0.61], [0.71, 0.96, 0.46], [0.82, 0.81, 0.45], [0.94, 0.63, 0.47], [0.99, 0.50, 0.55], [0.94, 0.49, 0.69], [0.82, 0.49, 0.86], [0.70, 0.50, 0.99], [0.63, 0.62, 1.00], [0.55, 0.83, 0.99], [0.50, 0.99, 0.97]]
    private static let minor: [SIMD3<Double>] = [[0.71, 1.00, 0.88], [0.77, 1.00, 0.74], [0.82, 0.97, 0.66], [0.88, 0.89, 0.65], [0.96, 0.77, 0.67], [0.99, 0.69, 0.72], [0.96, 0.68, 0.80], [0.89, 0.68, 0.91], [0.82, 0.69, 0.98], [0.76, 0.77, 0.99], [0.71, 0.90, 0.99], [0.69, 0.99, 0.98]]
}

extension Look {
    static let names = ["red", "orange", "yellow", "green", "cyan", "blue", "purple", "pink", "white", "grey", "black"]
    static let samples = [0, 1, 2, 4, 6, 7.5, 9, 10.5].map { Look(hue: $0 / 12, light: 0.5) } + [0.95, 0.5, 0.05].map { Look(hue: nil, light: $0) }   // in the same order

    /// Red first, round the colour wheel; then covers without colour, light to dark.
    var place: Double { hue.map { ($0 + 1.0 / 24).truncatingRemainder(dividingBy: 1) } ?? 2 - light }
    var name: String {
        guard let hue else { return light > 0.7 ? "White" : light < 0.25 ? "Black" : "Grey" }
        return ["Red", "Orange", "Yellow", "Green", "Green", "Green", "Cyan", "Blue", "Blue", "Purple", "Pink", "Pink"][Int((hue + 1.0 / 24) * 12) % 12]
    }
}

enum Order: String, CaseIterable, Identifiable {
    case tempo = "Tempo", colour = "Color", key = "Key", genre = "Genre", format = "Format", both = "Genre + Format"
    var id: Self { self }

    /// What stands together, for the orders that have as much room for each shelf as for the next.
    func shelfID(_ a: Album) -> String? { self == .genre || self == .both ? a.genreID : self == .format ? a.section : self == .tempo ? a.bpm.map { String(Int($0 / 10)) } ?? "" : self == .key ? a.key.map(Camelot.name) ?? "" : nil }

    var shelved: Bool { self != .colour }
    var rated: Bool { self == .format || self == .both }   // in the colours of the sample rates
    var keyed: Bool { self == .tempo || self == .key }   // the two halves of Tempo, both in the colours of the keys

    /// The shelf an album stands on.
    func shelf(_ a: Album) -> String {
        if self == .genre { return a.genre.isEmpty ? "No genre" : a.genre }
        if self == .format { return a.section.isEmpty ? "No format" : a.section }
        if self == .both { return Order.genre.shelf(a) + " · " + Order.format.shelf(a) }
        if self == .key { return a.key.map(Camelot.name) ?? "No key" }
        if self == .colour { return a.look?.name ?? "No cover" }
        return a.bpm.map { "\(Int($0 / 10) * 10)–\(Int($0 / 10) * 10 + 9) BPM" } ?? "No tempo"
    }

    /// Tempo: shelves of 10 BPM, each round the Camelot wheel, then by colour where no key is known. Key: round the wheel, each slow to fast. Genre: A to Z, each by colour. Format: DSD, then lossless, the highest sample rate first, then by type, then by bits, each by artist, then year. Both: by genre, each by format. What isn't known comes last.
    func sort(_ albums: [Album]) -> [Album] {
        if self == .both { return Order.format.sort(albums).enumerated().sorted { ($0.element.genreID.isEmpty ? 1 : 0, $0.element.genreID, $0.offset) < ($1.element.genreID.isEmpty ? 1 : 0, $1.element.genreID, $1.offset) }.map(\.element) }
        func key(_ a: Album) -> (Double, Double, String, String, String, String) {
            if self == .genre { return (a.genreID.isEmpty ? 1 : 0, 0, a.genreID, String(format: "%.4f", a.look?.place ?? 9) + a.artist, a.title, a.id) }   // each by colour
            if self == .format { return (-a.worth, 0, a.format, a.artist, String(format: "%05d", a.songs.compactMap(\.year).min() ?? 99999) + a.title, a.id) }
            let t = a.bpm ?? .infinity, c = a.look?.place ?? .infinity
            if self == .key { return (a.key.map { Double(Camelot.place($0)) } ?? .infinity, t, "", a.artist, a.title, a.id) }
            let k = self == .tempo ? ((t / 10).rounded(.down), a.key.map { Double(Camelot.place($0)) + min(t, 999) / 1000 } ?? 100 + c) : (c, t)
            return (k.0, k.1, "", a.artist, a.title, a.id)
        }
        return albums.map { (key($0), $0) }.sorted { $0.0 < $1.0 }.map(\.1)
    }
}

/// Scrolling far goes faster: the first 20 albums as the fingers go, then more and more, up to ten times as fast. A rest of half a second or turning back starts anew.
struct Momentum {
    private var gone = 0.0, last = -Double.infinity   // albums at the fingers' own pace; when

    /// How far to go for a scroll of `d` albums, `now` in seconds.
    mutating func step(_ d: Double, now: Double) -> Double {
        if now - last > 0.5 || d * gone < 0 { gone = 0 }
        gone += d; last = now
        return d * min(max(1 + (abs(gone) - 20) / 10, 1), 10)
    }
}

/// Where the albums are on the slab below the covers, from 0 to 1. Each has the same share, so a colour, a genre, a format or 10 BPM is as long as the part of the albums that have it, and nothing is empty.
struct Strip {
    let at: [Double]   // for each album, in order
    let shelves: [Range<Int>]   // the albums of each genre, format or 10 BPM

    init(_ row: [Album], _ order: Order) {
        at = row.indices.map { (Double($0) + 0.5) / Double(row.count) }
        let id = row.map { order.shelfID($0) }
        var parts: [Range<Int>] = [], from = 0
        if order.shelved { for i in row.indices where i + 1 == row.count || id[i + 1] != id[i] { parts.append(from..<i + 1); from = i + 1 } }
        shelves = parts
    }

    /// Where the row is with this place in the middle: 2.5 is between the third and the fourth album.
    func place(_ x: Double) -> Double { min(max(x * Double(at.count) - 0.5, 0), Double(max(at.count - 1, 0))) }
    func album(_ x: Double) -> Int { Int(place(x).rounded()) }
    func stretch(_ a: Double, _ b: Double) -> ClosedRange<Int> { album(min(a, b))...album(max(a, b)) }
}
