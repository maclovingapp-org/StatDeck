//  IOReport.c — energy and performance-state residency counters from libIOReport.
//  libIOReport is not a public SDK library; every symbol is resolved at runtime.

#include "StatDeckNative.h"
#include <dlfcn.h>
#include <stdlib.h>
#include <time.h>

typedef CFDictionaryRef (*CopyChannelsInGroupFn)(CFStringRef, CFStringRef, uint64_t, uint64_t, uint64_t);
typedef void (*MergeChannelsFn)(CFMutableDictionaryRef, CFDictionaryRef, CFTypeRef);
typedef CFTypeRef (*CreateSubscriptionFn)(void *, CFMutableDictionaryRef, CFMutableDictionaryRef *, uint64_t, CFTypeRef);
typedef CFDictionaryRef (*CreateSamplesFn)(CFTypeRef, CFMutableDictionaryRef, CFTypeRef);
typedef CFDictionaryRef (*CreateSamplesDeltaFn)(CFDictionaryRef, CFDictionaryRef, CFTypeRef);
typedef CFStringRef (*ChannelStringFn)(CFDictionaryRef);
typedef int32_t (*ChannelIntFn)(CFDictionaryRef);
typedef int64_t (*SimpleValueFn)(CFDictionaryRef, int32_t);
typedef CFStringRef (*StateNameFn)(CFDictionaryRef, int32_t);
typedef int64_t (*StateResidencyFn)(CFDictionaryRef, int32_t);

static struct {
    int loaded;
    CopyChannelsInGroupFn copyChannels;
    MergeChannelsFn merge;
    CreateSubscriptionFn subscribe;
    CreateSamplesFn samples;
    CreateSamplesDeltaFn delta;
    ChannelStringFn group, subgroup, name, unit;
    ChannelIntFn format, stateCount;
    SimpleValueFn simpleValue;
    StateNameFn stateName;
    StateResidencyFn stateResidency;
} IOR;

static int ioreport_load(void) {
    if (IOR.loaded) return IOR.loaded > 0;
    void *lib = dlopen("/usr/lib/libIOReport.dylib", RTLD_LAZY | RTLD_LOCAL);
    if (!lib) { IOR.loaded = -1; return 0; }
    IOR.copyChannels = (CopyChannelsInGroupFn)dlsym(lib, "IOReportCopyChannelsInGroup");
    IOR.merge = (MergeChannelsFn)dlsym(lib, "IOReportMergeChannels");
    IOR.subscribe = (CreateSubscriptionFn)dlsym(lib, "IOReportCreateSubscription");
    IOR.samples = (CreateSamplesFn)dlsym(lib, "IOReportCreateSamples");
    IOR.delta = (CreateSamplesDeltaFn)dlsym(lib, "IOReportCreateSamplesDelta");
    IOR.group = (ChannelStringFn)dlsym(lib, "IOReportChannelGetGroup");
    IOR.subgroup = (ChannelStringFn)dlsym(lib, "IOReportChannelGetSubGroup");
    IOR.name = (ChannelStringFn)dlsym(lib, "IOReportChannelGetChannelName");
    IOR.unit = (ChannelStringFn)dlsym(lib, "IOReportChannelGetUnitLabel");
    IOR.format = (ChannelIntFn)dlsym(lib, "IOReportChannelGetFormat");
    IOR.stateCount = (ChannelIntFn)dlsym(lib, "IOReportStateGetCount");
    IOR.simpleValue = (SimpleValueFn)dlsym(lib, "IOReportSimpleGetIntegerValue");
    IOR.stateName = (StateNameFn)dlsym(lib, "IOReportStateGetNameForIndex");
    IOR.stateResidency = (StateResidencyFn)dlsym(lib, "IOReportStateGetResidency");
    int ok = IOR.copyChannels && IOR.merge && IOR.subscribe && IOR.samples && IOR.delta && IOR.group &&
             IOR.subgroup && IOR.name && IOR.unit && IOR.format && IOR.stateCount && IOR.simpleValue &&
             IOR.stateName && IOR.stateResidency;
    IOR.loaded = ok ? 1 : -1;
    return ok;
}

struct SDIOReport {
    CFTypeRef subscription;
    CFMutableDictionaryRef subscribed;
    CFDictionaryRef previous;
    uint64_t previousNanos;
};

SDIOReportRef sd_ioreport_open(void) {
    if (!ioreport_load()) return NULL;
    CFDictionaryRef energy = IOR.copyChannels(CFSTR("Energy Model"), NULL, 0, 0, 0);
    CFDictionaryRef cpu = IOR.copyChannels(CFSTR("CPU Stats"), CFSTR("CPU Core Performance States"), 0, 0, 0);
    CFDictionaryRef gpu = IOR.copyChannels(CFSTR("GPU Stats"), CFSTR("GPU Performance States"), 0, 0, 0);
    if (!energy && !cpu && !gpu) return NULL;
    CFMutableDictionaryRef merged = NULL;
    CFDictionaryRef first = energy ? energy : (cpu ? cpu : gpu);
    merged = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, first);
    if (cpu && first != cpu) IOR.merge(merged, cpu, NULL);
    if (gpu && first != gpu) IOR.merge(merged, gpu, NULL);
    if (energy) CFRelease(energy);
    if (cpu) CFRelease(cpu);
    if (gpu) CFRelease(gpu);

    // Keep only the channels StatDeck reads. The full set is ~380 channels (per-core SRAM,
    // DTL and PCIe energy); parsing them every sample dominated the collector's cost.
    CFArrayRef all = CFDictionaryGetValue(merged, CFSTR("IOReportChannels"));
    if (all && CFGetTypeID(all) == CFArrayGetTypeID()) {
        CFMutableArrayRef keep = CFArrayCreateMutable(kCFAllocatorDefault, 0, &kCFTypeArrayCallBacks);
        for (CFIndex i = 0; i < CFArrayGetCount(all); i++) {
            CFDictionaryRef channel = CFArrayGetValueAtIndex(all, i);
            CFStringRef group = IOR.group(channel);
            CFStringRef name = IOR.name(channel);
            if (!group || !name) continue;
            Boolean wanted = false;
            if (CFStringCompare(group, CFSTR("Energy Model"), 0) == kCFCompareEqualTo) {
                wanted = CFStringCompare(name, CFSTR("CPU Energy"), 0) == kCFCompareEqualTo
                      || CFStringCompare(name, CFSTR("GPU Energy"), 0) == kCFCompareEqualTo
                      || ((CFStringHasPrefix(name, CFSTR("ANE")) || CFStringHasPrefix(name, CFSTR("DRAM")))
                          && CFStringFind(name, CFSTR("_"), 0).location == kCFNotFound);
            } else if (CFStringCompare(group, CFSTR("CPU Stats"), 0) == kCFCompareEqualTo) {
                wanted = CFStringFind(name, CFSTR("CPU"), 0).location != kCFNotFound;
            } else if (CFStringCompare(group, CFSTR("GPU Stats"), 0) == kCFCompareEqualTo) {
                wanted = CFStringCompare(name, CFSTR("GPUPH"), 0) == kCFCompareEqualTo;
            }
            if (wanted) CFArrayAppendValue(keep, channel);
        }
        if (CFArrayGetCount(keep) > 0) CFDictionarySetValue(merged, CFSTR("IOReportChannels"), keep);
        CFRelease(keep);
    }

    CFMutableDictionaryRef subscribed = NULL;
    CFTypeRef subscription = IOR.subscribe(NULL, merged, &subscribed, 0, NULL);
    CFRelease(merged);
    if (!subscription || !subscribed) return NULL;

    SDIOReportRef r = calloc(1, sizeof(struct SDIOReport));
    if (!r) return NULL;
    r->subscription = subscription;
    r->subscribed = subscribed;
    return r;
}

void sd_ioreport_close(SDIOReportRef r) {
    if (!r) return;
    if (r->previous) CFRelease(r->previous);
    if (r->subscribed) CFRelease(r->subscribed);
    if (r->subscription) CFRelease(r->subscription);
    free(r);
}

void sd_ioreport_reset(SDIOReportRef r) {
    if (!r) return;
    if (r->previous) CFRelease(r->previous);
    r->previous = NULL;
}

CFArrayRef sd_ioreport_copy_delta(SDIOReportRef r, double *outElapsed) {
    if (!r || !outElapsed) return NULL;
    *outElapsed = 0;
    CFDictionaryRef current = IOR.samples(r->subscription, r->subscribed, NULL);
    uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (!current) return NULL;
    CFArrayRef result = NULL;
    if (r->previous) {
        CFDictionaryRef delta = IOR.delta(r->previous, current, NULL);
        if (delta) {
            CFArrayRef channels = CFDictionaryGetValue(delta, CFSTR("IOReportChannels"));
            if (channels && CFGetTypeID(channels) == CFArrayGetTypeID()) {
                result = CFArrayCreateCopy(kCFAllocatorDefault, channels);
            }
            CFRelease(delta);
        }
        *outElapsed = (double)(now - r->previousNanos) / 1e9;
        CFRelease(r->previous);
    }
    r->previous = current;
    r->previousNanos = now;
    return result;
}

CFStringRef sd_ioreport_channel_group(CFDictionaryRef c) { return IOR.group ? IOR.group(c) : NULL; }
CFStringRef sd_ioreport_channel_subgroup(CFDictionaryRef c) { return IOR.subgroup ? IOR.subgroup(c) : NULL; }
CFStringRef sd_ioreport_channel_name(CFDictionaryRef c) { return IOR.name ? IOR.name(c) : NULL; }
CFStringRef sd_ioreport_channel_unit(CFDictionaryRef c) { return IOR.unit ? IOR.unit(c) : NULL; }
int sd_ioreport_channel_format(CFDictionaryRef c) { return IOR.format ? IOR.format(c) : -1; }
int64_t sd_ioreport_simple_value(CFDictionaryRef c) { return IOR.simpleValue ? IOR.simpleValue(c, 0) : 0; }
int sd_ioreport_state_count(CFDictionaryRef c) { return IOR.stateCount ? IOR.stateCount(c) : 0; }
CFStringRef sd_ioreport_state_name(CFDictionaryRef c, int i) { return IOR.stateName ? IOR.stateName(c, i) : NULL; }
int64_t sd_ioreport_state_residency(CFDictionaryRef c, int i) { return IOR.stateResidency ? IOR.stateResidency(c, i) : 0; }
