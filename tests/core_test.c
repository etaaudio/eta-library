/* LibraryCore.c against slow, simple versions of the same, with made-up texts. Each text is a block of exactly its size, so that
 * AddressSanitizer sees a read past it. SPDX-License-Identifier: MIT */
#include "../LibraryCore.c"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>

static uint32_t r = 1;
static uint32_t any(uint32_t n) { r = r * 1664525u + 1013904223u; return (r >> 8) % n; }
static uint8_t *made(size_t n, const char *of, size_t k) { uint8_t *b = malloc(n ? n : 1); for (size_t i = 0; i < n; i++) b[i] = (uint8_t)of[any((uint32_t)k)]; return b; }

static bool find(const uint8_t *t, size_t n, const uint8_t *w, size_t m)
{
    for (size_t i = 0; i + m <= n; i++) { size_t k = 0; while (k < m && t[i + k] == w[k]) k++; if (k == m) return true; }
    return false;
}
#define S(s) (const uint8_t *)s, sizeof s - 1

/* The slow way: the whole table. */
static bool near(const uint8_t *t, size_t n, const uint8_t *w, size_t m, int typos)
{
    int d[65] = { 0 };
    for (size_t i = 0; i <= m; i++) d[i] = (int)i;
    bool yes = d[m] <= typos;
    for (size_t k = 0; k < n; k++) {
        int corner = d[0];
        for (size_t i = 1; i <= m; i++) {
            int best = corner + (t[k] != w[i - 1]);
            corner = d[i];
            if (d[i] + 1 < best) best = d[i] + 1;
            if (d[i - 1] + 1 < best) best = d[i - 1] + 1;
            d[i] = best;
        }
        yes |= d[m] <= typos;
    }
    return yes;
}

int main(void)
{
    unsigned hits = 0;
    for (int i = 0; i < 1000000; i++) {
        size_t n = any(80), m = any(i % 8 ? 6 : 40);
        uint8_t *t = made(n, "abABz[@\xc3", i % 5 ? 4 : 8), *w = made(m, "ab", 2), *low = malloc(n ? n : 1), *out = malloc(n ? n : 1);
        bool ascii = true;
        for (size_t k = 0; k < n; k++) { ascii &= t[k] < 128; low[k] = t[k] >= 'A' && t[k] <= 'Z' ? t[k] + 32 : t[k]; }
        assert(eta_fold(t, n, out) == ascii && !memcmp(out, low, ascii ? n : 0));
        assert(eta_find(t, n, w, m) == find(t, n, w, m));
        assert(eta_find_folded(t, n, w, m) == (ascii ? find(low, n, w, m) : -1));
        hits += find(low, n, w, m);
        free(t); free(w); free(low); free(out);
    }
    assert(hits > 1000);
    for (int c = 0; c < 256; c++) { uint8_t b = (uint8_t)c, o; assert(eta_fold(&b, 1, &o) == (c < 128) && o == (c >= 'A' && c <= 'Z' ? c + 32 : c)); }
    uint8_t *big = made(1025, "a", 1);
    assert(eta_find_folded(big, 1025, S("a")) == -1 && eta_find_folded(big, 1024, S("a")) == 1);
    free(big);
    assert(eta_fold(NULL, 0, NULL) && eta_find(NULL, 0, NULL, 0) && !eta_find(NULL, 0, S("a")) && eta_slash(NULL, 0) == -1 && !eta_disc(NULL, 0));

    for (int i = 0; i < 200000; i++) {
        size_t n = any(60), m = 1 + any(i % 4 ? 9 : 64);
        int k = (int)any(3);
        uint8_t *t = made(n, "abcd\xc3", 5), *w = made(m, "abcd", 4);
        assert(eta_near(t, n, w, m, k) == near(t, n, w, m, k));
        free(t); free(w);
    }
    assert(eta_near(S("vlvet"), S("velvet"), 1) && !eta_near(S("vlvt"), S("velvet"), 1) && !eta_near(S("a"), S(""), 1) && !eta_near(S("\xc3\xa9"), S("\xc3\xa9"), 0));

    assert(eta_slash(S("/a/bc/d")) == 5 && eta_slash(S("/a")) == 0);
    assert(eta_slash(S("/")) == -1 && eta_slash(S("a/b")) == -1 && eta_slash(S("/a/")) == -1 && eta_slash(S("/a//b")) == -1 && eta_slash(S("//a")) == -1);

    static const char *yes[] = { "CD 1", "cd1", "Disc 2", "DISK_-03", "cd 12 (live)", "CD1.5", "disc 1-2" };
    static const char *not[] = { "CD", "CD x", "CD 1a", "CD 12_3", "Discs 1", "cde1", "dis1", "c", "di", "A CD 1", "" };
    for (size_t i = 0; i < sizeof yes / sizeof *yes; i++) assert(eta_disc((const uint8_t *)yes[i], strlen(yes[i])) == 1);
    for (size_t i = 0; i < sizeof not / sizeof *not; i++) assert(eta_disc((const uint8_t *)not[i], strlen(not[i])) == 0);
    assert(eta_disc(S("CD 1 \xc3\xa9")) == -1);
    for (int i = 0; i < 100000; i++) { size_t n = any(12); uint8_t *t = made(n, "cdisk 1_-/\xc3", 12); eta_disc(t, n); eta_slash(t, n); free(t); }
    {   /* the rules */
        eta_term q[ETA_TERMS];
        assert(eta_terms("miles  blue", q) == 2 && !q[0].kind && !strcmp(q[0].word, "miles") && q[1].kind == ETA_COLOURED && !strcmp(q[1].word, "blue") && !strcmp(q[1].alt, "blue"));
        assert(eta_terms("artist:\"miles davis\" gray color:bl color:gray color:sky", q) == 5 && q[0].kind == ETA_ARTIST && !strcmp(q[0].word, "miles davis") && !strcmp(q[1].word, "grey") && !strcmp(q[1].alt, "gray"));
        assert(!strcmp(q[2].word, "bl") && !q[2].alt[0] && !strcmp(q[3].word, "grey") && !strcmp(q[4].alt, "sky"));
        assert(eta_terms("bpm: year:nan bpm:<nan bpm:x year:1950-1960 bpm:120 tempo:>140 bpm:118- x:y", q) == 5);
        assert(q[0].lo == 1950 && q[0].hi == 1960 && q[1].lo == 118 && q[1].hi == 122 && q[2].lo > 140 && q[2].hi == INFINITY && q[3].lo == 118 && q[3].hi == 118 && !strcmp(q[4].word, "x:y"));
        assert(eta_begins("kind of blue (legacy)", "kind of blue") && eta_begins("a", "a") && !eta_begins("volume 10", "volume 1") && !eta_begins("a", "ab"));
        assert(eta_without_disc("The Wall (Disc 1)") == 8 && eta_without_disc("The Wall, CD two of 3") == 8 && eta_without_disc("Disc 1") == 6 && eta_without_disc("ABCD 1") == 6 && eta_without_disc("Discovery") == 9);
        for (int k = 0, was = 0; k < 24; k++) { was |= 1 << eta_key_place(k); assert(k < 23 || was == (1 << 24) - 1); }
        for (int k = 0; k < 200000; k++) {   /* anything typed: never past its end, and no more terms than fit */
            char w[600];
            size_t n = any(sizeof w);
            for (size_t i = 0; i < n; i++) w[i] = "\"\"  ::<>-0129abcdeilmoprtuy\xE2\x80\x9C\xC2\xA0"[any(33)];
            char *b = malloc(n + 1); memcpy(b, w, n); b[n] = 0;
            assert(eta_terms(b, q) <= ETA_TERMS && eta_without_disc(b) <= n);
            free(b);
        }
        {   /* covers: the same in another size with a longer title; one that differs a little; a copy without its picture; one whose picture is gone */
            uint8_t p[4][ETA_SPOTS];
            for (int i = 0; i < ETA_SPOTS; i++) { p[0][i] = (uint8_t)any(200); p[1][i] = p[0][i] + 25; p[2][i] = p[0][i] + (i == 7) * 9; p[3][i] = (uint8_t)any(200); }
            eta_cover c[] = { { "blue", "miles", "a", p[0], -1, .5, true, false }, { "blue (deluxe)", "miles", "b", p[1], -1, .5, true, false }, { "green", "miles", "c", p[2], -1, .5, true, false }, { "blue", "miles", "d", NULL, 0, 0, false, false },
                              { "blue", "miles", "e", NULL, -1, .5, true, true }, { "blue", "", "f", p[3], -1, .5, true, false }, { "red", "", "g", p[0], -1, .5, true, false } };
            int r[7];
            assert(eta_together(c, 7, r) && r[1] == r[0] && r[3] == r[0]);
            for (int i = 0; i < 7; i++) for (int k = 0; k < i; k++) assert((r[i] == r[k]) == ((i == 1 && k == 0) || (i == 3 && k < 2)));
        }
        eta_momentum m = { 0 };
        double far = 0;
        for (int i = 0; i < 20; i++) far += eta_scroll(&m, 1, i * 0.1);
        assert(far == 20 && eta_scroll(&m, 10, 2) == 20 && eta_scroll(&m, -1, 2.1) == -1 && eta_scroll(&m, 200, 2.2) == 2000 && eta_scroll(&m, 1, 9) == 1);
        /* the order is one: never a before b and b before a, and what is smaller than the smaller one is the smallest */
        static const char *const W[] = { "", "a", "b", "c" };
        for (int o = 0; o <= ETA_KEY; o++) for (int k = 0; k < 40000; k++) {
            eta_sortable x[3];
            for (int i = 0; i < 3; i++) x[i] = (eta_sortable){ W[any(3)], W[any(3)], W[1 + i], W[any(3)], any(3) * 63, any(3), any(4) ? any(5) / 9.0 : INFINITY, (int)any(5) - 1, any(3) ? 1950 + (int)any(3) : 0 };
#define L(i, j) (eta_compare(o, &x[i], &x[j]) < 0)
            assert(L(0, 1) != L(1, 0) && !eta_compare(o, x, x) && !(L(0, 1) && L(1, 2) && L(2, 0)) && !(L(1, 0) && L(2, 1) && L(0, 2)));
        }
    }
    puts("LibraryCore: ok");
    return 0;
}
