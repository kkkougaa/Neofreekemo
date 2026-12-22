//
//  NFBMergeCore.h
//  NeoFreeBird
//
//  The A/B unified timeline's merge arithmetic, in plain C so it can be
//  tested off the device (tests/merge_core_test.c). Nothing here knows
//  about X: keys are snowflake-ordered numbers (newer is larger), 0 means
//  "no key".
//

#ifndef NFB_MERGE_CORE_H
#define NFB_MERGE_CORE_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

// Each of A's blocks' place in time: the median of its neighbourhood (five
// blocks, keyed ones only), never older than any place below it, so one odd
// key cannot pull B's tweets up early. `places[i]` is 0 for a block with no
// key. Returns A's bottom: the place of the bottom-most keyed block, or
// LLONG_MAX when no block has a key.
long long NFBMergePlaces(const long long* keys, size_t count, long long* places);

// Where B's units go. `bKeys` must be sorted newest first. For each unit,
// `before[j]` is the index of A's block it goes in front of, or `aCount`
// when it is not placed (no keyed block of A's is older than it). Returns
// how many were placed. Mirrors the merge: a unit goes in front of the first
// keyed block whose place is older than the unit.
size_t NFBMergePlan(const long long* keys, const long long* places, size_t aCount, const long long* bKeys,
                    size_t bCount, size_t* before);

// Self-check (7.3.185): of B's tweets inside A's range (newer than A's
// bottom), how many are neither on the list nor left out for a reason the
// merge is allowed to have. `onList[j]` and `excused[j]` per B tweet.
size_t NFBMergeMissed(const long long* bKeys, const unsigned char* onList, const unsigned char* excused, size_t bCount,
                      long long bottom);

// A list kept as it is while it is read (7.3.234, For You). `shown[j]` says
// what each block on screen is: the index of the same block in X's new list,
// or one of the kinds below. `keyed[i]`: X's block i holds a tweet or a module
// (not a cursor or a loader). Writes the new list to `out` (room for
// shownCount + rawCount): a value >= 0 is X's block, -(j + 1) the shown block
// j kept. What is on screen keeps its order; X's blocks above its last known
// one that are not on screen are left out; what X has below goes after, from
// `*tailAt` on. When X's list has nothing in common, all of it goes below.
// `dropGone`: shown blocks X no longer has are taken off instead of kept.
enum { NFB_SHOWN_GONE = -1, NFB_SHOWN_OURS = -2, NFB_SHOWN_PLAIN = -3 };
size_t NFBFreezePlan(const int* shown, size_t shownCount, const unsigned char* keyed, size_t rawCount, int dropGone,
                     long* out, size_t* tailAt);

#ifdef __cplusplus
}
#endif

#endif
