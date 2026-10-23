#include <DriverKit/IOLib.h>
#include <DriverKit/IOMemoryMap.h>
#include <DriverKit/IOBufferMemoryDescriptor.h>
#include <USBDriverKit/IOUSBHostInterface.h>
#include <USBDriverKit/USBDriverKitDefs.h>
#include <USBDriverKit/IOUSBHostPipe.h>
#include <os/log.h>
#include <time.h>
#include "../Shared/P2CommandPlan.hpp"
#include "P2USBDriver.h"
#include "P2UserClient.h"
#include "../Shared/UVCAssembler.hpp"
#include "../Shared/P2FrameQueue.hpp"

// USB 2 high-speed alternate 7: 3 transactions of 1024 bytes per microframe.
static constexpr uint32_t PacketCapacity = 3072;
// Four queued 20 ms transfers keep 80 ms scheduled on the high-speed bus.
static constexpr uint32_t PacketCount = 160;
static constexpr unsigned TransferCount = 4;
struct Transfer {
    IOBufferMemoryDescriptor *data, *frames;
    IOAddressSegment dataRange, framesRange;
    OSAction *action;
    IOReturn status;
    bool ready;
};
struct P2USBDriver_IVars {
    IOUSBHostDevice *device;
    IOUSBHostInterface *interface;
    IOUSBHostPipe *pipe;
    IOBufferMemoryDescriptor *control;
    IOAddressSegment controlRange;
    Transfer transfers[TransferCount];
    unsigned nextCompletion;
    P2FrameQueue queue;
    P2RawResult assembly;
    uint64_t transferErrors;
    UVCAssembler assembler;
    uint32_t status, stage;
    bool opened, deviceOpened, stopped;
    P2CommandPlan commandPlan;
    P2CommandReply commandReply;
    unsigned commandStep;
    uint64_t commandDeadline, nextTicket;
    bool commandActive, commandTimedOut;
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
        for (auto &transfer : ivars->transfers) {
            OSSafeReleaseNULL(transfer.action);
            OSSafeReleaseNULL(transfer.data); OSSafeReleaseNULL(transfer.frames);
        }
        OSSafeReleaseNULL(ivars->interface); OSSafeReleaseNULL(ivars->device);
        IODelete(ivars, P2USBDriver_IVars, 1);
    }
    super::free();
}
kern_return_t IMPL(P2USBDriver, Start) {
    auto result = Start(provider, SUPERDISPATCH);
    if (result) return result;
    ivars->device = OSDynamicCast(IOUSBHostDevice, provider);
    if (!ivars->device) return kIOReturnBadArgument;
    ivars->device->retain();
    ivars->stage = 1;
    os_log(OS_LOG_DEFAULT, "P2USBDriver started on camera device");
    return RegisterService();
}
kern_return_t IMPL(P2USBDriver, Stop) {
    ivars->stopped = true;
    if (ivars->pipe) ivars->pipe->Abort(kIOUSBAbortSynchronous, kIOReturnAborted, nullptr);
    for (auto &transfer : ivars->transfers) OSSafeReleaseNULL(transfer.action);
    if (ivars->opened) { ivars->interface->Close(this, 0); ivars->opened = false; }
    if (ivars->deviceOpened) { ivars->device->Close(this, 0); ivars->deviceOpened = false; }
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
    // Own the exact camera before the system UVC driver claims its interfaces.
    ivars->stage = 20;
    auto result = ivars->device->Open(this, 0, 0);
    if (result) return result;
    ivars->deviceOpened = true;
    ivars->stage = 21;
    result = ivars->device->SetConfiguration(1, false);
    if (result) return result;
    ivars->stage = 22;
    uintptr_t iterator = 0;
    result = ivars->device->CreateInterfaceIterator(&iterator);
    if (result) return result;
    for (unsigned i = 0; i < 8; ++i) {
        IOUSBHostInterface *candidate = nullptr;
        result = ivars->device->CopyInterface(iterator, &candidate);
        if (result || !candidate) break;
        const auto *configuration = candidate->CopyConfigurationDescriptor();
        const auto *descriptor = configuration ? candidate->GetInterfaceDescriptor(configuration) : nullptr;
        bool matches = descriptor && descriptor->bInterfaceNumber == 1 &&
            descriptor->bInterfaceClass == 0x0e && descriptor->bInterfaceSubClass == 2;
        if (configuration) IOUSBHostFreeDescriptor(configuration);
        if (matches) { ivars->interface = candidate; break; }
        candidate->release();
    }
    ivars->device->DestroyInterfaceIterator(iterator);
    if (!ivars->interface) return kIOReturnNotFound;
    ivars->stage = 2;
    result = ivars->interface->Open(this, 0, nullptr);
    if (result) return result;
    ivars->opened = true;
    ivars->stage = 3;
    result = allocate(ivars->interface, 64, &ivars->control, &ivars->controlRange);
    if (result) return result;
    for (unsigned i = 0; i < TransferCount; ++i) {
        auto &transfer = ivars->transfers[i];
        result = allocate(ivars->interface, PacketCapacity * PacketCount, &transfer.data, &transfer.dataRange);
        if (result) return result;
        result = allocate(ivars->interface, sizeof(IOUSBIsochronousFrame) * PacketCount, &transfer.frames, &transfer.framesRange);
        if (result) return result;
        result = CreateActionTransferComplete(sizeof(unsigned), &transfer.action);
        if (result) return result;
        *static_cast<unsigned *>(transfer.action->GetReference()) = i;
    }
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
    result = ivars->interface->CopyPipe(0x81, &ivars->pipe);
    if (result) return result;
    ivars->stage = 9;
    for (unsigned i = 0; i < TransferCount; ++i) {
        result = Submit(i);
        if (result) return result;
    }
    return kIOReturnSuccess;
}
kern_return_t P2USBDriver::Submit(unsigned slot) {
    auto &transfer = ivars->transfers[slot];
    auto *frames = reinterpret_cast<IOUSBIsochronousFrame *>(transfer.framesRange.address);
    memset(frames, 0, sizeof(IOUSBIsochronousFrame) * PacketCount);
    for (unsigned i = 0; i < PacketCount; ++i) frames[i].requestCount = PacketCapacity;
    // On XHCI, zero appends at the next available frame after queued transfers.
    return ivars->pipe->IsochIO(transfer.data, transfer.frames, 0, transfer.action);
}
void IMPL(P2USBDriver, TransferComplete) {
    if (ivars->stopped || ivars->status) return;
    unsigned slot = *static_cast<unsigned *>(action->GetReference());
    if (slot >= TransferCount) return;
    ivars->transfers[slot].status = status;
    ivars->transfers[slot].ready = true;
    // Drain in submission order even if completion messages arrive out of order.
    while (ivars->transfers[ivars->nextCompletion].ready) {
        unsigned index = ivars->nextCompletion;
        auto &transfer = ivars->transfers[index];
        transfer.ready = false;
        auto &assembly = ivars->assembly;
        if (transfer.status) {
            ++ivars->transferErrors;
            ivars->assembler.packetError();
        }
        auto *frames = reinterpret_cast<IOUSBIsochronousFrame *>(transfer.framesRange.address);
        auto *bytes = reinterpret_cast<uint8_t *>(transfer.dataRange.address);
        for (unsigned i = 0; i < PacketCount; ++i) {
            if (frames[i].status || frames[i].completeCount > PacketCapacity) {
                ++assembly.packetErrors; ivars->assembler.packetError(); continue;
            }
            assembly.byteCount = 0;
            ivars->assembler.consume(bytes + i * PacketCapacity, frames[i].completeCount, assembly);
            if (assembly.byteCount == P2_RAW_BYTES) ivars->queue.push(assembly);
        }
        // Preserve partial UVC frames between transfers; no deliberate gaps.
        auto result = Submit(index);
        if (result) { ivars->status = result; ++ivars->transferErrors; return; }
        ivars->nextCompletion = (index + 1) % TransferCount;
    }
}
kern_return_t IMPL(P2USBDriver, ReadFrame) {
    if (ivars->stopped) return kIOReturnNotAttached;
    IOMemoryMap *mapping = nullptr;
    auto result = output->CreateMapping(0, 0, 0, sizeof(P2RawResult), 0, &mapping);
    if (result) return result;
    auto *reply = reinterpret_cast<P2RawResult *>(mapping->GetAddress());
    memset(reply, 0, sizeof(*reply));
    if (ivars->stage == 1) ivars->status = Configure();
    bool available = !ivars->status && ivars->queue.pop(*reply);
    reply->version = P2_RAW_PROTOCOL;
    reply->status = ivars->status ? ivars->status : (available ? 0 : kIOReturnNotReady);
    reply->stage = ivars->stage;
    reply->capturedFrames = ivars->queue.captured;
    reply->queueDrops = ivars->queue.dropped;
    reply->transferErrors = ivars->transferErrors;
    reply->packets = ivars->assembly.packets;
    reply->packetErrors = ivars->assembly.packetErrors;
    reply->malformed = ivars->assembly.malformed;
    reply->completeFrames = ivars->assembly.completeFrames;
    mapping->release();
    return kIOReturnSuccess;
}

// Commands advance one USB operation per RPC. Busy polling never sleeps on the
// driver's dispatch queue, so isochronous completions continue during commands.
kern_return_t IMPL(P2USBDriver, Command) {
    if (ivars->stopped) return kIOReturnNotAttached;
    if (ivars->stage != 9 || ivars->status) return kIOReturnNotReady;
    uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    if (ivars->commandActive && now >= ivars->commandDeadline) {
        ivars->commandActive = false; ivars->commandReply.status = kIOReturnTimeout; ivars->commandTimedOut = true;
    }
    if (operation) {
        if (ivars->commandTimedOut) return kIOReturnNotResponding;
        if (ticket) return kIOReturnBadArgument;
        if (ivars->commandActive) return kIOReturnBusy;
        P2CommandPlan plan = {};
        if (!plan.build(operation, parameter, value, extra)) return kIOReturnBadArgument;
        ivars->commandPlan = plan;
        ivars->commandReply = {};
        ivars->commandReply.version = P2_COMMAND_PROTOCOL;
        ivars->commandReply.ticket = ++ivars->nextTicket;
        ivars->commandReply.status = kIOReturnNotReady;
        ivars->commandStep = 0;
        ivars->commandDeadline = now + 5000000000ULL;
        ivars->commandActive = true;
    } else {
        if (parameter || value || extra || !ticket || ticket != ivars->commandReply.ticket) return kIOReturnBadArgument;
    }
    if (ivars->commandActive) {
        auto &step = ivars->commandPlan.steps[ivars->commandStep];
        auto *buffer = reinterpret_cast<uint8_t *>(ivars->controlRange.address);
        memset(buffer, 0, 64);
        bool writing = step.kind == P2CommandStep::write;
        if (writing) memcpy(buffer, step.data, step.length);
        uint16_t transferred = 0;
        // The same camera-owned control pipe handles the mailbox wIndex, which
        // is an internal address, not an interface number.
        auto result = ivars->interface->DeviceRequest(writing ? 0x41 : 0xc1,
            writing ? 0x45 : 0x44, 0x78, step.mailbox, step.length,
            ivars->control, &transferred, 100);
        if (!result && transferred != step.length) result = kIOReturnUnderrun;
        bool advance = !result;
        if (!result && step.kind == P2CommandStep::ready) {
            ivars->commandReply.cameraStatus = buffer[0];
            if (buffer[0] & 0xfc) result = kIOReturnIOError;
            else if (buffer[0] & 3) advance = false;
        } else if (!result && step.kind == P2CommandStep::read) {
            ivars->commandReply.length = step.length;
            memcpy(ivars->commandReply.data, buffer, step.length);
        }
        if (result) { ivars->commandReply.status = result; ivars->commandActive = false; }
        else if (advance && ++ivars->commandStep == ivars->commandPlan.count) {
            ivars->commandReply.status = 0; ivars->commandActive = false;
        }
    }
    IOMemoryMap *mapping = nullptr;
    auto result = output->CreateMapping(0,0,0,sizeof(P2CommandReply),0,&mapping);
    if (result) return result;
    memcpy(reinterpret_cast<void *>(mapping->GetAddress()), &ivars->commandReply, sizeof(P2CommandReply));
    mapping->release();
    return kIOReturnSuccess;
}
