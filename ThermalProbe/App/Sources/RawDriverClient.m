#import "USBProbe.h"
#import <IOKit/IOKitLib.h>
#import "../../Shared/P2RawProtocol.h"

uint32_t P2DriverOpen(NSString **report) {
    NSMutableDictionary *matching = CFBridgingRelease(IOServiceMatching("IOUserService"));
    matching[@"IOPropertyMatch"] = @{@"IOUserClass": @"P2USBDriver"};
    io_iterator_t iterator = IO_OBJECT_NULL;
    kern_return_t result = IOServiceGetMatchingServices(kIOMainPortDefault, (__bridge_retained CFDictionaryRef)matching, &iterator);
    if (result) { *report = [NSString stringWithFormat:@"Raw driver discovery=0x%08x", result]; return 0; }
    io_service_t service;
    io_connect_t connection = IO_OBJECT_NULL;
    unsigned count = 0;
    while ((service = IOIteratorNext(iterator))) {
        ++count;
        result = IOServiceOpen(service, mach_task_self(), 0, &connection);
        IOObjectRelease(service);
        if (!result) break;
    }
    IOObjectRelease(iterator);
    *report = [NSString stringWithFormat:@"Raw driver matches=%u open=0x%08x", count, result];
    return connection;
}
void P2DriverClose(uint32_t connection) { if (connection) IOServiceClose(connection); }
NSData *P2DriverRead(uint32_t connection, NSString **report, uint64_t *sequence, uint64_t *captured, uint64_t *dropped) {
    struct P2RawResult *reply = calloc(1, sizeof(*reply));
    if (!reply) { *report = @"Raw capture allocation failed"; return nil; }
    size_t outputSize = sizeof(*reply);
    kern_return_t result = IOConnectCallStructMethod(connection, 0, NULL, 0, reply, &outputSize);
    *report = [NSString stringWithFormat:@"RAW call=0x%08x status=0x%08x stage=%u bytes=%u sequence=%llu packets=%u errors=%u malformed=%u complete=%u captured=%llu queueDrops=%llu transferErrors=%llu",
        result, reply->status, reply->stage, reply->byteCount, reply->sequence,
        reply->packets, reply->packetErrors, reply->malformed, reply->completeFrames,
        reply->capturedFrames, reply->queueDrops, reply->transferErrors];
    *sequence = reply->sequence; *captured = reply->capturedFrames; *dropped = reply->queueDrops;
    NSData *data = nil;
    if (!result && outputSize == sizeof(*reply) && reply->version == P2_RAW_PROTOCOL &&
        !reply->status && reply->byteCount == P2_RAW_BYTES && reply->completeFrames > 0)
        data = [NSData dataWithBytes:reply->raw length:P2_RAW_BYTES];
    free(reply);
    return data;
}
