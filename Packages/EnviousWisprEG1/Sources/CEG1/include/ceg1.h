// The little of MNN that EG-1 needs, in C, so that Swift can call it.
#ifndef CEG1_H
#define CEG1_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct CEG1Model CEG1Model;

// What writing one more token came to.
static const int32_t CEG1_MORE = 0;
static const int32_t CEG1_STOPPED = 1;  // the model ended its answer
static const int32_t CEG1_CAPPED = 2;   // the answer reached its cap
static const int32_t CEG1_FAILED = 3;

// Which build of MNN this is, so that what one build prepared is not read by another.
const char *ceg1_build(void);

// Loads the model. Null when it cannot. The settings are MNN's, as JSON.
CEG1Model *ceg1_load(const char *configPath, const char *settingsJSON);

// Reads the prompt. The model's memory grows with every token, so the answer is held to `maxTokens`,
// to twice the dictated text's own tokens (a copy edit is never twice as long), and to what
// `tokenLimit` leaves after the prompt. False when that leaves no room, or reading fails.
bool ceg1_start(CEG1Model *model, const char *system, const char *user, int32_t maxTokens,
                int32_t tokenLimit);

// Writes one more token of the answer.
int32_t ceg1_step(CEG1Model *model);

// The answer so far. It belongs to the model and lasts until the next start.
const char *ceg1_answer(CEG1Model *model);

void ceg1_free(CEG1Model *model);

#ifdef __cplusplus
}
#endif
#endif
