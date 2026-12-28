// Albums with the same cover are one album. SPDX-License-Identifier: MIT
import Foundation

extension LibrarySong {
    var plainName: String { Search.plain(title) + "\n" + Search.plain(artist) }
    /// The same type, sample rate and bits, and as long.
    func alike(_ s: LibrarySong) -> Bool { format == s.format && format?.kind.isEmpty == false && abs(seconds - s.seconds) <= 2 }
    func same(as s: LibrarySong) -> Bool { alike(s) && plainName == s.plainName }
}

extension Album {
    /// The song here that a copy of it stands behind. Each disc may have an "Intro": the one with the same disc and number first.
    func twin(of s: LibrarySong) -> LibrarySong? {
        let same = songs.filter { $0.same(as: s) }
        return same.first { $0.track == s.track && eta_disc_number($0.album) == eta_disc_number(s.album) } ?? same.first
    }

    /// With each song once: of copies in the same folder, with the same number, the one with the most kbit/s. The files aren't touched.
    var once: Album {
        var keep: [LibrarySong] = []
        for s in songs {   // by folder and number, so copies stand together
            let near = s.track == nil ? [] : keep.indices.reversed().prefix { keep[$0].track == s.track && keep[$0].folder == s.folder }
            if let i = near.first(where: { keep[$0].same(as: s) }) { if s.kbps ?? 0 > keep[i].kbps ?? 0 { keep[i] = s } } else { keep.append(s) }
        }
        if keep.count == songs.count { return self }
        var a = Album(id: id, songs: keep, look: look, sorted: true)
        a.face = pictured   // the look is that of this song
        return a
    }

    /// These songs and those of the same version: an album in DSD and in FLAC has two, and plays one of them.
    func version(of i: Int) -> Range<Int> { (versions.last { $0 <= i } ?? 0)..<(versions.first { $0 > i } ?? songs.count) }

    /// What stands above the version that begins with this song: its format, and its name if another one has the same format.
    func heading(_ i: Int) -> String {
        func of(_ s: LibrarySong) -> String { s.format.map { $0.label + ($0.bits == 1 || $0.kind.isEmpty ? "" : " · " + $0.kind) } ?? "" }
        let f = of(songs[i])
        return versions.contains { $0 != i && of(songs[$0]) == f } && !songs[i].album.isEmpty ? [f, songs[i].album].filter { !$0.isEmpty }.joined(separator: " · ") : f
    }

    /// The albums with those of the same cover put together, and for each album's ID that of the one it is in now.
    /// Only of the same artist or with the same title: a shop's logo on everything must not make one album of it all.
    static func together(_ all: [Album], away: (Album) -> Bool = { _ in false }) -> (albums: [Album], home: [ID: ID]) {
        let all = all.map(\.once)
        var text: [CChar] = [], at: [Int] = [], spots: [UInt8] = [], small: [Int?] = []
        for a in all {
            for s in [Search.plain(a.title), a.artist == "Various Artists" ? "" : Search.plain(a.artist), a.id] { at.append(text.count); text += s.utf8CString }
            let s = a.look?.small.flatMap { $0.count == ETA_SPOTS ? $0 : nil }
            small.append(s.map { _ in spots.count }); spots += s ?? Data()
        }
        var root = [Int32](repeating: 0, count: all.count)
        text.withUnsafeBufferPointer { t in spots.withUnsafeBufferPointer { p in
            let c = all.indices.map { i in
                eta_cover(title: t.baseAddress! + at[3 * i], artist: t.baseAddress! + at[3 * i + 1], id: t.baseAddress! + at[3 * i + 2], small: small[i].map { p.baseAddress! + $0 }, hue: all[i].look?.hue ?? -1, light: all[i].look?.light ?? 0, seen: all[i].look != nil, gone: small[i] == nil && all[i].look?.small != nil)
            }
            _ = eta_together(c, Int32(all.count), &root)   // LibraryCore.c, for ETA Player on Windows too
        } }
        var home: [ID: ID] = [:], albums: [Album] = []
        for parts in Dictionary(grouping: all.indices, by: { root[$0] }).values {
            let a = parts.count == 1 ? all[parts[0]] : one(parts.map { all[$0] }, away)
            albums.append(a)
            for p in parts { home[all[p].id] = a.id }
        }
        return (albums, home)
    }

    private static func one(_ parts: [Album], _ away: (Album) -> Bool) -> Album {
        // What can be played now and is best comes first, then the most songs: "Deluxe" before the plain one.
        let parts = parts.map { (away: away($0) ? 1 : 0, a: $0) }.sorted { ($0.away, -$0.a.worth, -$0.a.songs.count, $0.a.id) < ($1.away, -$1.a.worth, -$1.a.songs.count, $1.a.id) }.map(\.a)
        // Songs that are there already in the same type, sample rate and bits stay out; the files aren't touched.
        var there: [String: [(song: LibrarySong, album: String)]] = [:], versions: [(names: Set<String>, parts: [(disc: Int32, songs: [LibrarySong])])] = []
        for p in parts {
            let album = Search.plain(p.title), disc = eta_disc_number(p.title)
            let new = p.songs.map { ($0.plainName, $0) }.filter { n, s in !(there[n] ?? []).contains { o, title in
                o.alike(s) && (eta_begins(title, album) || eta_begins(album, title))   // not "(Mono)" and "(Stereo)"
            } }
            if new.isEmpty { continue }
            for (n, s) in new { there[n, default: []].append((s, album)) }
            // The same songs in another format are another version; other songs belong to the first: a compilation kept in a folder for each artist, or disc 2.
            if let i = versions.firstIndex(where: { v in new.filter { v.names.contains($0.0) }.count * 2 < new.count }) { versions[i].names.formUnion(new.map(\.0)); versions[i].parts.append((disc, new.map(\.1))) }
            else { versions.append((Set(new.map(\.0)), [(disc, new.map(\.1))])) }
        }
        var songs: [LibrarySong] = [], starts: [Int] = []
        for v in versions {
            starts.append(songs.count)
            for (_, parts) in Dictionary(grouping: v.parts, by: \.disc).sorted(by: { $0.key < $1.key }) {   // disc 1 first; without a number before them
                let all = parts.flatMap(\.songs), tracks = Set(all.compactMap(\.track))
                songs += parts.count > 1 && tracks.count == all.count ? all.sorted { $0.track! < $1.track! } : parts.sorted { $0.songs[0].path.localizedStandardCompare($1.songs[0].path) == .orderedAscending }.flatMap(\.songs)
            }
        }
        var a = Album(id: parts[0].id, songs: songs, look: parts[0].look, sorted: true)
        if a.look == nil, let p = parts.first(where: { $0.look != nil }) { a.look = p.look; a.face = p.pictured }
        else { a.face = parts[0].pictured }
        a.versions = starts
        if Set(parts.map(\.title)).count > 1 { a.title = String(decoding: a.title.utf8.prefix(eta_without_disc(a.title)), as: UTF8.self) }   // "The Wall (Disc 1)" and its others are "The Wall"
        return a
    }
}
