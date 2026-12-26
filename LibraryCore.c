/* See LibraryCore.h. SPDX-License-Identifier: MIT */
#ifndef __clang__
#define _Nullable
#endif
#include "LibraryCore.h"
#include <string.h>

typedef uint8_t v16 __attribute__((vector_size(16)));   /* one NEON or SSE register */

static uint8_t small(uint8_t c) { return (uint8_t)(c + ((uint8_t)(c - 'A') < 26) * 32); }

bool eta_fold(const uint8_t *text, size_t n, uint8_t *out)   /* no early way out: the compiler does 16 or more at once */
{
    uint8_t all = 0;
    for (size_t i = 0; i < n; i++) { all |= text[i]; out[i] = small(text[i]); }
    return all < 128;
}

/* Sixteen places at a time: where the word's first and last byte both fit, the rest is compared. */
bool eta_find(const uint8_t *text, size_t n, const uint8_t *word, size_t m)
{
    if (!m) return true;
    if (m > n) return false;
    size_t i = 0, places = n - m + 1;
    const v16 first = word[0] - (v16){ 0 }, last = word[m - 1] - (v16){ 0 };
    for (; i + 16 <= places; i += 16) {
        v16 a, b;
        memcpy(&a, text + i, 16);
        memcpy(&b, text + i + m - 1, 16);
        v16 fits = (v16)((a == first) & (b == last));
        uint64_t any[2];
        memcpy(any, &fits, 16);
        if (!(any[0] | any[1])) continue;
        for (size_t k = 0; k < 16; k++) if (fits[k] && !memcmp(text + i + k, word, m)) return true;
    }
    for (; i < places; i++) if (text[i] == word[0] && !memcmp(text + i, word, m)) return true;
    return false;
}

int eta_find_folded(const uint8_t *text, size_t n, const uint8_t *word, size_t m)
{
    uint8_t folded[1024];
    if (n > sizeof folded || !eta_fold(text, n, folded)) return -1;
    return eta_find(folded, n, word, m);
}

ptrdiff_t eta_slash(const uint8_t *path, size_t n)
{
    if (!n || path[0] != '/' || path[n - 1] == '/') return -1;
    ptrdiff_t at = 0;
    for (size_t i = 1; i < n; i++) if (path[i] == '/') {
        if (path[i - 1] == '/') return -1;
        at = (ptrdiff_t)i;
    }
    return at;
}

/* ^(cd|dis[ck])[ _-]*\d+\b */
int eta_disc(const uint8_t *name, size_t n)
{
    size_t i = 0;
    for (size_t k = 0; k < n; k++) if (name[k] > 127) return -1;
    if (n >= 2 && small(name[0]) == 'c' && small(name[1]) == 'd') i = 2;
    else if (n >= 4 && small(name[0]) == 'd' && small(name[1]) == 'i' && small(name[2]) == 's' && (small(name[3]) == 'c' || small(name[3]) == 'k')) i = 4;
    else return 0;
    while (i < n && (name[i] == ' ' || name[i] == '_' || name[i] == '-')) i++;
    size_t digits = i;
    while (i < n && name[i] >= '0' && name[i] <= '9') i++;
    if (i == digits) return 0;
    return i == n || !((small(name[i]) >= 'a' && small(name[i]) <= 'z') || name[i] == '_');
}
