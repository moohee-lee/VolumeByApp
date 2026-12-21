#pragma once

#include <CoreAudio/CoreAudio.h>

typedef struct MixerState MixerState;

MixerState *MixerCreate(float gain, UInt32 inputIndex, UInt32 channels);
void MixerSetGain(MixerState *state, float gain);
void MixerDestroy(MixerState *state);
OSStatus MixerStart(MixerState *state, AudioDeviceID device);
OSStatus MixerStop(MixerState *state, AudioDeviceID device);
void MixerRender(MixerState *state, const AudioBufferList *input, AudioBufferList *output);
