#include <DriverKit/IOLib.h>
#include <DriverKit/IOMemoryMap.h>
#include <DriverKit/IOBufferMemoryDescriptor.h>
#include <USBDriverKit/IOUSBHostInterface.h>
#include <USBDriverKit/IOUSBHostPipe.h>
#include <os/log.h>
#include "P2USBDriver.h"
#include "P2UserClient.h"
#include "../Shared/UVCAssembler.hpp"

// USB 2 high-speed alternate 7: 3 transactions of 1024 bytes per microframe.
static constexpr uint32_t PacketCapacity = 3072;
static constexpr uint32_t PacketCount = 800;
struct P2USBDriver_IVars {
    IOUSBHostInterface *interface;
    IOUSBHostPipe *pipe;
    IOBufferMemoryDescriptor *control, *data, *frames;
    IOAddressSegment controlRange, dataRange, framesRange;
    UVCAssembler assembler;
    uint32_t status, stage;
    uint64_t sequence;
    bool opened, stopped;
};
bool P2USBDriver::init() {
    if (!super::init()) return false;
    ivars = IONewZero(P2USBDriver_IVars, 1);
    if (ivars) ivars->assembler.reset();
    return ivars != nullptr;
}
void P2USBDriver::free() {
    if (ivars) {
        OSSafeReleaseNULL(ivars->pipe); OSSafeReleaseNULL(ivars->control);
        OSSafeReleaseNULL(ivars->data); OSSafeReleaseNULL(ivars->frames);
        OSSafeReleaseNULL(ivars->interface);
        IODelete(ivars, P2USBDriver_IVars, 1);
    }
    super::free();
}
kern_return_t IMPL(P2USBDriver, Start) {
    auto result = Start(provider, SUPERDISPATCH);
    if (result) return result;
    ivars->interface = OSDynamicCast(IOUSBHostInterface, provider);
    if (!ivars->interface) return kIOReturnBadArgument;
    ivars->interface->retain();
    ivars->stage = 1;
    os_log(OS_LOG_DEFAULT, "P2USBDriver started on streaming interface");
    return RegisterService();
}
kern_return_t IMPL(P2USBDriver, Stop) {
    ivars->stopped = true;
    if (ivars->opened) { ivars->interface->Close(this, 0); ivars->opened = false; }
    return Stop(provider, SUPERDISPATCH);
}
kern_return_t IMPL(P2USBDriver, NewUserClient) {
    if (type != 0) return kIOReturnBadArgument;
    IOService *client = nullptr;
    auto result = Create(this, "UserClientProperties", &client);
    if (result) return result;
    *userClient = OSDynamicCast(P2UserClient, client);
    if (!*userClient) { client->release(); return kIOReturnError; }
    return kIOReturnSuccess;
}
static kern_return_t allocate(IOUSBHostInterface *interface, uint64_t length,
    IOBufferMemoryDescriptor **buffer, IOAddressSegment *range) {
    auto result = interface->CreateIOBuffer(kIOMemoryDirectionInOut, length, buffer);
    if (result) return result;
    result = (*buffer)->SetLength(length);
    if (result) return result;
    return (*buffer)->GetAddressRange(range);
}
kern_return_t P2USBDriver::Configure() {
    ivars->stage = 2;
    auto result = ivars->interface->Open(this, 0, nullptr);
    if (result) return result;
    ivars->opened = true;
    ivars->stage = 3;
    result = allocate(ivars->interface, 26, &ivars->control, &ivars->controlRange);
    if (result) return result;
    result = allocate(ivars->interface, PacketCapacity * PacketCount, &ivars->data, &ivars->dataRange);
    if (result) return result;
    result = allocate(ivars->interface, sizeof(IOUSBIsochronousFrame) * PacketCount, &ivars->frames, &ivars->framesRange);
    if (result) return result;
    auto *probe = reinterpret_cast<uint8_t *>(ivars->controlRange.address);
    memset(probe, 0, 26);
    probe[0] = 1; // Fix the requested frame interval.
    probe[2] = 1; probe[3] = 2; // YUY2, 256x384 (verified descriptors).
    const uint32_t interval = 400000, frameSize = P2_RAW_BYTES, payload = PacketCapacity;
    memcpy(probe + 4, &interval, 4); memcpy(probe + 18, &frameSize, 4); memcpy(probe + 22, &payload, 4);
    uint16_t transferred = 0;
    ivars->stage = 4;
    result = ivars->interface->DeviceRequest(0x21, 1, 0x0100, 1, 26, ivars->control, &transferred, 1000);
    if (result) return result;
    ivars->stage = 5;
    result = ivars->interface->DeviceRequest(0xa1, 0x81, 0x0100, 1, 26, ivars->control, &transferred, 1000);
    if (result) return result;
    uint32_t acceptedInterval = 0, acceptedSize = 0, acceptedPayload = 0;
    memcpy(&acceptedInterval, probe + 4, 4); memcpy(&acceptedSize, probe + 18, 4); memcpy(&acceptedPayload, probe + 22, 4);
    os_log(OS_LOG_DEFAULT, "P2USBDriver probe format=%u frame=%u interval=%u bytes=%u payload=%u", probe[2], probe[3], acceptedInterval, acceptedSize, acceptedPayload);
    if (transferred != 26 || probe[2] != 1 || probe[3] != 2 || acceptedInterval != interval ||
        acceptedSize != frameSize || acceptedPayload == 0 || acceptedPayload > PacketCapacity) return kIOReturnUnsupported;
    ivars->stage = 6;
    result = ivars->interface->DeviceRequest(0x21, 1, 0x0200, 1, 26, ivars->control, &transferred, 1000);
    if (result) return result;
    ivars->stage = 7;
    result = ivars->interface->SelectAlternateSetting(7);
    if (result) return result;
    ivars->stage = 8;
    return ivars->interface->CopyPipe(0x81, &ivars->pipe);
}
kern_return_t IMPL(P2USBDriver, ReadFrame) {
    if (ivars->stopped) return kIOReturnNotAttached;
    IOMemoryMap *mapping = nullptr;
    auto result = output->CreateMapping(0, 0, 0, sizeof(P2RawResult), 0, &mapping);
    if (result) return result;
    auto *reply = reinterpret_cast<P2RawResult *>(mapping->GetAddress());
    memset(reply, 0, sizeof(*reply));
    reply->version = P2_RAW_PROTOCOL;
    if (ivars->stage == 1) ivars->status = Configure();
    if (!ivars->status && ivars->pipe) {
        ivars->stage = 9;
        auto *frames = reinterpret_cast<IOUSBIsochronousFrame *>(ivars->framesRange.address);
        auto *bytes = reinterpret_cast<uint8_t *>(ivars->dataRange.address);
        // Bounded synchronous bursts are sufficient for an initial raw-frame proof.
        // Discard the partial frame left across the scheduling gap between reads.
        ivars->assembler.reset();
        for (unsigned attempt = 0; attempt < 3 && !reply->byteCount; ++attempt) {
            memset(frames, 0, sizeof(IOUSBIsochronousFrame) * PacketCount);
            for (unsigned i = 0; i < PacketCount; ++i) frames[i].requestCount = PacketCapacity;
            result = ivars->pipe->IsochIO(ivars->data, ivars->frames, 0, nullptr);
            if (result) { reply->status = result; break; }
            for (unsigned i = 0; i < PacketCount; ++i) {
                if (frames[i].status || frames[i].completeCount > PacketCapacity) {
                    ++reply->packetErrors; ivars->assembler.packetError(); continue;
                }
                ivars->assembler.consume(bytes + i * PacketCapacity, frames[i].completeCount, *reply);
            }
        }
        if (reply->byteCount) { reply->sequence = ++ivars->sequence; reply->status = 0; }
        else if (!reply->status) reply->status = kIOReturnUnderrun;
    } else reply->status = ivars->status ? ivars->status : kIOReturnNotReady;
    reply->stage = ivars->stage;
    mapping->release();
    return kIOReturnSuccess;
}
