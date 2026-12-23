//  NVMeHealth.c — reads the NVMe SMART / Health Information log page through the public
//  IONVMeSMARTInterface plug-in declared in <IOKit/storage/nvme/NVMeSMARTLibExternal.h>.

#include "StatDeckNative.h"
#include <string.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/storage/nvme/NVMeSMARTLibExternal.h>

static double u128_low_as_double(const uint64_t value[2]) {
    // The spec defines 128-bit counters. Values beyond 2^64 are not physically plausible
    // for current drives; the high word is folded in as a double to stay monotonic.
    return (double)value[0] + (double)value[1] * 18446744073709551616.0;
}

int sd_nvme_read_health(io_service_t service, SDNVMeHealth *outHealth) {
    if (service == IO_OBJECT_NULL || !outHealth) return -1;
    IOCFPlugInInterface **plugin = NULL;
    SInt32 score = 0;
    kern_return_t kr = IOCreatePlugInInterfaceForService(service, kIONVMeSMARTUserClientTypeID,
                                                         kIOCFPlugInInterfaceID, &plugin, &score);
    if (kr != KERN_SUCCESS || plugin == NULL) return -2;

    IONVMeSMARTInterface **smart = NULL;
    HRESULT hr = (*plugin)->QueryInterface(plugin, CFUUIDGetUUIDBytes(kIONVMeSMARTInterfaceID), (LPVOID *)&smart);
    if (hr != S_OK || smart == NULL) {
        IODestroyPlugInInterface(plugin);
        return -3;
    }

    NVMeSMARTData data;
    memset(&data, 0, sizeof data);
    IOReturn result = (*smart)->SMARTReadData(smart, &data);
    (*smart)->Release(smart);
    IODestroyPlugInInterface(plugin);
    if (result != kIOReturnSuccess) return -4;

    memset(outHealth, 0, sizeof *outHealth);
    outHealth->criticalWarning = data.CRITICAL_WARNING;
    outHealth->temperatureKelvin = (double)data.TEMPERATURE;
    outHealth->availableSpare = data.AVAILABLE_SPARE;
    outHealth->availableSpareThreshold = data.AVAILABLE_SPARE_THRESHOLD;
    outHealth->percentageUsed = data.PERCENTAGE_USED;
    outHealth->dataUnitsRead = u128_low_as_double(data.DATA_UNITS_READ);
    outHealth->dataUnitsWritten = u128_low_as_double(data.DATA_UNITS_WRITTEN);
    outHealth->powerCycles = u128_low_as_double(data.POWER_CYCLES);
    outHealth->powerOnHours = u128_low_as_double(data.POWER_ON_HOURS);
    outHealth->unsafeShutdowns = u128_low_as_double(data.UNSAFE_SHUTDOWNS);
    outHealth->mediaErrors = u128_low_as_double(data.MEDIA_ERRORS);
    outHealth->errorLogEntries = u128_low_as_double(data.NUM_ERROR_INFO_LOG_ENTRIES);
    return 0;
}
