//
//  NFBMergeCore.m
//  NeoFreeBird
//
//  Plain C (built as part of the tweak and, with -x c, by the tests).
//

#include "NFBMergeCore.h"

#include <limits.h>
#include <stdlib.h>

long long NFBMergePlaces(const long long* keys, size_t count, long long* places) {
    for (size_t i = 0; i < count; i++) {
        places[i] = 0;
    }
    // 7.3.185: a block's own key, capped by the newer of the two keyed
    // blocks above it (a key newer than what X put above it is an odd one),
    // and never older than any place below (an odd old key in the middle).
    // The median of five blocks it replaces put A's two top blocks below
    // their own keys in a perfectly ordered list, so B's tweets a little
    // older than A's newest went above it.
    long long below = 0;
    for (size_t k = count; k > 0; k--) {
        size_t i = k - 1;
        if (keys[i] <= 0) {
            continue;
        }
        long long cap = 0;
        size_t found = 0;
        for (size_t j = i; j > 0 && found < 2; j--) {
            long long above = keys[j - 1];
            if (above <= 0) {
                continue;
            }
            if (above > cap) {
                cap = above;
            }
            found++;
        }
        long long place = keys[i];
        if (found && cap < place) {
            place = cap;
        }
        if (place > below) {
            below = place;
        }
        places[i] = below;
    }
    for (size_t k = count; k > 0; k--) {
        size_t i = k - 1;
        if (keys[i] > 0 && places[i] > 0) {
            return places[i];
        }
    }
    return LLONG_MAX;
}

size_t NFBMergePlan(const long long* keys, const long long* places, size_t aCount, const long long* bKeys,
                    size_t bCount, size_t* before) {
    size_t next = 0;
    for (size_t i = 0; i < aCount && next < bCount; i++) {
        if (keys[i] <= 0) {
            continue;
        }
        while (next < bCount && bKeys[next] > places[i]) {
            before[next++] = i;
        }
    }
    size_t placed = next;
    for (; next < bCount; next++) {
        before[next] = aCount;
    }
    return placed;
}

size_t NFBMergeMissed(const long long* bKeys, const unsigned char* onList, const unsigned char* excused, size_t bCount,
                      long long bottom) {
    size_t missed = 0;
    for (size_t j = 0; j < bCount; j++) {
        if (bKeys[j] <= 0 || bKeys[j] <= bottom) {
            continue;
        }
        if (!onList[j] && !excused[j]) {
            missed++;
        }
    }
    return missed;
}

long long NFBMergeFloor(long long bottom, long long opened, long long openedAt) {
    if (bottom > openedAt || opened >= bottom) {
        return bottom;
    }
    return opened;
}

size_t NFBFreezePlan(const int* shown, size_t shownCount, const unsigned char* keyed, size_t rawCount, int dropGone,
                     long* out, size_t* tailAt) {
    size_t n = 0;
    size_t endKeyed = 0;  // one past the last shown block that is not a cursor or loader
    long last = -1;
    for (size_t j = 0; j < shownCount; j++) {
        if (shown[j] != NFB_SHOWN_PLAIN) {
            endKeyed = j + 1;
        }
        if (shown[j] >= 0 && shown[j] > last) {
            last = shown[j];
        }
    }
    for (size_t j = 0; j < endKeyed; j++) {
        if (shown[j] >= 0) {
            out[n++] = shown[j];
        } else if (shown[j] != NFB_SHOWN_GONE || !dropGone) {
            out[n++] = -(long)j - 1;
        }
    }
    *tailAt = n;
    size_t from = (size_t)(last + 1);
    if (last < 0) {
        // Nothing in common: X's own rows above its first tweet stay out.
        while (from < rawCount && !keyed[from]) {
            from++;
        }
        if (from == rawCount) {
            from = 0;
        }
    }
    for (size_t i = from; i < rawCount; i++) {
        out[n++] = (long)i;
    }
    return n;
}

size_t NFBStablePlan(const size_t* keep, size_t keepCount, const unsigned char* kind, size_t count, long* out,
                     unsigned char* held) {
    enum { REST, KEPT, HEAD, GAP, HELD };
    size_t n = 0;
    size_t first = count, last = 0;
    unsigned char* place = calloc(count + 1, 1);
    size_t* before = calloc(count + 1, sizeof(size_t));
    for (size_t j = 0; j < keepCount; j++) {
        place[keep[j]] = KEPT;
        if (keep[j] < first) first = keep[j];
        if (keep[j] > last) last = keep[j];
    }
    int newOnTop = 0;
    for (size_t i = 0; i < first && keepCount; i++) {
        if (!(kind[i] & (NFB_BLOCK_OURS | NFB_BLOCK_SHOWN | NFB_BLOCK_PLAIN))) newOnTop = 1;
    }
    size_t next = count;  // A's next kept block below
    for (size_t i = count; keepCount && i-- > 0;) {
        int ours = kind[i] & NFB_BLOCK_OURS;
        if (place[i] == KEPT) {
            if (!ours) next = i;
        } else if (i > last || (kind[i] & NFB_BLOCK_SHOWN)) {
            place[i] = REST;
        } else if (i < first) {
            place[i] = ours && !newOnTop ? HELD : HEAD;
        } else if (ours) {
            place[i] = HELD;
        } else if (next < count) {
            place[i] = GAP;
            before[i] = next;
        }
    }
    for (size_t i = 0; i < count; i++) {
        held[i] = place[i] == HELD;
        if (place[i] == HEAD) out[n++] = (long)i;
    }
    for (size_t j = 0; j < keepCount; j++) {
        // Filled gaps sit just above the block they lead up to.
        for (size_t i = 0; i < keep[j]; i++) {
            if (place[i] == GAP && before[i] == keep[j]) out[n++] = (long)i;
        }
        out[n++] = (long)keep[j];
    }
    for (size_t i = 0; i < count; i++) {
        if (place[i] == REST) out[n++] = (long)i;
    }
    free(place);
    free(before);
    return n;
}
