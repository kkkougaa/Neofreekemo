//
//  NFBMergeCore.m
//  NeoFreeBird
//
//  Plain C (built as part of the tweak and, with -x c, by the tests).
//

#include "NFBMergeCore.h"

#include <limits.h>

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
