// Albums with the same cover are one album. SPDX-License-Identifier: MIT
import Foundation

extension Look {
    static let across = 12

    /// The most that two small covers differ in any one spot, or nil if it is more than `limit`. The same cover in another size or quality
    /// stays within 30, different covers are above 130; but those with only a few small words changed can be as near as 0 to 17.
    static func apart(_ a: Data, _ b: Data, _ limit: Int) -> Int? {
        guard a.count == across * across * 3, b.count == a.count else { return nil }
        return a.withUnsafeBytes { a in b.withUnsafeBytes { b in
            var most = 0
            for i in a.indices { most = max(most, abs(Int(a[i]) - Int(b[i]))); if most > limit { return nil } }
            return most
        } }
    }
}

extension Album {
    /// These songs and those of the same version: an album in DSD and in FLAC has two, and plays one of them.
    func version(of i: Int) -> Range<Int> { (versions.last { $0 <= i } ?? 0)..<(versions.first { $0 > i } ?? songs.count) }

    /// The albums with those of the same cover put together, and for each album's ID that of the one it is in now.
    /// Only of the same artist or with the same title: a shop's logo on everything must not make one album of it all.
    static func together(_ all: [Album], away: (Album) -> Bool = { _ in false }) -> (albums: [Album], home: [ID: ID]) {
        var into = Array(all.indices)
        func root(_ i: Int) -> Int { var i = i; while into[i] != i { i = into[i] }; return i }
        let titles = all.map { Search.plain($0.title) }
        var near: [String: [Int]] = [:]
        for (i, a) in all.enumerated() where a.look?.small?.isEmpty == false {
            near["t" + titles[i], default: []].append(i)
            let who = Search.plain(a.artist)
            if !who.isEmpty, a.artist != "Various Artists" { near["a" + who, default: []].append(i) }
        }
        for group in near.values where group.count > 1 {
            var firsts: [Int] = []
            for i in group.sorted(by: { (titles[$0].count, all[$0].id) < (titles[$1].count, all[$1].id) }) {
                if let f = firsts.first(where: { Look.apart(all[$0].look!.small!, all[i].look!.small!, begins(titles[i], titles[$0]) ? 32 : 3) != nil }) { into[root(i)] = root(f) } else { firsts.append(i) }
            }
        }
        var home: [ID: ID] = [:], albums: [Album] = []
        for parts in Dictionary(grouping: all.indices, by: root).values {
            let a = parts.count == 1 ? all[parts[0]] : one(parts.map { all[$0] }, away)
            albums.append(a)
            for p in parts { home[all[p].id] = a.id }
        }
        return (albums, home)
    }

    /// "Kind of Blue (Legacy Edition)" begins with "Kind of Blue", but "Volume 10" not with "Volume 1".
    private static func begins(_ long: String, _ short: String) -> Bool { long.hasPrefix(short) && !(long.dropFirst(short.count).first.map { $0.isLetter || $0.isNumber } ?? false) }

    private static func one(_ parts: [Album], _ away: (Album) -> Bool) -> Album {
        // What can be played now and is best comes first, then the most songs: "Deluxe" before the plain one.
        let parts = parts.map { (away: away($0) ? 1 : 0, a: $0) }.sorted { ($0.away, -$0.a.worth, -$0.a.songs.count, $0.a.id) < ($1.away, -$1.a.worth, -$1.a.songs.count, $1.a.id) }.map(\.a)
        func name(_ s: LibrarySong) -> String { Search.plain(s.title) + "\n" + Search.plain(s.artist) }
        // Songs that are there already in the same type, sample rate and bits stay out; the files aren't touched.
        var there: [String: [LibrarySong]] = [:], versions: [(names: Set<String>, parts: [[LibrarySong]])] = []
        for p in parts {
            let new = p.songs.map { (name($0), $0) }.filter { n, s in !(there[n] ?? []).contains { $0.format == s.format && s.format?.kind.isEmpty == false && abs($0.seconds - s.seconds) <= 2 } }
            if new.isEmpty { continue }
            for (n, s) in new { there[n, default: []].append(s) }
            // The same songs in another format are another version; other songs belong to the first: a compilation kept in a folder for each artist, or disc 2.
            if let i = versions.firstIndex(where: { v in new.filter { v.names.contains($0.0) }.count * 2 < new.count }) { versions[i].names.formUnion(new.map(\.0)); versions[i].parts.append(new.map(\.1)) }
            else { versions.append((Set(new.map(\.0)), [new.map(\.1)])) }
        }
        var songs: [LibrarySong] = [], starts: [Int] = []
        for v in versions {
            starts.append(songs.count)
            let all = v.parts.flatMap { $0 }, tracks = Set(all.compactMap(\.track))
            songs += v.parts.count > 1 && tracks.count == all.count ? all.sorted { $0.track! < $1.track! } : v.parts.sorted { $0[0].path.localizedStandardCompare($1[0].path) == .orderedAscending }.flatMap { $0 }
        }
        var a = Album(id: parts[0].id, songs: songs, look: parts[0].look, sorted: true)
        a.versions = starts
        return a
    }
}
