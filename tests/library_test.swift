// Scans the albums of make_music.sh, then searches and sorts them. SPDX-License-Identifier: MIT
import CoreGraphics
import Foundation

@MainActor func check(_ ok: Bool, _ what: String) { print(ok ? "ok   " : "FAIL ", what); if !ok { failed = true } }
@MainActor var failed = false

@main struct Test {
    @MainActor static func main() async throws {
        let music = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL, index = FileManager.default.temporaryDirectory.appending(path: "library-test-\(getpid()).json")
        defer { try? FileManager.default.removeItem(at: index) }
        let l = MusicLibrary(file: index)
        let link = FileManager.default.temporaryDirectory.appending(path: "library-test-link-\(getpid())")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: music)
        defer { try? FileManager.default.removeItem(at: link) }
        l.add([link]); await l.done()   // through a link, as some keep their music
        func album(_ t: String) -> Album { l.albums.first { $0.title == t }! }
        for a in Order.tempo.sort(l.albums) { print("     ", a.title, "|", a.artist, "|", a.bpm ?? 0, a.heard ? "heard" : "tag", "|", a.look?.name ?? "-", "|", a.songs.count) }

        check(l.albums.count == 6, "six albums: two CDs of a box are one")
        check(album("Box").songs.count == 2 && album("Box").artist == "The Box", "the box has both songs and its album artist")
        check(abs((album("Blue One").bpm ?? 0) - 124) < 2 && album("Blue One").heard, "hears 124 BPM")
        check(abs((album("Red").bpm ?? 0) - 90) < 2, "hears 90 BPM, next to a file that isn't music")
        check(album("Tagged").bpm == 172 && !album("Tagged").heard, "a FLAC's BPM tag counts before what it hears")
        check(album("Aiff").bpm == 133, "an AIFF's BPM tag")
        var drone: [Double?] = []   // many times: macOS's reader never gives quite the same samples
        for _ in 0..<20 { drone.append(await Tempo.of(music.appending(path: "Drone/01.wav"), seconds: 40)) }
        check(album("Drone").bpm == nil && drone.allSatisfy { $0 == nil }, "no tempo without a beat, 20 times")
        check(album("Blue One").look?.name == "Blue" && album("Red").look?.name == "Red" && album("Tagged").look?.name == "Green", "the covers' colours")

        func find(_ q: String) -> Set<String> { let s = Search(q); return Set(l.albums.filter { !s.songs(in: $0).isEmpty }.map(\.title)) }
        check(find("bjork first") == ["Blue One"], "every word, in any field, without accents")
        check(Search("second").songs(in: album("Blue One")).map(\.title) == ["Second"], "only the songs that fit")
        check(find("bjork nothing").isEmpty, "no album when a word is missing")
        check(find("color:blue") == ["Blue One"] && find("colour:RED") == ["Red"], "by colour")
        check(find("bpm:120-130") == ["Blue One"] && find("bpm:>150") == ["Tagged"] && find("bpm:<95") == ["Red"], "by tempo")
        check(find("year:1990-1999") == ["Blue One"] && find("year:1997 genre:electro") == ["Blue One"], "by year and genre")
        check(find("artist:\"the box\"") == ["Box"], "quotes keep words together")
        check(find("bpm:").count == 6 && find("bpm:x").count == 6 && find("").count == 6, "an unfinished field hides nothing")

        let t = Order.tempo.sort(l.albums).map(\.title), c = Order.colour.sort(l.albums).map(\.title)
        check(t.first == "Red" && t.suffix(2) == ["Tagged", "Drone"], "by tempo, unknown last")
        check(Array(c.prefix(3)) == ["Red", "Tagged", "Blue One"], "by colour: red, green, blue, then none")
        func made(_ id: String, _ bpm: Double, _ hue: Double?) -> Album { var s = LibrarySong(path: "/\(id)/1", changed: 0); s.bpm = bpm; return Album(id: id, songs: [s], look: Look(hue: hue, light: 0.5)) }
        check(Order.both.sort([made("a", 121, 0.6), made("b", 128, 0.0), made("c", 131, 0.0), made("d", 125, nil)]).map(\.id) == ["b", "a", "d", "c"], "by both: colour within ten BPM")
        let c2 = CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 400, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c2.setFillColor(.white); c2.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        c2.setFillColor(CGColor(red: 0.8, green: 0.6, blue: 0.1, alpha: 1)); c2.fill(CGRect(x: 20, y: 20, width: 40, height: 15))
        check(Look.of(c2.makeImage()!).name == "White", "a white cover with a little gold is white")
        check(Look(hue: 0.99, light: 0).name == "Red", "red goes round the wheel")

        // What was found stays while a NAS is off, and goes when a file is deleted.
        let away = music.appendingPathExtension("off")
        try FileManager.default.moveItem(at: music, to: away)
        let again = MusicLibrary(file: index); await again.done()
        check(again.albums.count == 6 && again.missing == l.folders, "keeps the albums of a folder that is away")
        again.scan(again: true); await again.done()
        check(again.albums.count == 6, "also when everything is read again")
        try FileManager.default.moveItem(at: away, to: music)
        try FileManager.default.removeItem(at: music.appending(path: "Drone"))
        again.scan(); await again.done()
        check(again.albums.count == 5 && again.missing.isEmpty, "forgets a deleted album")
        again.remove(l.folders[0]); await again.done()
        check(again.albums.isEmpty, "forgets a removed folder")

        // A file that never answers holds up nobody else; when nearly all do, the folder counts as away.
        let many = music.appendingPathExtension("many")
        try? FileManager.default.removeItem(at: many)
        try FileManager.default.createDirectory(at: many, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: many) }
        for i in 0..<200 { try Data().write(to: many.appending(path: "\(i).wav")) }
        func timed(_ hangs: @escaping @Sendable (Int) -> Bool) async -> (read: Int, found: Int?, seconds: Double) {
            await Task.detached {
                let s = FolderScan(many.path, kinds: ["wav"], known: [:], patience: 0.5, workers: 8) { u, _ -> Int? in
                    let n = Int(u.deletingPathExtension().lastPathComponent)!
                    Thread.sleep(forTimeInterval: hangs(n) ? 20 : 0.02); return n
                }
                var read = 0; let t = Date(), f = try? s.run { new, _, _ in read += new.count }
                return (read, f?.files.count, -t.timeIntervalSinceNow)
            }.value
        }
        let all = await timed { _ in false }, two = await timed { $0 == 3 || $0 == 7 }, half = await timed { $0 >= 100 }
        check(all.read == 200 && all.seconds < 2, "reads side by side: 4 s of waiting in \(all.seconds) s")
        check(two.read == 198 && two.found == 200 && two.seconds < 4, "goes on without two files that hang")
        check(half.found == nil && half.seconds < 8, "gives up when nearly everything hangs")

        let flac = try Data(contentsOf: music.appending(path: "Blue/01.flac")), cut = many.appending(path: "cut.flac")
        for n in Array(0..<300) + [1000, 5000] { try flac.prefix(n).write(to: cut); _ = FLACHeader(cut, picture: true) }
        for i in 0..<400 { var d = flac.prefix(9000); d[4 + i] = 255; try d.write(to: cut); _ = FLACHeader(cut, picture: true) }
        check(true, "damaged FLAC files do no harm")
        if failed { exit(1) }
    }
}
