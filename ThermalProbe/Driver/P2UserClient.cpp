#include <DriverKit/IOLib.h>
#include "P2UserClient.h"
#include "P2USBDriver.h"
#include "../Shared/P2RawProtocol.h"
#include "../Shared/P2CommandProtocol.h"
struct P2UserClient_IVars { P2USBDriver *driver; };
bool P2UserClient::init() {
    if (!super::init()) return false;
    ivars = IONewZero(P2UserClient_IVars, 1);
    return ivars != nullptr;
}
void P2UserClient::free() {
    if (ivars) { OSSafeReleaseNULL(ivars->driver); IODelete(ivars, P2UserClient_IVars, 1); }
    super::free();
}
kern_return_t IMPL(P2UserClient, Start) {
    auto result = Start(provider, SUPERDISPATCH);
    if (result) return result;
    ivars->driver = OSDynamicCast(P2USBDriver, provider);
    if (!ivars->driver) return kIOReturnBadArgument;
    ivars->driver->retain();
    return kIOReturnSuccess;
}
kern_return_t IMPL(P2UserClient, Stop) {
    OSSafeReleaseNULL(ivars->driver);
    return Stop(provider, SUPERDISPATCH);
}
kern_return_t P2UserClient::ExternalMethod(uint64_t selector, IOUserClientMethodArguments *args,
    const IOUserClientMethodDispatch *, OSObject *, void *) {
    if (!args || args->completion || args->scalarOutputCount || args->structureInput || args->structureInputDescriptor || !args->structureOutputDescriptor)
        return kIOReturnBadArgument;
    if (!ivars->driver) return kIOReturnNotReady;
    if (selector == 0 && args->scalarInputCount == 0 && args->structureOutputMaximumSize == sizeof(P2RawResult))
        return ivars->driver->ReadFrame(args->structureOutputDescriptor);
    if (selector == 1 && args->scalarInputCount == 5 && args->structureOutputMaximumSize == sizeof(P2CommandReply))
        return ivars->driver->Command(args->scalarInput[0],args->scalarInput[1],args->scalarInput[2],args->scalarInput[3],args->scalarInput[4],args->structureOutputDescriptor);
    return kIOReturnBadArgument;
}
