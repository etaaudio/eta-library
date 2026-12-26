/* The library's innermost loops, in C: what runs for every song at every key pressed. Library.swift calls them and has the slow way for
 * what they hand back: text that isn't ASCII, and unusual paths. No allocation, no globals: any thread. SPDX-License-Identifier: MIT */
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
#endif
