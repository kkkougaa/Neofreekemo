// Tests for src/Core/NFBMergeCore.m (plain C).
// Run: tests/run_merge_core_test.sh

#include "Core/NFBMergeCore.h"

#include <limits.h>
#include <stdio.h>
#include <stdlib.h>

static int failures;

#define CHECK(cond, ...)                                                                                               \
    do {                                                                                                               \
        if (!(cond)) {                                                                                                 \
            failures++;                                                                                                \
            fprintf(stderr, "FAIL %s:%d: ", __FILE__, __LINE__);                                                     \
            fprintf(stderr, __VA_ARGS__);                                                                              \
            fprintf(stderr, "\n");                                                                                     \
        }                                                                                                              \
    } while (0)

static void TestOrderedPlaces(void) {
    long long keys[] = {100, 90, 80, 70, 60};
    long long places[5];
    long long bottom = NFBMergePlaces(keys, 5, places);
    // An ordered list: every place is the block's own key.
    CHECK(bottom == 60, "bottom %lld", bottom);
    for (int i = 0; i < 5; i++) {
        CHECK(places[i] == keys[i], "place%d %lld", i, places[i]);
    }
}

static void TestOddOldKeyDoesNotDropBottom(void) {
    // One very old repost-ish key in the middle must not drag A's bottom.
    long long keys[] = {100, 95, 1, 85, 80, 75, 70};
    long long places[7];
    long long bottom = NFBMergePlaces(keys, 7, places);
    CHECK(bottom >= 70, "bottom %lld", bottom);
    CHECK(places[2] >= 80, "odd block place %lld", places[2]);
}

static void TestOddNewKeyAtBottomIsSmoothed(void) {
    long long keys[] = {100, 90, 80, 70, 60, 50, 999};
    long long places[7];
    long long bottom = NFBMergePlaces(keys, 7, places);
    CHECK(bottom < 999, "bottom %lld", bottom);
    for (int i = 0; i < 6; i++) {
        CHECK(places[i] >= places[i + 1], "places not monotonic at %d: %lld < %lld", i, places[i], places[i + 1]);
    }
}

static void TestOddNewKeyInMiddle(void) {
    long long keys[] = {100, 90, 999, 80};
    long long places[4];
    NFBMergePlaces(keys, 4, places);
    CHECK(places[2] <= 100, "odd new key capped: %lld", places[2]);
    CHECK(places[3] == 80, "below it untouched: %lld", places[3]);
}

static void TestUnkeyedBlocks(void) {
    long long keys[] = {0, 100, 0, 80, 0};
    long long places[5];
    long long bottom = NFBMergePlaces(keys, 5, places);
    CHECK(places[0] == 0 && places[2] == 0 && places[4] == 0, "unkeyed places set");
    CHECK(bottom == places[3], "bottom %lld", bottom);
    long long none[] = {0, 0};
    long long nonePlaces[2];
    CHECK(NFBMergePlaces(none, 2, nonePlaces) == LLONG_MAX, "no key bottom");
    CHECK(NFBMergePlaces(NULL, 0, NULL) == LLONG_MAX, "empty bottom");
}

static void TestPlan(void) {
    long long keys[] = {100, 90, 80, 70, 60};
    long long places[5];
    NFBMergePlaces(keys, 5, places);
    long long b[] = {120, 95, 85, 85, 65, 10};
    size_t before[6];
    size_t placed = NFBMergePlan(keys, places, 5, b, 6, before);
    CHECK(before[0] == 0, "newest goes on top: %zu", before[0]);
    // 95 is older than A's newest (100): below it, not above.
    CHECK(before[1] == 1, "95 before block 1: %zu", before[1]);
    CHECK(before[2] == 2 && before[3] == 2, "85s before block 2: %zu %zu", before[2], before[3]);
    CHECK(before[4] == 4, "65 before block 4: %zu", before[4]);
    CHECK(before[5] == 5, "older than every place: not placed (%zu)", before[5]);
    CHECK(placed == 5, "placed %zu", placed);
    for (int j = 0; j < 5; j++) {
        CHECK(before[j] <= before[j + 1], "plan out of order at %d", j);
    }
}

static void TestMissed(void) {
    long long b[] = {100, 90, 80, 70, 10};
    unsigned char on[] = {1, 0, 0, 1, 0};
    unsigned char ex[] = {0, 1, 0, 0, 0};
    // 80 is in range, neither placed nor excused; 10 is below the bottom.
    CHECK(NFBMergeMissed(b, on, ex, 5, 50) == 1, "missed");
    CHECK(NFBMergeMissed(b, on, ex, 5, 85) == 0, "missed with higher bottom");
}

static void CheckPlan(const char* name, const int* shown, size_t ns, const unsigned char* keyed, size_t nr, int drop,
                      const long* want, size_t nw, size_t wantTail) {
    long out[32];
    size_t tail = 99;
    size_t n = NFBFreezePlan(shown, ns, keyed, nr, drop, out, &tail);
    CHECK(n == nw, "%s: count %zu", name, n);
    CHECK(tail == wantTail, "%s: tail %zu", name, tail);
    for (size_t i = 0; i < n && i < nw; i++) {
        CHECK(out[i] == want[i], "%s: out[%zu] = %ld", name, i, out[i]);
    }
}

static void TestFreeze(void) {
    const unsigned char keyed[] = {1, 1, 1, 1, 0};
    // The same list again (B's rows between A's, a loader at the end).
    CheckPlan("same", (int[]){0, -2, 1, -2, 2, 3, -3}, 7, keyed, 5, 1, (long[]){0, -2, 1, -4, 2, 3, 4}, 7, 6);
    // X loaded more at the bottom: only that is added.
    CheckPlan("more", (int[]){0, -2, 1, -3}, 4, keyed, 5, 1, (long[]){0, -2, 1, 2, 3, 4}, 6, 3);
    // X put two new ones on top: they wait, nothing on screen moves.
    CheckPlan("new top", (int[]){2, -2, 3, -3}, 4, keyed, 5, 0, (long[]){2, -2, 3, 4}, 4, 3);
    // X cut the top of its list: what is on screen stays.
    CheckPlan("cut", (int[]){-1, -2, 0, 1}, 4, keyed, 5, 0, (long[]){-1, -2, 0, 1, 2, 3, 4}, 7, 4);
    // One tweet removed by the reader goes.
    CheckPlan("removed", (int[]){0, -1, 1, 2, 3}, 5, keyed, 5, 1, (long[]){0, 1, 2, 3, 4}, 5, 4);
    // X replaced the whole list: the new one goes below what is on screen.
    const unsigned char head[] = {0, 1, 1, 0};
    CheckPlan("replaced", (int[]){-1, -2, -1, -3}, 4, head, 4, 0, (long[]){-1, -2, -3, 1, 2, 3}, 6, 3);
    // X reordered what is on screen: the order on screen stays.
    CheckPlan("reordered", (int[]){2, 0, 1}, 3, keyed, 5, 1, (long[]){2, 0, 1, 3, 4}, 5, 3);
    // X has only a loader for a moment.
    const unsigned char loader[] = {0};
    CheckPlan("loader", (int[]){-1, -1, -3}, 3, loader, 1, 0, (long[]){-1, -2, 0}, 3, 2);
}

static void CheckStable(const char* name, const size_t* keep, size_t keepCount, const unsigned char* kind, size_t count,
                        const long* want, size_t wantCount, const unsigned char* wantHeld) {
    long out[16];
    unsigned char held[16];
    size_t n = NFBStablePlan(keep, keepCount, kind, count, out, held);
    CHECK(n == wantCount, "%s: %zu blocks", name, n);
    size_t heldCount = 0;
    for (size_t i = 0; i < n && i < wantCount; i++) {
        CHECK(out[i] == want[i], "%s: out[%zu] = %ld, not %ld", name, i, out[i], want[i]);
    }
    for (size_t i = 0; i < count; i++) {
        CHECK(held[i] == wantHeld[i], "%s: held[%zu] = %d", name, i, held[i]);
        heldCount += held[i];
    }
    // Nothing is lost: a block is on the list or waits.
    CHECK(n + heldCount == count, "%s: %zu + %zu of %zu", name, n, heldCount, count);
}

static void TestStable(void) {
    enum { A = 0, B = NFB_BLOCK_OURS, S = NFB_BLOCK_SHOWN, BS = B | S, P = NFB_BLOCK_PLAIN };
    // The same list again.
    CheckStable("same", (size_t[]){0, 1}, 2, (unsigned char[]){S, BS, S, P}, 4, (long[]){0, 1, 2, 3}, 4,
                (unsigned char[]){0, 0, 0, 0});
    // B's late tweets: those among the rows on screen wait, those below go in.
    CheckStable("late B", (size_t[]){1, 3}, 2, (unsigned char[]){B, S, B, S, B, S}, 6, (long[]){1, 3, 4, 5}, 4,
                (unsigned char[]){1, 0, 1, 0, 0, 0});
    // A has new ones on top: B's go up with them, the rest stays as it was.
    CheckStable("new top", (size_t[]){2, 4}, 2, (unsigned char[]){A, B, S, B, S}, 5, (long[]){0, 1, 2, 4}, 4,
                (unsigned char[]){0, 0, 0, 1, 0});
    // A's next page belongs among B's rows on screen: it goes under them.
    CheckStable("next page", (size_t[]){0, 1, 3}, 3, (unsigned char[]){S, BS, A, BS, A, BS, P}, 7,
                (long[]){0, 1, 3, 2, 4, 5, 6}, 7, (unsigned char[]){0, 0, 0, 0, 0, 0, 0});
    // The reader opened a gap in A's list: it fills where it was.
    CheckStable("gap", (size_t[]){0, 1, 4}, 3, (unsigned char[]){S, BS, A, A, S, S}, 6, (long[]){0, 1, 2, 3, 4, 5}, 6,
                (unsigned char[]){0, 0, 0, 0, 0, 0});
    // Rows put under the screen earlier keep the order they are shown in.
    CheckStable("order on screen", (size_t[]){0, 2, 1}, 3, (unsigned char[]){S, S, BS, S}, 4, (long[]){0, 2, 1, 3}, 4,
                (unsigned char[]){0, 0, 0, 0});
    // One further down that is already on the list never waits.
    CheckStable("already shown", (size_t[]){0, 2}, 2, (unsigned char[]){S, BS, BS}, 3, (long[]){0, 2, 1}, 3,
                (unsigned char[]){0, 0, 0});
    // Nothing kept: the new list as it is.
    CheckStable("none", NULL, 0, (unsigned char[]){B, A}, 2, (long[]){0, 1}, 2, (unsigned char[]){0, 0});
}

// Pages of A with B's waiting tweets (7.3.241): at every page the list is in
// order, nothing goes in above what was already shown, and once A has no next
// page every tweet of both is on it.
static size_t Paged(const long long* a, size_t aCount, const long long* b, size_t bCount, long long floor, long long* list) {
    long long places[32];
    size_t before[32], n = 0, shown = 0;
    long long bottom = NFBMergePlaces(a, aCount, places);
    floor = floor == LLONG_MAX ? bottom : floor;
    while (shown < bCount && b[shown] > floor) shown++;
    NFBMergePlan(a, places, aCount, b, shown, before);
    for (size_t i = 0, next = 0; i <= aCount; i++) {
        while (next < shown && before[next] <= i) list[n++] = b[next++];
        if (i < aCount) list[n++] = a[i];
    }
    return n;
}

static void TestPages(void) {
    long long a[] = {100, 95, 90, 80, 75, 70, 40, 35, 30};
    long long b[] = {105, 92, 78, 60, 50, 33, 20, 10};
    long long last[32], list[32];
    size_t lastCount = 0;
    for (size_t pages = 1; pages <= 3; pages++) {
        size_t n = Paged(a, pages * 3, b, 8, LLONG_MAX, list);
        for (size_t i = 1; i < n; i++) CHECK(list[i] < list[i - 1], "page %zu: out of order at %zu", pages, i);
        for (size_t i = 0; i < lastCount; i++) CHECK(list[i] == last[i], "page %zu: row %zu changed", pages, i);
        for (size_t i = 0; i < n; i++) last[i] = list[i];
        lastCount = n;
    }
    CHECK(lastCount == 15, "two of B's wait: %zu", lastCount);
    // A's end: what waits (20, 10) goes in.
    size_t n = Paged(a, 9, b, 8, NFBMergeFloor(30, 9, 30), list);
    CHECK(n == 17 && list[15] == 20 && list[16] == 10, "all shown: %zu", n);
    CHECK(NFBMergeFloor(25, 9, 30) == 9, "A's late page keeps what is shown");
    CHECK(NFBMergeFloor(200, 9, 30) == 200, "a new list starts at A's bottom");
    CHECK(NFBMergeFloor(5, 9, 30) == 5, "A went past it");
}

int main(void) {
    TestPages();
    TestStable();
    TestFreeze();
    TestOrderedPlaces();
    TestOddOldKeyDoesNotDropBottom();
    TestOddNewKeyAtBottomIsSmoothed();
    TestOddNewKeyInMiddle();
    TestUnkeyedBlocks();
    TestPlan();
    TestMissed();
    if (failures) {
        fprintf(stderr, "%d failure(s)\n", failures);
        return 1;
    }
    printf("merge core: all tests passed\n");
    return 0;
}
