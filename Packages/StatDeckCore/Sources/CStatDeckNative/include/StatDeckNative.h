//  StatDeckNative.h
//  Narrow, read-only C shims for hardware interfaces that are awkward to call from Swift.
//
//  Security posture:
//  - Nothing in this module writes to the SMC, changes power state or executes processes.
//  - Undocumented interfaces (HID event sensors, IOReport) are resolved at runtime with
//    dlsym; if a symbol is missing the corresponding open function returns NULL and the
//    Swift provider reports the capability as unavailable instead of crashing.
//  - Every function validates its output buffers and returns a status code.

#ifndef STATDECK_NATIVE_H
#define STATDECK_NATIVE_H

#include <stdint.h>
#include <stdbool.h>
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>

#ifdef __cplusplus
extern "C" {
#endif

#pragma mark - SMC (read-only)

typedef struct SDSMC *SDSMCRef;

typedef struct {
    uint32_t key;       // four-character code, big-endian packed
    uint32_t dataType;  // four-character code of the SMC data type (e.g. 'flt ', 'ui16')
    uint32_t dataSize;
    uint8_t bytes[32];
} SDSMCValue;

/// Opens a user-client connection to AppleSMC. Returns NULL when unavailable.
SDSMCRef _Nullable sd_smc_open(void);
void sd_smc_close(SDSMCRef _Nullable smc);
/// Returns 0 on success, a negative value when the key does not exist or the call failed.
int sd_smc_read(SDSMCRef _Nonnull smc, uint32_t key, SDSMCValue *_Nonnull outValue);
/// Reads a key whose size and type are already known (from an earlier sd_smc_read), in one
/// kernel call instead of two.
int sd_smc_read_known(SDSMCRef _Nonnull smc, uint32_t key, uint32_t size, uint32_t type, SDSMCValue *_Nonnull outValue);
int sd_smc_key_count(SDSMCRef _Nonnull smc, uint32_t *_Nonnull outCount);
int sd_smc_key_at_index(SDSMCRef _Nonnull smc, uint32_t index, uint32_t *_Nonnull outKey);

#pragma mark - NVMe SMART (public IOKit plug-in interface)

typedef struct {
    uint8_t criticalWarning;
    double temperatureKelvin;
    uint8_t availableSpare;
    uint8_t availableSpareThreshold;
    uint8_t percentageUsed;
    double dataUnitsRead;      // units of 512,000 bytes (NVMe spec)
    double dataUnitsWritten;
    double powerCycles;
    double powerOnHours;
    double unsafeShutdowns;
    double mediaErrors;
    double errorLogEntries;
} SDNVMeHealth;

/// Reads the NVMe SMART log page for a service that advertises "NVMe SMART Capable".
/// Returns 0 on success.
int sd_nvme_read_health(io_service_t service, SDNVMeHealth *_Nonnull outHealth);

#pragma mark - HID event sensors (undocumented; resolved at runtime)

typedef enum {
    SDHIDSensorKindTemperature = 0,
    SDHIDSensorKindCurrent = 1,
    SDHIDSensorKindVoltage = 2,
} SDHIDSensorKind;

typedef struct {
    char name[96];
    double value;
    uint64_t registryID;
} SDHIDReading;

typedef struct SDHIDSensors *SDHIDSensorsRef;

SDHIDSensorsRef _Nullable sd_hid_open(void);
void sd_hid_close(SDHIDSensorsRef _Nullable sensors);
/// Describes the sensors of a kind without reading them: entry i is service i, with its
/// product name (empty if the service has none) and registry ID; `value` is 0. Names and IDs
/// don't change while the client is open, so callers fetch this once. Returns the count or -1.
int sd_hid_describe(SDHIDSensorsRef _Nonnull sensors, SDHIDSensorKind kind, SDHIDReading *_Nonnull out, int capacity);
/// Reads current values for the given service indices (from sd_hid_describe) into `values`;
/// a sensor that doesn't answer gets NAN. One event copy per requested sensor.
void sd_hid_read_values(SDHIDSensorsRef _Nonnull sensors, SDHIDSensorKind kind, const int32_t *_Nonnull indices,
                        int count, double *_Nonnull values);

#pragma mark - IOReport (undocumented; resolved at runtime)

typedef struct SDIOReport *SDIOReportRef;

/// Subscribes to the Energy Model group and CPU/GPU performance-state residency channels.
SDIOReportRef _Nullable sd_ioreport_open(void);
void sd_ioreport_close(SDIOReportRef _Nullable report);
/// Takes a new sample and returns the delta since the previous sample as a retained CFArray of
/// channel dictionaries (caller releases). Returns NULL for the first call or on failure.
CFArrayRef _Nullable sd_ioreport_copy_delta(SDIOReportRef _Nonnull report, double *_Nonnull outElapsedSeconds);
void sd_ioreport_reset(SDIOReportRef _Nonnull report);
CFStringRef _Nullable sd_ioreport_channel_group(CFDictionaryRef _Nonnull channel);
CFStringRef _Nullable sd_ioreport_channel_subgroup(CFDictionaryRef _Nonnull channel);
CFStringRef _Nullable sd_ioreport_channel_name(CFDictionaryRef _Nonnull channel);
CFStringRef _Nullable sd_ioreport_channel_unit(CFDictionaryRef _Nonnull channel);
int sd_ioreport_channel_format(CFDictionaryRef _Nonnull channel);
int64_t sd_ioreport_simple_value(CFDictionaryRef _Nonnull channel);
int sd_ioreport_state_count(CFDictionaryRef _Nonnull channel);
CFStringRef _Nullable sd_ioreport_state_name(CFDictionaryRef _Nonnull channel, int index);
int64_t sd_ioreport_state_residency(CFDictionaryRef _Nonnull channel, int index);

#pragma mark - Network interface counters (64-bit, via NET_RT_IFLIST2)

typedef struct {
    char name[32];
    uint32_t index;
    uint32_t flags;
    uint8_t type;
    uint64_t baudrate;
    uint64_t inBytes;
    uint64_t outBytes;
    uint64_t inPackets;
    uint64_t outPackets;
    uint64_t inErrors;
    uint64_t outErrors;
} SDNetCounters;

/// Returns the number of interfaces written, or -1 on failure.
int sd_net_read_counters(SDNetCounters *_Nonnull out, int capacity);

#pragma mark - ICMP echo (unprivileged datagram socket)

/// Sends one ICMP echo to a numeric IPv4/IPv6 address and waits up to `timeoutMs`.
/// Returns 0 with the round-trip time in milliseconds, 1 on timeout, negative on error.
int sd_icmp_echo(const char *_Nonnull numericAddress, int timeoutMs, uint16_t identifier, uint16_t sequence, double *_Nonnull outRTTms);

#ifdef __cplusplus
}
#endif

#endif
