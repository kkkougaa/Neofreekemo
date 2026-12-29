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

// How far down B's units go (7.3.241): units with a key above the result show,
// the rest wait for A's next page. `bottom`: A's bottom now. `opened`: how far
// they went when A turned out to have no next page, with A's bottom then in
// `openedAt`. Once A's list starts again (a newer bottom) or has passed
// `opened`, it is A's bottom again.
long long NFBMergeFloor(long long bottom, long long opened, long long openedAt);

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

// Following (7.3.235): nothing goes in between the rows being read. `keep` are
// the blocks of the new merged list that are on screen or above it, in the
// order they are shown in (each index once). `kind[i]` says what block i of the
// new list is. Writes the list to show to `out` (room for `count`) and sets
// `held[i]` for blocks of ours that wait. The kept blocks stay together in
// their order. Newer ones go above only when A has new ones there too; a new
// block of A's inside goes right above A's next kept block (a filled gap), or
// under everything kept when there is none (A's next page among B's rows).
enum { NFB_BLOCK_OURS = 1, NFB_BLOCK_SHOWN = 2, NFB_BLOCK_PLAIN = 4 };
size_t NFBStablePlan(const size_t* keep, size_t keepCount, const unsigned char* kind, size_t count, long* out,
                     unsigned char* held);

#ifdef __cplusplus
}
#endif

#endif
