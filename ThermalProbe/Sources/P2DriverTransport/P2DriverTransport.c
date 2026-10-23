#include "include/P2DriverTransport.h"
#include "../../Shared/P2RawProtocol.h"
#include "../../Shared/P2CommandProtocol.h"
#include <IOKit/IOKitLib.h>
#include <CoreFoundation/CoreFoundation.h>
#include <stdlib.h>
#include <string.h>
uint32_t P2TransportOpen(uint32_t *connection) {
    if (!connection) return kIOReturnBadArgument;
    *connection = 0;
    CFMutableDictionaryRef match = IOServiceMatching("IOUserService");
    if (!match) return kIOReturnNoMemory;
    const void *key = CFSTR("IOUserClass"), *value = CFSTR("P2USBDriver");
    CFDictionaryRef props = CFDictionaryCreate(NULL, &key, &value, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFDictionarySetValue(match, CFSTR("IOPropertyMatch"), props); CFRelease(props);
    io_iterator_t iterator = 0;
    kern_return_t result = IOServiceGetMatchingServices(kIOMainPortDefault, match, &iterator);
    if (result) return result;
    result = kIOReturnNotFound;
    io_service_t service;
    while ((service = IOIteratorNext(iterator))) {
        result = IOServiceOpen(service, mach_task_self(), 0, connection);
        IOObjectRelease(service);
        if (!result) break;
    }
    IOObjectRelease(iterator);
    return result;
}
void P2TransportClose(uint32_t connection) { if (connection) IOServiceClose(connection); }
uint32_t P2TransportRead(uint32_t connection, uint8_t *bytes, size_t capacity, P2TransportFrameStats *stats) {
    if (!bytes || capacity != P2_RAW_BYTES || !stats) return kIOReturnBadArgument;
    memset(stats,0,sizeof(*stats));
    struct P2RawResult *reply = calloc(1,sizeof(*reply));
    if (!reply) return kIOReturnNoMemory;
    size_t size = sizeof(*reply);
    kern_return_t result = IOConnectCallStructMethod(connection,0,NULL,0,reply,&size);
    if (!result && (size != sizeof(*reply) || reply->version != P2_RAW_PROTOCOL || (reply->byteCount && reply->byteCount != P2_RAW_BYTES))) result = kIOReturnBadMessageID;
    if (!result) {
        stats->status=reply->status; stats->stage=reply->stage; stats->byteCount=reply->byteCount;
        stats->packetErrors=reply->packetErrors; stats->malformed=reply->malformed;
        stats->sequence=reply->sequence; stats->captured=reply->capturedFrames; stats->dropped=reply->queueDrops; stats->transferErrors=reply->transferErrors;
        if (!reply->status && reply->byteCount == P2_RAW_BYTES) memcpy(bytes,reply->raw,P2_RAW_BYTES);
    }
    free(reply); return result;
}
uint32_t P2TransportCommand(uint32_t connection, uint64_t operation, uint64_t parameter, uint64_t value, uint64_t extra, uint64_t ticket, P2TransportCommandResult *out) {
    if (!out) return kIOReturnBadArgument;
    memset(out,0,sizeof(*out));
    struct P2CommandReply *reply = calloc(1,sizeof(*reply));
    if (!reply) return kIOReturnNoMemory;
    uint64_t input[] = {operation,parameter,value,extra,ticket}; size_t size = sizeof(*reply);
    kern_return_t result = IOConnectCallMethod(connection,1,input,5,NULL,0,NULL,NULL,reply,&size);
    if (!result && (size != sizeof(*reply) || reply->version != P2_COMMAND_PROTOCOL || reply->length > 64)) result=kIOReturnBadMessageID;
    if (!result) {
        out->status=reply->status; out->cameraStatus=reply->cameraStatus; out->length=reply->length; out->ticket=reply->ticket;
        memcpy(out->data,reply->data,reply->length);
    }
    free(reply); return result;
}
