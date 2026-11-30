#ifndef HEIME_ENGINE_BRIDGE_H
#define HEIME_ENGINE_BRIDGE_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct HEChineseEngine HEChineseEngine;

HEChineseEngine *HEEngineCreate(const char *data_path, const char *user_path,
                                const char *excluded_path);
void HEEngineDestroy(HEChineseEngine *engine);
int HEEngineIsReady(HEChineseEngine *engine);
int HEEngineCanRead(HEChineseEngine *engine, const char *reading);
int HEEngineInsert(HEChineseEngine *engine, const char *reading);
void HEEngineClear(HEChineseEngine *engine);
void HEEngineMoveCursor(HEChineseEngine *engine, int position);
int HEEngineBackspace(HEChineseEngine *engine);
int HEEngineDeleteForward(HEChineseEngine *engine);
int HEEngineSelectCandidate(HEChineseEngine *engine, int index, int pinned);
void HEEngineReloadVocabulary(HEChineseEngine *engine);
int HEEngineSetPreferenceBoostsJSON(HEChineseEngine *engine, const char *boosts_json);

// The caller owns each returned UTF-8 JSON string and must use HEEngineFreeString.
char *HEEngineCopyStateJSON(HEChineseEngine *engine);
char *HEEngineCopyCandidatesJSON(HEChineseEngine *engine);
char *HEEngineCopyLookupJSON(HEChineseEngine *engine, const char *reading, int limit);
char *HEEngineCopyAssociatedJSON(HEChineseEngine *engine, const char *prefix,
                                const char *readings_json);
char *HEEngineCopyDiagnosticsJSON(HEChineseEngine *engine);
int HEEngineRestoreJSON(HEChineseEngine *engine, const char *state_json);
void HEEngineFreeString(char *string);

#ifdef __cplusplus
}
#endif

#endif
