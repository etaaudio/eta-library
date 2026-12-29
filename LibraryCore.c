/* See LibraryCore.h. The one file to compile: the other two are part of it. SPDX-License-Identifier: MIT */
#define _FILE_OFFSET_BITS 64
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#ifndef __clang__
#define _Nullable
#define _Nonnull
#endif
#include "LibraryCore.h"
#include <ctype.h>
#include <math.h>
#include <stdlib.h>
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

/* Myers' bit-parallel edit distance (1999): one column of the table in two 64-bit words, whose first row is all zeros so that a match starts anywhere.
 * Stops as soon as it is as near as `enough`. */
static bool letters_of(const uint8_t *word, size_t m, uint64_t letters[128])
{
    if (!m || m > 64) return false;
    memset(letters, 0, 128 * sizeof *letters);
    for (size_t i = 0; i < m; i++) { if (word[i] > 127) return false; letters[word[i]] |= 1ull << i; }
    return true;
}

static int nearest(const uint8_t *text, size_t n, const uint64_t letters[128], size_t m, int enough)
{
    uint64_t up = ~0ull, down = 0;
    const uint64_t last = 1ull << (m - 1);
    int away = (int)m, best = away;
    for (size_t i = 0; i < n && best > enough; i++) {
        uint64_t eq = text[i] < 128 ? letters[text[i]] : 0, v = eq | down, h = (((eq & up) + up) ^ up) | eq;
        uint64_t right = down | ~(h | up), left = up & h;
        away += !!(right & last) - !!(left & last);
        if (away < best) best = away;
        right <<= 1;
        left <<= 1;
        up = left | ~(v | right);
        down = right & v;
    }
    return best;
}

bool eta_near(const uint8_t *text, size_t n, const uint8_t *word, size_t m, int typos)
{
    uint64_t letters[128];
    return letters_of(word, m, letters) && nearest(text, n, letters, m, typos) <= typos;
}

static bool gap(uint8_t c) { return c < 128 && !(c >= '0' && c <= '9') && !(c >= 'a' && c <= 'z'); }
int eta_name_fit(const uint8_t *name, size_t n, const uint8_t *typed, size_t m)
{
    if (!m || !n) return -1;
    if (n == m && !memcmp(name, typed, n)) return 0;
    if (m < 3) return -1;
    bool in = false;
    for (size_t i = 0; i + m <= n; i++) if (!memcmp(name + i, typed, m)) {
        if (!i) return 1;
        if (gap(name[i - 1])) return 2;
        in = true;
    }
    if (in) return 3;
    if (m >= 5 && m <= 64 && eta_near(name, n, typed, m, m < 8 ? 1 : 2)) return 4;
    bool at[256] = { false };   /* can the letters so far end here? */
    size_t letters = 0;
    if (n > sizeof at) return -1;
    for (size_t j = 0; j < m; j++) {
        if (typed[j] == ' ') continue;
        bool before = !letters, last = false, any = false;   /* before: they can end somewhere before i; last: right before it */
        for (size_t i = 0; i < n; i++) {
            bool was = at[i];
            at[i] = name[i] == typed[j] && (last || (before && (!i || gap(name[i - 1]))));
            any |= at[i];
            last = letters && was;
            before |= last;
        }
        if (!any) return -1;
        letters++;
    }
    return letters >= 3 ? 5 : -1;
}

void eta_words_away(const uint8_t *text, const uint32_t *starts, size_t count, const uint8_t *word, size_t m, uint8_t *out)
{
    uint64_t letters[128];
    bool can = letters_of(word, m, letters);
    for (size_t i = 0; i < count; i++) {
        int d = can ? nearest(text + starts[i], starts[i + 1] - starts[i], letters, m, 0) : 3;
        out[i] = (uint8_t)(d < 3 ? d : 3);
    }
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

/* ---- the rules ---- */

static bool digit(char c) { return c >= '0' && c <= '9'; }
static bool letter(char c) { return (small((uint8_t)c) >= 'a' && small((uint8_t)c) <= 'z') || digit(c); }

const char *eta_colour(double hue, double light)
{
    static const char *const N[] = { "Red", "Orange", "Yellow", "Green", "Green", "Green", "Cyan", "Blue", "Blue", "Purple", "Pink", "Pink" };
    return hue < 0 ? light > 0.7 ? "White" : light < 0.25 ? "Black" : "Grey" : N[(int)((hue + 1.0 / 24) * 12) % 12];
}
double eta_place(double hue, double light) { return hue >= 0 ? fmod(hue + 1.0 / 24, 1) : 2 - light; }
int eta_key_place(int k) { return ((k % 12 + (k < 12 ? 0 : 3)) * 7 + 7) % 12 * 2 + (k < 12); }

const char *eta_filed(const char *a) { return !strncmp(a, "the ", 4) && a[4] ? a + 4 : a; }
void eta_initial(const char *a, char *out)
{
    size_t n = 1;
    if ((uint8_t)*a < 0x80) out[0] = !*a ? 0 : *a >= 'a' && *a <= 'z' ? (char)(*a - 32) : '#';
    else for (out[0] = *a; n < 4 && ((uint8_t)a[n] & 0xC0) == 0x80; n++) out[n] = a[n];
    out[n] = 0;
}

static int cmp(double x, double y) { return (x > y) - (x < y); }
static int by_genre(const eta_sortable *a, const eta_sortable *b) { int c = !a->genre[0] - !b->genre[0]; return c ? c : strcmp(a->genre, b->genre); }
static int by_date(const eta_sortable *a, const eta_sortable *b) { return cmp(a->year ? a->year * 1e4 + a->day : INFINITY, b->year ? b->year * 1e4 + b->day : INFINITY); }
int eta_compare(int order, const eta_sortable *a, const eta_sortable *b)
{
    double ta = a->bpm > 0 ? a->bpm : INFINITY, tb = b->bpm > 0 ? b->bpm : INFINITY;
    int ka = a->key < 0 ? 24 : eta_key_place(a->key), kb = b->key < 0 ? 24 : eta_key_place(b->key), c = 0;
    switch (order) {
    case ETA_COLOUR: if (!(c = cmp(a->place, b->place))) c = cmp(ta, tb); break;
    case ETA_TEMPO: if (!(c = cmp(floor(ta / 10), floor(tb / 10))) && !(c = ka - kb)) c = a->key < 0 ? cmp(a->place, b->place) : cmp(ta, tb); break;
    case ETA_KEY: if (!(c = ka - kb)) c = cmp(ta, tb); break;
    case ETA_GENRE: if (!(c = by_genre(a, b))) c = cmp(round(a->place * 1e4), round(b->place * 1e4)); break;   /* nearly the same colour: by artist */
    case ETA_BOTH: if ((c = by_genre(a, b))) break; order = ETA_FORMAT;   /* fall through */
    case ETA_FORMAT: c = cmp(b->worth, a->worth); break;
    case ETA_BY_ARTIST: if (!(c = !a->filed[0] - !b->filed[0])) c = strcmp(a->filed, b->filed); break;
    case ETA_BY_DATE: c = by_date(a, b); break;
    }
    if (!c) c = strcmp(a->artist, b->artist);
    if (!c && order == ETA_FORMAT) c = cmp(a->year ? a->year : 99999, b->year ? b->year : 99999);
    if (!c && order == ETA_BY_ARTIST) c = by_date(a, b);
    if (!c) c = strcmp(a->title, b->title);
    return c ? c : strcmp(a->id, b->id);
}

enum { GAP = 14, LEAST = 60 };   /* between two names, and what one is cut down to at most */
void eta_labels(eta_label *all, int n, double length, int here)
{
    for (int i = 0; i < n; i++) all[i].shown = -1;   /* not looked at yet */
    for (;;) {
        eta_label *a = NULL;
        for (int i = 0; i < n; i++) {
            eta_label *b = &all[i];
            if (b->shown < 0 && (!a || b->end - b->start > a->end - a->start + 1e-6)) a = b;
        }
        if (!a) break;
        double whole = fmin(a->width, length), from = fmax(fmin(a->start, length - whole), 0), x = from, w;
        for (int i = 0; i < n; i++) if (all[i].shown > 0 && all[i].x <= x && all[i].x + all[i].shown + GAP > x + 1e-6) { x = all[i].x + all[i].shown + GAP; i = -1; }   /* a little to the right of one that reaches in here */
        w = x > fmax(from, (a->start + a->end) / 2) ? 0 : fmin(whole, length - x);
        for (int i = 0; i < n; i++) if (all[i].shown > 0 && all[i].x > x) w = fmin(w, all[i].x - GAP - x);
        a->x = x; a->shown = w >= whole || w >= LEAST ? w : 0;
    }
    if (here < 0 || here >= n) return;
    eta_label *a = &all[here];
    if (a->shown >= fmin(a->width, length)) return;
    a->shown = fmin(a->width, length); a->x = fmax(fmin(a->start, length - a->shown), 0);
    for (int i = 0; i < n; i++) if (i != here && all[i].x < a->x + a->shown + GAP && a->x < all[i].x + all[i].shown + GAP) {
        double left = a->x - GAP - all[i].x;
        all[i].shown = left >= LEAST ? left : 0;
    }
}

double eta_scroll(eta_momentum *m, double d, double now)
{
    if (now - m->last > 0.5 || d * m->gone < 0) m->gone = 0;
    m->gone += d; m->last = now;
    return d * fmin(fmax(1 + (fabs(m->gone) - 20) / 10, 1), 10);
}

/* A quote's length at p, straight or curly, or a space's, also the wide one and the one that doesn't break; 0: none. */
static size_t quote(const char *p) { return *p == '"' ? 1 : !strncmp(p, "\xE2\x80\x9C", 3) || !strncmp(p, "\xE2\x80\x9D", 3) ? 3 : 0; }
static size_t space(const char *p) { return *p == ' ' || (*p >= '\t' && *p <= '\r') ? 1 : !strncmp(p, "\xC2\xA0", 2) ? 2 : !strncmp(p, "\xE3\x80\x80", 3) ? 3 : 0; }
static void copy(char out[128], const char *s)
{
    size_t n = strlen(s);
    if (n > 127) for (n = 127; n && ((uint8_t)s[n] & 0xC0) == 0x80;) n--;   /* no half letter */
    memcpy(out, s, n); out[n] = 0;
}

static bool range(const char *s, double slack, double *lo, double *hi)
{
    char *e;
    bool less = *s == '<', more = *s == '>';
    if (!digit(s[less || more])) return false;   /* not "nan" either */
    double a = strtod(s + (less || more), &e), b = a;
    if (less || more) { *lo = less ? -INFINITY : nextafter(a, INFINITY); *hi = less ? nextafter(a, -INFINITY) : INFINITY; return !*e; }
    if (*e == '-') { if (digit(e[1])) b = strtod(e + 1, &e); else e++; slack = 0; }   /* "1950-": only 1950 until the other one is there */
    *lo = fmin(a, b) - slack; *hi = fmax(a, b) + slack;
    return !*e;
}

static const char *const COLOURS[] = { "red", "orange", "yellow", "green", "cyan", "blue", "purple", "pink", "white", "grey", "black" };
static int coloured(const char *w, size_t n)   /* 2: a colour; 1: the start of one */
{
    int is = 0;
    for (size_t i = 0; i < sizeof COLOURS / sizeof *COLOURS; i++) if (!strncmp(COLOURS[i], w, n) && (is = COLOURS[i][n] ? is ? is : 1 : 2) == 2) break;
    return is;
}

int eta_terms(const char *q, eta_term *out)
{
    static const struct { const char *name; int kind; } F[] = { { "artist:", ETA_ARTIST }, { "title:", ETA_TITLE }, { "album:", ETA_ALBUM }, { "genre:", ETA_SONG_GENRE }, { "composer:", ETA_COMPOSER },
        { "cover:", ETA_THING }, { "format:", ETA_SOUND }, { "bpm:", ETA_BPM }, { "tempo:", ETA_BPM }, { "year:", ETA_YEAR }, { "color:", ETA_COLOURED }, { "colour:", ETA_COLOURED } };
    int n = 0;
    while (*q && n < ETA_TERMS) {
        char w[512];
        size_t k = 0, l;
        for (bool in = false; *q; q += l) {   /* quotes keep words together */
            if ((l = quote(q))) { in = !in; continue; }
            if ((l = space(q)) && !in) { q += l; break; }
            if (!l) l = 1;
            if (k + l < sizeof w) { memcpy(w + k, q, l); k += l; }
        }
        w[k] = 0;
        if (!k) continue;
        eta_term *t = &out[n];
        memset(t, 0, sizeof *t);
        const char *v = w;
        if (n && out[n - 1].kind == ETA_SOUND && digit(out[n - 1].word[0]) && !strcmp(w, "khz")) continue;   /* format:44.1 kHz */
        for (size_t i = 0; i < sizeof F / sizeof *F && !t->kind; i++) if (!strncmp(w, F[i].name, strlen(F[i].name))) { t->kind = F[i].kind; v = w + strlen(F[i].name); }
        if (t->kind && !*v) continue;   /* a field that isn't finished yet ("bpm:") finds everything */
        copy(t->word, v);
        if ((t->kind == ETA_BPM && !range(v, 2, &t->lo, &t->hi)) || (t->kind == ETA_YEAR && !range(v, 0, &t->lo, &t->hi))) continue;   /* heard tempos are a little off */
        if (!t->kind || t->kind == ETA_COLOURED) {
            const char *c = strcmp(v, "gray") ? v : "grey";
            int is = coloured(c, strlen(c));
            if (t->kind || is == 2) { t->kind = ETA_COLOURED; if (is != 1) copy(t->alt, v); copy(t->word, c); }   /* half typed, only covers: "bl" is in too many words */
        }
        n++;
    }
    return n;
}

bool eta_begins(const char *l, const char *s)
{
    size_t n = strlen(s);
    if (strncmp(l, s, n)) return false;
    const uint8_t *c = (const uint8_t *)l + n;
    if (*c < 128) return !letter((char)*c);
    return (*c == 0xC2 && c[1] == 0xA0) || (*c == 0xE2 && c[1] == 0x80) || (*c == 0xE3 && c[1] == 0x80) || (*c == 0xEF && c[1] == 0xBC && c[2] < 0x90);   /* a space, a dash or a quote; a bracket as in Japanese */
}

/* The end of [\s,:-]*[(\[]?\b(cd|dis[ck])[ _-]*(\d+|one|two|three|four)( *of *\d+)?[)\]]?$: its number, or -1 */
static int disc_ends(const char *p)
{
    static const char *const N[] = { "one", "two", "three", "four" };
    char w[40];
    size_t n = strlen(p), i, k;
    int disc;
    if (n >= sizeof w) return -1;
    for (i = 0; i <= n; i++) w[i] = (char)small((uint8_t)p[i]);
    if (!strncmp(w, "cd", 2)) i = 2; else if (!strncmp(w, "disc", 4) || !strncmp(w, "disk", 4)) i = 4; else return -1;
    i += strspn(w + i, " _-");
    if ((k = strspn(w + i, "0123456789"))) { disc = k < 6 ? atoi(w + i) : 0; i += k; }   /* longer: a number, but no disc's */
    else { for (k = 0; k < 4 && strncmp(w + i, N[k], strlen(N[k])); k++) {} if (k == 4) return -1; i += strlen(N[k]); disc = (int)k + 1; }
    const char *of = w + i + strspn(w + i, " ");
    if (!strncmp(of, "of", 2)) { of += 2 + strspn(of + 2, " "); if ((k = strspn(of, "0123456789"))) i = (size_t)(of - w) + k; }
    if (w[i] == ')' || w[i] == ']') i++;
    return w[i] ? -1 : disc;
}
static size_t disc_at(const char *t, int *disc)   /* where it begins in a title */
{
    size_t n = strlen(t);
    for (size_t i = 0; i < n; i++) if (!(i && (letter(t[i - 1]) || t[i - 1] == '_' || (t[i - 1] & 0x80))) && (*disc = disc_ends(t + i)) >= 0) return i;
    *disc = 0;
    return n;
}
int eta_disc_number(const char *t) { int d; disc_at(t, &d); return d; }
size_t eta_without_disc(const char *t)
{
    int d;
    size_t n = strlen(t), i = disc_at(t, &d);
    if (i == n) return n;
    if (i && (t[i - 1] == '(' || t[i - 1] == '[')) i--;
    while (i && strchr(" \t,:-", t[i - 1])) i--;
    return i ? i : n;
}

/* The words of an edition; those that make it another recording or another part, whatever else is there; and those that say nothing by themselves. */
static bool word_in(const char *w, size_t n, const char *list)   /* " a b " */
{
    char s[20] = " ";
    if (!n || n > sizeof s - 3) return false;
    for (size_t i = 0; i < n; i++) s[i + 1] = (char)small((uint8_t)w[i]);
    s[n + 1] = ' '; s[n + 2] = 0;
    return strstr(list, s);
}
enum { NO_EDITION, SOME_NAME, EDITION };
static int edition(const char *s, size_t n, bool only)   /* only: every word must belong to it */
{
    static const char YES[] = " remaster remastered remasters mono stereo deluxe edition expanded anniversary bonus reissue reissued mfsl mofi sacd vinyl ";
    static const char NOT[] = " live demo demos acoustic instrumental instrumentals karaoke unplugged remix remixes remixed session sessions outtakes tribute covers disc disk cd vol volume part parts pt act ";
    static const char WITH[] = " digital digitally super original master version the and in st nd rd th ";
    bool yes = false, other = false, version = false;
    for (size_t i = 0; i < n;) {
        size_t k = i;
        while (k < n && (letter(s[k]) || (s[k] & 0x80))) k++;
        if (k == i) { i++; continue; }
        const char *w = s + i;
        size_t m = k - i, d = 0;
        i = k;
        while (d < m && digit(w[d])) d++;   /* "50th", "2009" */
        if (word_in(w, m, NOT)) return NO_EDITION;
        if (word_in(w, m, YES)) yes = true;
        else if (word_in(w, m, " version ")) version = true;
        else if (d < m && !word_in(w + d, m - d, WITH)) other = true;
    }
    return yes && !(only && other) ? EDITION : version ? NO_EDITION : SOME_NAME;
}
static size_t without(const char *t, int least)   /* SOME_NAME: also "(White Album)" */
{
    size_t all = strlen(t), n = all;
    for (;;) {
        while (n && t[n - 1] == ' ') n--;
        size_t i = n;
        if (n && (t[n - 1] == ')' || t[n - 1] == ']')) {
            int deep = 0;
            while (i) { i--; if (t[i] == ')' || t[i] == ']') deep++; else if ((t[i] == '(' || t[i] == '[') && !--deep) break; }
            if (deep || edition(t + i, n - i, false) < least) break;
        } else {
            while (i && !(t[i - 1] == '-' && i > 1 && t[i - 2] == ' ' && t[i] == ' ')) i--;
            if (!i || edition(t + i, n - i, true) != EDITION) break;
            i--;
        }
        while (i && t[i - 1] == ' ') i--;
        if (!i) break;
        n = i;
    }
    return n ? n : all;
}
size_t eta_without_edition(const char *t) { return without(t, EDITION); }

/* ponytail: each song with each other one, only for the album that is open; sort them first if every album is ever asked for at once */
eta_odd eta_odd_tracks(const int *track, const int *title, size_t n)
{
    bool disc[10] = { false };   /* 201 is there: 202 is the second of disc 2 */
    eta_odd high = { ETA_ODD_NOT, 0, 0 };
    if (n < 2) return high;
    for (size_t i = 0; i < n; i++) if (track[i] > 100 && track[i] < 1000 && track[i] % 100 == 1) disc[track[i] / 100] = true;
#define ON(i) (track[i] > 100 && track[i] < 1000 && track[i] % 100 && disc[track[i] / 100] ? track[i] % 100 : track[i])
    for (size_t i = 0; i < n; i++) {
        int t = ON(i);
        bool near = false;
        if (track[i] > high.number) high.number = track[i];
        if (t <= 30) continue;
        for (size_t k = 0; k < n && !near; k++) { int u = ON(k); near = u > 0 && u < t && t - u <= 10; }
        if (!near) high.kind = ETA_ODD_HIGH;
    }
    if (high.kind) return high;
    for (size_t i = 0; i < n; i++) {
        int t = ON(i), same = 0, before = 0, after = 0;
        bool other = false;
        if (t <= 0) continue;
        for (size_t k = 0; k < n; k++) {
            int u = ON(k);
            if (u <= 0) continue;
            if (u == t) { same++; other |= title[k] != title[i]; }
            before += t - u == 1; after += u - t == 1;
        }
        if (same >= 3 && other && same - before >= 2 && same - after >= 2) return (eta_odd){ ETA_ODD_SAME, track[i], same };
    }
#undef ON
    return (eta_odd){ ETA_ODD_NOT, 0, 0 };
}

/* The same cover in another size or quality stays within 30 in every spot, different covers are above 130; but those with only a few small words changed can be
 * as near as 0 to 17: so 32 where one title is the start of the other, else 3. */
static bool alike(const eta_cover *a, const eta_cover *b)
{
    if (!a->seen || !b->seen) return a->artist[0] && !strcmp(a->title, b->title) && !strcmp(a->artist, b->artist);   /* a copy without its picture */
    if ((a->small || a->gone) && (b->small || b->gone) && !(a->small && b->small)) return false;
    if (!a->small || !b->small) return a->hue == b->hue && a->light == b->light;   /* to the last digit: the same picture */
    int limit = eta_begins(b->title, a->title) ? 32 : 3;
    for (int i = 0; i < ETA_SPOTS; i++) if (abs(a->small[i] - b->small[i]) > limit) return false;
    return true;
}

bool eta_loose(const char *path) { return strstr(path, "/Unsorted/") || strstr(path, "\\Unsorted\\"); }
/* The same titles, each as long. */
static bool same_songs(const eta_cover *a, const eta_cover *b)
{
    if (a->count != b->count || a->count < ETA_CONTENTS) return false;
    for (int i = 0; i < a->count; i++) if (strcmp(a->songs[i].title, b->songs[i].title) || fabs(a->songs[i].seconds - b->songs[i].seconds) > 2) return false;
    return true;
}
/* Most songs of the shorter one are in the other, or at least no number stands for two songs. */
static bool agree(const eta_cover *a, const eta_cover *b)
{
    int shared = 0;
    bool clash = false;
    for (int i = 0; i < a->count; i++) {
        bool in = false;
        for (int j = 0; j < b->count; j++) {
            const eta_content *x = &a->songs[i], *y = &b->songs[j];
            if (eta_begins(x->title, y->title) || eta_begins(y->title, x->title)) in = true;   /* "so what", "so what (remastered)" */
            else if (x->track && x->track == y->track) clash = true;
        }
        shared += in;
    }
    return !clash || shared * 2 >= (a->count < b->count ? a->count : b->count);
}
static bool same_tag(const eta_cover *a, const eta_cover *b)   /* the titles are the same */
{
    if (!a->tagged || !b->tagged) return false;
    if (a->loose && b->loose && (a->count == 1 || b->count == 1 || strcmp(a->artist, b->artist))) return true;
    bool guest = a->loose != b->loose && !(a->loose ? b : a)->artist[0];   /* a loose song and the soundtrack it is from */
    return (guest || !strcmp(a->artist, b->artist)) && agree(a, b);
}

/* The titles are the same without what is in brackets. A name there that is no edition's, "(White Album)", must be missing in the other title, and the songs about as long: "(1955)" and "(1981)" are two. */
static bool same_edition(const eta_cover *a, const eta_cover *b)
{
    if (strcmp(a->artist, b->artist)) return false;
    size_t bare = without(a->title, SOME_NAME), x = eta_without_edition(a->title), y = eta_without_edition(b->title);
    bool same = x == y && !strncmp(a->title, b->title, x);
    if (!same && x != bare && y != bare) return false;
    if (a->count > b->count) { const eta_cover *c = a; a = b; b = c; }
    int shared = 0, near = 0;
    for (int i = 0; i < a->count; i++) {
        const eta_content *s = &a->songs[i];
        size_t n = eta_without_edition(s->title);
        bool in = false, close = false;
        for (int j = 0; j < b->count && !close; j++) {
            const eta_content *o = &b->songs[j];
            if (strncmp(s->title, o->title, n) || eta_without_edition(o->title) != n) continue;
            in = true; close = fabs(s->seconds - o->seconds) <= 10;
        }
        shared += in; near += close;
    }
    return (same ? shared : near) * 4 >= a->count * 3;
}

static bool other_edition(const eta_cover *a, const eta_cover *b)   /* "x" and "x [mono]", whatever else they share */
{
    size_t n = without(a->title, SOME_NAME);
    return strcmp(a->title, b->title) && n == without(b->title, SOME_NAME) && !strncmp(a->title, b->title, n);
}

enum { BY_TITLE, BY_ARTIST, BY_SONGS, BY_EDITION };
typedef struct { const char *key; const eta_cover *c; int by, i; } named;
static int by_name(const void *a, const void *b)   /* loose ones last, those with a cover first, then the shortest title: the others may begin with it */
{
    const named *x = a, *y = b;
    int c = x->by - y->by;
    if (!c) c = strcmp(x->key, y->key);
    if (!c) c = x->c->loose - y->c->loose;
    if (!c) c = y->c->seen - x->c->seen;
    if (!c) c = cmp((double)strlen(x->c->title), (double)strlen(y->c->title));
    if (!c) c = y->c->count - x->c->count;   /* whole albums before a song or two that would go with any of them */
    return c ? c : strcmp(x->c->id, y->c->id);
}
static int root_of(const int *into, int i) { while (into[i] != i) i = into[i]; return i; }
static bool fits(int by, const eta_cover *a, const eta_cover *b, bool editions)
{
    return (editions || !other_edition(a, b)) && (by == BY_SONGS ? same_songs : by == BY_EDITION ? same_edition : alike)(a, b);
}
bool eta_together(const eta_cover *all, int n, int *root) { return eta_together_if(all, n, root, true); }
bool eta_together_if(const eta_cover *all, int n, int *root, bool editions)
{
    named *g = malloc(((size_t)n + 1) * 4 * sizeof *g);
    int *firsts = malloc(((size_t)n + 1) * 4 * sizeof *firsts), k = 0, nf = 0;
    size_t room = 1;
    for (int i = 0; i < n; i++) room += strlen(all[i].title) + 1;
    char *bare = malloc(room), *next = bare;                     /* the titles without what is in brackets */
    char (*sums)[20] = malloc(((size_t)n + 1) * sizeof *sums);   /* of all titles: only albums with the same one are compared */
    bool *placed = calloc((size_t)n + 1, sizeof *placed);        /* by its tag alone: a loose one or a single song then doesn't join that album with one that has its cover */
    bool ok = g && firsts && sums && placed && bare;
    for (int i = 0; i < n; i++) {
        root[i] = i;
        if (!ok) continue;
        g[k++] = (named){ all[i].title, &all[i], BY_TITLE, i };
        if (all[i].artist[0]) g[k++] = (named){ all[i].artist, &all[i], BY_ARTIST, i };
        if (all[i].count >= ETA_CONTENTS) {
            uint64_t h = 14695981039346656037u;
            for (int j = 0; j < all[i].count; j++) for (const char *s = all[i].songs[j].title;; s++) { h = (h ^ (uint8_t)*s) * 1099511628211u; if (!*s) break; }
            snprintf(sums[i], sizeof sums[i], "%016llx", (unsigned long long)h);
            g[k++] = (named){ sums[i], &all[i], BY_SONGS, i };
        }
        if (editions && all[i].count && all[i].artist[0]) {
            size_t m = without(all[i].title, SOME_NAME);
            memcpy(next, all[i].title, m); next[m] = 0;
            g[k++] = (named){ next, &all[i], BY_EDITION, i };
            next += m + 1;
        }
    }
    if (ok) qsort(g, (size_t)k, sizeof *g, by_name);
    for (int i = 0; ok && i < k; i++) {
        if (i && (g[i].by != g[i - 1].by || strcmp(g[i].key, g[i - 1].key))) nf = 0;
        if (g[i].by != BY_TITLE && (g[i].c->loose || g[i].c->count == 1) && placed[g[i].i]) continue;
        int f = 0;
        while (f < nf && !fits(g[i].by, g[firsts[f]].c, g[i].c, editions)) f++;
        if (f == nf && g[i].by == BY_TITLE) {   /* the cover knows better than the tag */
            for (f = 0; f < nf && !same_tag(g[firsts[f]].c, g[i].c);) f++;
            if (f < nf) placed[g[i].i] = placed[g[firsts[f]].i] = true;
        }
        if (f < nf) root[root_of(root, g[i].i)] = root_of(root, g[firsts[f]].i); else firsts[nf++] = i;
    }
    for (int i = 0; ok && i < n; i++) root[i] = root_of(root, i);
    free(g); free(firsts); free(sums); free(placed); free(bare);
    return ok;
}

#include "SongTags.c"
#include "SongSound.c"
