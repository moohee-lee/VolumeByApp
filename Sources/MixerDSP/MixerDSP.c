#include "MixerDSP.h"
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

struct MixerState {
    _Atomic(float) target;
    float current;
    UInt32 inputIndex;
    UInt32 channels;
    AudioDeviceIOProcID proc;
};

MixerState *MixerCreate(float gain, UInt32 inputIndex, UInt32 channels) {
    MixerState *state = calloc(1, sizeof(*state));
    if (state) {
        atomic_init(&state->target, gain);
        state->current = gain;
        state->inputIndex = inputIndex;
        state->channels = channels;
    }
    return state;
}

void MixerSetGain(MixerState *state, float gain) {
    atomic_store_explicit(&state->target, gain, memory_order_relaxed);
}

void MixerDestroy(MixerState *state) {
    free(state);
}

// The HAL render thread must not allocate, lock, or call into Swift.
void MixerRender(MixerState *state, const AudioBufferList *input, AudioBufferList *output) {
    for (UInt32 i = 0; i < output->mNumberBuffers; ++i) {
        AudioBuffer *buf = &output->mBuffers[i];
        if (buf->mData) memset(buf->mData, 0, buf->mDataByteSize);
    }
    if (input->mNumberBuffers != state->inputIndex + 1 || !output->mNumberBuffers) return;
    const AudioBuffer *src = &input->mBuffers[state->inputIndex];
    AudioBuffer *dst = &output->mBuffers[0];
    if (!src->mData || !dst->mData || src->mNumberChannels != state->channels ||
        dst->mNumberChannels != state->channels || !state->channels) return;

    const UInt32 bytes = src->mDataByteSize < dst->mDataByteSize ? src->mDataByteSize : dst->mDataByteSize;
    const UInt32 frames = bytes / sizeof(float) / state->channels;
    if (!frames) return;
    const float *in = src->mData;
    float *out = dst->mData;
    const float target = atomic_load_explicit(&state->target, memory_order_relaxed);
    const UInt32 ramp = frames < 128 ? frames : 128;
    for (UInt32 f = 0; f < frames; ++f) {
        const float gain = f >= ramp ? target : state->current + (target - state->current) * (f + 1) / ramp;
        for (UInt32 c = 0; c < state->channels; ++c) *out++ = *in++ * gain;
    }
    state->current = target;
}

static OSStatus render(AudioDeviceID device, const AudioTimeStamp *now,
                       const AudioBufferList *input, const AudioTimeStamp *inputTime,
                       AudioBufferList *output, const AudioTimeStamp *outputTime, void *context) {
    MixerRender(context, input, output);
    return noErr;
}

OSStatus MixerStart(MixerState *state, AudioDeviceID device) {
    OSStatus result = AudioDeviceCreateIOProcID(device, render, state, &state->proc);
    if (result != noErr) return result;

    // Aggregate streams are ordered by subdevice, followed by the single process tap.
    // Do not enable any hardware input on a duplex device.
    if (state->inputIndex > 0) {
        UInt32 size = sizeof(AudioHardwareIOProcStreamUsage) + state->inputIndex * sizeof(UInt32);
        AudioHardwareIOProcStreamUsage *usage = calloc(1, size);
        if (!usage) return kAudioHardwareUnspecifiedError;
        usage->mIOProc = state->proc;
        usage->mNumberStreams = state->inputIndex + 1;
        usage->mStreamIsOn[state->inputIndex] = 1;
        AudioObjectPropertyAddress address = {
            kAudioDevicePropertyIOProcStreamUsage, kAudioDevicePropertyScopeInput, kAudioObjectPropertyElementMain
        };
        result = AudioObjectSetPropertyData(device, &address, 0, NULL, size, usage);
        free(usage);
        if (result != noErr) return result;
    }
    return AudioDeviceStart(device, state->proc);
}

OSStatus MixerStop(MixerState *state, AudioDeviceID device) {
    if (!state->proc) return noErr;
    AudioDeviceStop(device, state->proc);
    return AudioDeviceDestroyIOProcID(device, state->proc);
}
