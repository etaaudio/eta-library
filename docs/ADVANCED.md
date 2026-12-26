# ETA Library: advanced

[Back to the simple page](../README.md)

The music library for ETA's players: your albums as a row of covers to flick through, sorted by tempo, by color, by both or by genre, with a
search that looks through every tag.

**Status (2026-12-25):** new. Part of [ETA Player](https://github.com/etaaudio/ETA) on the Mac from its next version on; also runs as a small app of its own.

```
eta-library ─▶ ETA Player
```

## Try it

`make && open "build/ETA Library.app"` on macOS 14 or later, with Xcode or its Command Line Tools. Add a folder, on the Mac or a NAS.
This app plays through macOS, so not bit-perfect.

## Order

*   **Tempo**: slow to fast. From the BPM tags; an album without any is listened to, three songs of it, and shows "≈". Such a guess
    can be half or double the tempo you would tap.
*   **Color**: round the color wheel by the cover's strongest color, then white, grey and black covers.
*   **Tempo + Color**: shelves of 10 BPM, each by color.
*   **Genre**: A to Z, each by artist. From the genre tags: the one most of the album's songs have, and the first of "Jazz; Fusion".
    "Hip-Hop" and "hip hop" are one genre. Albums without the tag come last.

The strip below the covers is the whole library: each line has its cover's color, and is higher the faster the album is.
Click it to go there. Drag along it to show only those albums, with the covers following the cursor; drag again, or click ✕, to show all of them.
In the Genre order, the genre you are in is lit.

## Search

Every word must be in the song's title, artist, album, genre, composer, year or file name; capitals and accents don't matter.
Fields narrow it down: `artist:"miles davis"` `title:` `album:` `genre:` `composer:` `year:1959` `year:1970-1979` `bpm:118-126` `bpm:>140`
`color:blue` (red, orange, yellow, green, cyan, blue, purple, pink, white, grey, black).

## Reading a NAS

Albums show with their covers while the folder is still being read. Many files are read at once, and one that doesn't answer for
30 seconds is left for the next time. When the NAS is off or stops answering, everything found before stays. The thumbnails, recycle
bins and snapshots that Synology and QNAP keep in a share are left out.

## Opening it again

What was found before shows at once, and is taken to be there. 15 seconds later it looks quietly for differences: only folders where
something was added, deleted or renamed since are read. Some tag editors write into a file without its folder changing: *Look for Changed Files* in the folder menu finds those,
and looks at every album's cover again.

A folder removed from the library keeps what was read from its songs in the index: added again, they show at once, and only changed files are read.
The player hears of it with `LibraryView(library:play:removed:)`, and can take the songs off its playlist. The music itself is never copied or deleted.

## Not yet

DSD files have no tempo or length here: macOS can't decode them, and their BPM tags aren't read.

## For programmers

`Library.swift` (reading, search, order), `LibraryCore.c` (its innermost loops, in C), `FolderScan.swift` (many files at once), `FLACHeader.swift` (tags and cover), `Tempo.swift` (listening) and `CoverFlow.swift` (the view), to compile into the player:

```swift
@StateObject var library = MusicLibrary()
LibraryView(library: library) { urls, first in /* play urls, starting with number first */ }
```

Compile `LibraryCore.c` with any C compiler and link it, and give Swift its header: `swiftc -import-objc-header LibraryCore.h` (in Xcode,
include it in the bridging header). The `Makefile` here does both.

They need ETA Player's `Cover.swift`, `CoverHue.swift` and `DSDTags.swift`. `from-eta/` has unchanged copies from ETA `5b5de83` for this
repo's own app and tests; a player that has them leaves these out. `make test` needs ffmpeg; `make core-test` tests the C alone, on Linux too.
`python3 tests/many_albums.py <new folder>` makes 1,000 albums to flick through.

MIT, see `LICENSE`.
