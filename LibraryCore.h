/* The library's innermost loops, in C: what runs for every song at every key pressed. Library.swift calls them and has the slow way for
 * what they hand back: text that isn't ASCII, and unusual paths. No allocation, no globals: any thread.
 * Below that the library's rules, for ETA Player on the Mac and on Windows alike (Albums.swift, SameCover.swift; eta-player's windows/library.c): what is
 * decided here is the same in both. tests/answers.txt has what comes out of it. SPDX-License-Identifier: MIT */
#ifndef LIBRARY_CORE_H
#define LIBRARY_CORE_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* n bytes of text in small letters to `out`, which has room for them. False: not ASCII, and `out` is of no use. */
bool eta_fold(const uint8_t *_Nullable text, size_t n, uint8_t *_Nullable out);

/* Is `word` in the text, byte for byte? An empty word is in every text. */
bool eta_find(const uint8_t *_Nullable text, size_t n, const uint8_t *_Nullable word, size_t m);

/* The same for a text that isn't folded yet; the word is. 1: yes, 0: no, -1: not ASCII, or too long to say. */
int eta_find_folded(const uint8_t *_Nullable text, size_t n, const uint8_t *_Nullable word, size_t m);

/* Is something at most `typos` letters away from `word` in the text? A letter wrong, missing or too many is one. The word: ASCII, 1 to 64 letters. */
bool eta_near(const uint8_t *_Nullable text, size_t n, const uint8_t *_Nullable word, size_t m, int typos);

/* For each of `count` words, one after the other in `text` from starts[i] to starts[i + 1]: how many letters it is away from having `word` in it, 3 for
 * more than 2. The word as for eta_near; WordList.swift has the same for the graphics chip. */
void eta_words_away(const uint8_t *_Nonnull text, const uint32_t *_Nonnull starts, size_t count, const uint8_t *_Nonnull word, size_t m, uint8_t *_Nonnull out);

/* Where the last / of a plain absolute path is. -1: not one ("", "a/b", "/a/", "/a//b"). */
ptrdiff_t eta_slash(const uint8_t *_Nullable path, size_t n);

/* Is this the name of a box's folder: "CD 1", "disc_02 (live)"? 1: yes, 0: no, -1: not ASCII. */
int eta_disc(const uint8_t *_Nullable name, size_t n);

/* ---- the rules. Text ends with a 0; "plain": without capitals and accents, as each system does that ---- */
#ifdef __clang__
#pragma clang assume_nonnull begin
#endif

/* The orders. Colour: round the wheel, then slow to fast. Tempo: shelves of 10 BPM, each round the Camelot wheel, then by colour where no key is known. Key:
 * round that wheel, each slow to fast. Genre: A to Z, each by colour. Format: the best first, each by artist, then year. Both: by genre, each by format.
 * What isn't known comes last. Windows keeps these numbers in its settings. */
enum { ETA_COLOUR, ETA_TEMPO, ETA_GENRE, ETA_FORMAT, ETA_BOTH, ETA_KEY };
typedef struct {
    const char *artist, *title, *id, *genre;   /* genre: plain, "" for none */
    double bpm, worth, place;   /* bpm 0: not known; place: eta_place, INFINITY without a cover */
    int key, year;              /* key below 0, year 0: not known */
} eta_sortable;
int eta_compare(int order, const eta_sortable *a, const eta_sortable *b);   /* below 0: a comes first. 0 only for the same id */

double eta_place(double hue, double light);   /* a cover's: red first, round the colour wheel; then those without colour (hue below 0), light to dark */
int eta_key_place(int key);                   /* on the Camelot wheel: 0 is 1A, 1 is 1B, 23 is 12B. Keys: 0 is C major, 11 B major, 12 C minor, 23 B minor */

/* A search, plain, cut into its terms: "miles blue", artist:"miles davis" title: album: genre: composer: cover: year:1950-1960 bpm:>140 color:blue format:dsd */
enum { ETA_WORD, ETA_THING, ETA_SOUND, ETA_TITLE, ETA_ALBUM, ETA_SONG_GENRE, ETA_COMPOSER, ETA_ARTIST, ETA_BPM, ETA_YEAR, ETA_COLOURED, ETA_TERMS = 32 };
typedef struct {
    int kind;
    char word[128];   /* what to look for; ETA_COLOURED: the colour, or its first letters */
    char alt[128];    /* ETA_COLOURED: also this word in the text, unless empty */
    double lo, hi;    /* ETA_BPM, ETA_YEAR: from and to */
} eta_term;
int eta_terms(const char *query, eta_term *out);   /* room for ETA_TERMS; how many there are */

/* Covers that are the same: for each of n albums in root[] the number of one of those it belongs together with, the same for all of them, or its own.
 * Only of the same artist or with the same title: a shop's logo on everything must not make one album of it all. False: no memory. */
enum { ETA_SPOTS = 12 * 12 * 3 };
typedef struct {
    const char *title, *artist, *id;     /* plain; artist "" for various ones */
    const uint8_t *_Nullable small;      /* 12 x 12 spots of red, green and blue; NULL: not known */
    double hue, light;
    bool seen;                           /* there is a cover */
} eta_cover;
bool eta_together(const eta_cover *all, int n, int *root);

/* "kind of blue (legacy edition)" begins with "kind of blue", but "volume 10" not with "volume 1". Both plain. */
bool eta_begins(const char *longer, const char *shorter);

/* How many bytes of "The Wall (Disc 1)" are left without the disc: 8. All of them if there is none, or nothing else. */
size_t eta_without_disc(const char *title);

#ifdef __clang__
#pragma clang assume_nonnull end
#endif
#endif
