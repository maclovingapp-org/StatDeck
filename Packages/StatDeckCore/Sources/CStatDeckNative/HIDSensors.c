//  HIDSensors.c — Apple-silicon thermal, current and voltage sensors published through the
//  HID event system. These functions are not in the public SDK, so they are resolved with
//  dlsym at runtime. Missing symbols make sd_hid_open return NULL.

#include "StatDeckNative.h"
#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

typedef CFTypeRef IOHIDEventSystemClientRef;
typedef CFTypeRef IOHIDServiceClientRef;
typedef CFTypeRef IOHIDEventRef;

typedef IOHIDEventSystemClientRef (*ClientCreateFn)(CFAllocatorRef);
typedef int (*ClientSetMatchingFn)(IOHIDEventSystemClientRef, CFDictionaryRef);
typedef CFArrayRef (*ClientCopyServicesFn)(IOHIDEventSystemClientRef);
typedef CFTypeRef (*ServiceCopyPropertyFn)(IOHIDServiceClientRef, CFStringRef);
typedef IOHIDEventRef (*ServiceCopyEventFn)(IOHIDServiceClientRef, int64_t, int32_t, int64_t);
typedef double (*EventGetFloatFn)(IOHIDEventRef, int32_t);
typedef CFTypeRef (*ServiceGetRegistryIDFn)(IOHIDServiceClientRef);

enum {
    kEventTypeTemperature = 15,
    kEventTypePower = 25,
};

struct SDHIDSensors {
    IOHIDEventSystemClientRef client;
    ClientSetMatchingFn setMatching;
    ClientCopyServicesFn copyServices;
    ServiceCopyPropertyFn copyProperty;
    ServiceCopyEventFn copyEvent;
    EventGetFloatFn getFloat;
    ServiceGetRegistryIDFn getRegistryID;
    CFArrayRef services[3];
};

static CFDictionaryRef make_matching(int page, int usage) {
    CFNumberRef p = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &page);
    CFNumberRef u = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &usage);
    const void *keys[] = { CFSTR("PrimaryUsagePage"), CFSTR("PrimaryUsage") };
    const void *values[] = { p, u };
    CFDictionaryRef dict = CFDictionaryCreate(kCFAllocatorDefault, keys, values, 2,
                                              &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFRelease(p);
    CFRelease(u);
    return dict;
}

SDHIDSensorsRef sd_hid_open(void) {
    void *iokit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY | RTLD_LOCAL);
    if (!iokit) return NULL;
    ClientCreateFn create = (ClientCreateFn)dlsym(iokit, "IOHIDEventSystemClientCreate");
    SDHIDSensorsRef s = calloc(1, sizeof(struct SDHIDSensors));
    if (!s) return NULL;
    s->setMatching = (ClientSetMatchingFn)dlsym(iokit, "IOHIDEventSystemClientSetMatching");
    s->copyServices = (ClientCopyServicesFn)dlsym(iokit, "IOHIDEventSystemClientCopyServices");
    s->copyProperty = (ServiceCopyPropertyFn)dlsym(iokit, "IOHIDServiceClientCopyProperty");
    s->copyEvent = (ServiceCopyEventFn)dlsym(iokit, "IOHIDServiceClientCopyEvent");
    s->getFloat = (EventGetFloatFn)dlsym(iokit, "IOHIDEventGetFloatValue");
    s->getRegistryID = (ServiceGetRegistryIDFn)dlsym(iokit, "IOHIDServiceClientGetRegistryID");
    if (!create || !s->setMatching || !s->copyServices || !s->copyProperty || !s->copyEvent || !s->getFloat) {
        free(s);
        return NULL;
    }
    s->client = create(kCFAllocatorDefault);
    if (!s->client) { free(s); return NULL; }

    // Vendor usage pages published by Apple-silicon thermal/power sensors.
    const int pages[3][2] = { {0xff00, 0x0005}, {0xff08, 0x0002}, {0xff08, 0x0003} };
    for (int i = 0; i < 3; i++) {
        CFDictionaryRef matching = make_matching(pages[i][0], pages[i][1]);
        s->setMatching(s->client, matching);
        CFRelease(matching);
        s->services[i] = s->copyServices(s->client);
    }
    return s;
}

void sd_hid_close(SDHIDSensorsRef s) {
    if (!s) return;
    for (int i = 0; i < 3; i++) if (s->services[i]) CFRelease(s->services[i]);
    if (s->client) CFRelease(s->client);
    free(s);
}

int sd_hid_describe(SDHIDSensorsRef s, SDHIDSensorKind kind, SDHIDReading *out, int capacity) {
    if (!s || !out || capacity <= 0 || kind < 0 || kind > 2) return -1;
    CFArrayRef services = s->services[kind];
    if (!services) return 0;
    CFIndex count = CFArrayGetCount(services);
    int written = 0;
    for (CFIndex i = 0; i < count && written < capacity; i++, written++) {
        SDHIDReading *entry = &out[written];
        memset(entry, 0, sizeof *entry);
        IOHIDServiceClientRef service = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(services, i);
        if (!service) continue;
        CFTypeRef product = s->copyProperty(service, CFSTR("Product"));
        if (product && CFGetTypeID(product) == CFStringGetTypeID()) {
            CFStringGetCString((CFStringRef)product, entry->name, sizeof entry->name, kCFStringEncodingUTF8);
        }
        if (product) CFRelease(product);
        if (s->getRegistryID) {
            CFTypeRef rid = s->getRegistryID(service);
            if (rid && CFGetTypeID(rid) == CFNumberGetTypeID()) {
                int64_t v = 0;
                CFNumberGetValue((CFNumberRef)rid, kCFNumberSInt64Type, &v);
                entry->registryID = (uint64_t)v;
            }
        }
    }
    return written;
}

void sd_hid_read_values(SDHIDSensorsRef s, SDHIDSensorKind kind, const int32_t *indices, int count, double *values) {
    if (!s || !indices || !values || kind < 0 || kind > 2) return;
    CFArrayRef services = s->services[kind];
    CFIndex available = services ? CFArrayGetCount(services) : 0;
    int eventType = (kind == SDHIDSensorKindTemperature) ? kEventTypeTemperature : kEventTypePower;
    for (int i = 0; i < count; i++) {
        values[i] = NAN;
        if (indices[i] < 0 || indices[i] >= available) continue;
        IOHIDServiceClientRef service = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(services, indices[i]);
        if (!service) continue;
        IOHIDEventRef event = s->copyEvent(service, eventType, 0, 0);
        if (!event) continue;
        values[i] = s->getFloat(event, eventType << 16);
        CFRelease(event);
    }
}
