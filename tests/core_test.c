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
    puts("LibraryCore: ok");
    return 0;
}
