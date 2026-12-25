#ifndef DigestRounds_h
#define DigestRounds_h

#include <stdbool.h>
#include <stdint.h>

typedef uint32_t DigestWords __attribute__((ext_vector_type(4)));

typedef struct {
    DigestWords first;
    DigestWords second;
} DigestState;

bool digestRoundsAreAvailable(void);
DigestState digestStateFromWords(DigestWords abcd, DigestWords efgh);
DigestState digestWordsFromState(DigestState state);
DigestState digestRounds(DigestState state, DigestWords m0, DigestWords m1, DigestWords m2, DigestWords m3);

#endif
