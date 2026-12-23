//  SMC.c — read-only AppleSMC user-client access.
//  Only the "read key info", "read bytes" and "key at index" selectors are implemented.
//  There is intentionally no write path in the unprivileged app.

#include "StatDeckNative.h"
#include <stdlib.h>
#include <string.h>
#include <mach/mach.h>

enum {
    kSMCHandleYPCEvent = 2,
    kSMCReadKey = 5,
    kSMCGetKeyFromIndex = 8,
    kSMCGetKeyInfo = 9,
};

typedef struct { char major, minor, build, reserved[1]; uint16_t release; } SMCVersion;
typedef struct { uint16_t version, length; uint32_t cpuPLimit, gpuPLimit, memPLimit; } SMCPLimitData;
typedef struct { uint32_t dataSize; uint32_t dataType; uint8_t dataAttributes; } SMCKeyInfoData;
typedef struct {
    uint32_t key;
    SMCVersion vers;
    SMCPLimitData pLimitData;
    SMCKeyInfoData keyInfo;
    uint8_t result;
    uint8_t status;
    uint8_t data8;
    uint32_t data32;
    uint8_t bytes[32];
} SMCKeyData;

struct SDSMC { io_connect_t connection; };

SDSMCRef sd_smc_open(void) {
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (service == IO_OBJECT_NULL) return NULL;
    io_connect_t connection = IO_OBJECT_NULL;
    kern_return_t kr = IOServiceOpen(service, mach_task_self(), 0, &connection);
    IOObjectRelease(service);
    if (kr != KERN_SUCCESS || connection == IO_OBJECT_NULL) return NULL;
    SDSMCRef smc = calloc(1, sizeof(struct SDSMC));
    if (!smc) { IOServiceClose(connection); return NULL; }
    smc->connection = connection;
    return smc;
}

void sd_smc_close(SDSMCRef smc) {
    if (!smc) return;
    if (smc->connection) IOServiceClose(smc->connection);
    free(smc);
}

static kern_return_t smc_call(SDSMCRef smc, SMCKeyData *input, SMCKeyData *output) {
    size_t outputSize = sizeof(SMCKeyData);
    return IOConnectCallStructMethod(smc->connection, kSMCHandleYPCEvent, input, sizeof(SMCKeyData), output, &outputSize);
}

int sd_smc_read(SDSMCRef smc, uint32_t key, SDSMCValue *outValue) {
    if (!smc || !outValue) return -1;
    SMCKeyData input, output;
    memset(&input, 0, sizeof input);
    memset(&output, 0, sizeof output);
    input.key = key;
    input.data8 = kSMCGetKeyInfo;
    if (smc_call(smc, &input, &output) != KERN_SUCCESS) return -2;
    if (output.result != 0) return -3;
    uint32_t size = output.keyInfo.dataSize;
    uint32_t type = output.keyInfo.dataType;
    if (size == 0 || size > 32) return -4;

    memset(&input, 0, sizeof input);
    input.key = key;
    input.keyInfo.dataSize = size;
    input.data8 = kSMCReadKey;
    memset(&output, 0, sizeof output);
    if (smc_call(smc, &input, &output) != KERN_SUCCESS) return -5;
    if (output.result != 0) return -6;

    outValue->key = key;
    outValue->dataType = type;
    outValue->dataSize = size;
    memset(outValue->bytes, 0, sizeof outValue->bytes);
    memcpy(outValue->bytes, output.bytes, size);
    return 0;
}

int sd_smc_read_known(SDSMCRef smc, uint32_t key, uint32_t size, uint32_t type, SDSMCValue *outValue) {
    if (!smc || !outValue || size == 0 || size > 32) return -1;
    SMCKeyData input, output;
    memset(&input, 0, sizeof input);
    memset(&output, 0, sizeof output);
    input.key = key;
    input.keyInfo.dataSize = size;
    input.data8 = kSMCReadKey;
    if (smc_call(smc, &input, &output) != KERN_SUCCESS) return -5;
    if (output.result != 0) return -6;
    outValue->key = key;
    outValue->dataType = type;
    outValue->dataSize = size;
    memset(outValue->bytes, 0, sizeof outValue->bytes);
    memcpy(outValue->bytes, output.bytes, size);
    return 0;
}

int sd_smc_key_count(SDSMCRef smc, uint32_t *outCount) {
    SDSMCValue value;
    uint32_t key = ((uint32_t)'#' << 24) | ((uint32_t)'K' << 16) | ((uint32_t)'E' << 8) | (uint32_t)'Y';
    int status = sd_smc_read(smc, key, &value);
    if (status != 0 || value.dataSize < 4) return -1;
    *outCount = ((uint32_t)value.bytes[0] << 24) | ((uint32_t)value.bytes[1] << 16) | ((uint32_t)value.bytes[2] << 8) | (uint32_t)value.bytes[3];
    return 0;
}

int sd_smc_key_at_index(SDSMCRef smc, uint32_t index, uint32_t *outKey) {
    if (!smc || !outKey) return -1;
    SMCKeyData input, output;
    memset(&input, 0, sizeof input);
    memset(&output, 0, sizeof output);
    input.data8 = kSMCGetKeyFromIndex;
    input.data32 = index;
    if (smc_call(smc, &input, &output) != KERN_SUCCESS) return -2;
    if (output.result != 0) return -3;
    *outKey = output.key;
    return 0;
}
