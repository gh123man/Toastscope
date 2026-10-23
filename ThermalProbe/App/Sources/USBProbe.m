#import "USBProbe.h"
#import <dlfcn.h>
#import <mach/mach.h>
#import <unistd.h>
#import <errno.h>

// Runtime-only declaration using the published macOS signature. This framework
// is private on iPhone; availability and behavior must be tested on the device.
@interface NSObject (ThermalUSBHostDiagnostic)
- (instancetype)initWithIOService:(mach_port_t)service options:(NSUInteger)options
    queue:(dispatch_queue_t)queue error:(NSError **)error interestHandler:(id)handler;
- (void)destroy;
@end

typedef struct {
    kern_return_t (*getClass)(mach_port_t, char *);
    boolean_t (*conforms)(mach_port_t, const char *);
    kern_return_t (*properties)(mach_port_t, CFMutableDictionaryRef *, CFAllocatorRef, uint32_t);
    kern_return_t (*children)(mach_port_t, const char *, mach_port_t *);
    mach_port_t (*next)(mach_port_t);
    kern_return_t (*release)(mach_port_t);
    kern_return_t (*open)(mach_port_t, mach_port_t, uint32_t, mach_port_t *);
    kern_return_t (*close)(mach_port_t);
    kern_return_t (*createPlugin)(mach_port_t, CFUUIDRef, CFUUIDRef, void ***, SInt32 *);
    kern_return_t (*destroyPlugin)(void **);
} ProbeAPI;

static void InspectNode(ProbeAPI *api, mach_port_t service, NSUInteger depth,
                        NSUInteger *remaining, NSMutableString *report) {
    if (!*remaining || depth > 5) return;
    --*remaining;
    char className[128] = {0};
    api->getClass(service, className);
    [report appendFormat:@"Node depth=%lu class=%s\n", (unsigned long)depth, className];
    CFMutableDictionaryRef properties = NULL;
    kern_return_t rc = api->properties(service, &properties, kCFAllocatorDefault, 0);
    [report appendFormat:@"  registry properties=0x%08x\n", rc];
    if (properties) {
        NSDictionary *values = CFBridgingRelease(properties);
        // Keep serial numbers and unrelated device properties out of the report.
        NSSet *allowed = [NSSet setWithArray:@[@"idVendor", @"idProduct", @"bDeviceClass",
            @"bInterfaceClass", @"bInterfaceSubClass", @"bInterfaceProtocol", @"bInterfaceNumber",
            @"bConfigurationValue", @"IOUserClientClass", @"IOUserClientEntitlements",
            @"IOUserClientEntitlementsRequired", @"IOCFPlugInTypes", @"CFBundleIdentifier",
            @"IOProviderClass", @"IOClass", @"IOClassNameOverride"]];
        [report appendFormat:@"  visible property names=%@\n", [[values allKeys] sortedArrayUsingSelector:@selector(compare:)]];
        for (NSString *key in [[values allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
            if ([allowed containsObject:key]) [report appendFormat:@"  %@=%@\n", key, values[key]];
        }
    }
    BOOL device = api->conforms(service, "IOUSBHostDevice");
    BOOL interface = api->conforms(service, "IOUSBHostInterface");
    if (device || interface) {
        mach_port_t connection = 0;
        rc = api->open(service, mach_task_self(), 0, &connection);
        [report appendFormat:@"  IOServiceOpen(type=0)=0x%08x (%s)\n", rc, mach_error_string(rc)];
        if (rc == KERN_SUCCESS) api->close(connection);
        if (api->createPlugin && api->destroyPlugin) {
            // Use the legacy plug-in path used by libusb, with SDK-defined UUIDs.
            CFUUIDRef kind = CFUUIDCreateFromString(NULL, device ?
                CFSTR("9dc7b780-9ec0-11d4-a54f-000a27052861") :
                CFSTR("2d9786c6-9ef3-11d4-ad51-000a27052861"));
            CFUUIDRef pluginID = CFUUIDCreateFromString(NULL, CFSTR("c244e858-109c-11d4-91d4-0050e4c6426f"));
            void **plugin = NULL; SInt32 score = 0;
            rc = api->createPlugin(service, kind, pluginID, &plugin, &score);
            [report appendFormat:@"  Legacy USB plug-in create=0x%08x (%s), interface=%@\n",
                rc, mach_error_string(rc), plugin ? @"YES" : @"NO"];
            if (plugin) api->destroyPlugin(plugin);
            CFRelease(kind); CFRelease(pluginID);
        }
        Class hostClass = NSClassFromString(device ? @"IOUSBHostDevice" : @"IOUSBHostInterface");
        SEL selector = @selector(initWithIOService:options:queue:error:interestHandler:);
        if (hostClass && [hostClass instancesRespondToSelector:selector] &&
            [hostClass instancesRespondToSelector:@selector(destroy)]) {
            NSError *error = nil;
            @try {
                // No capture/seize option, reset, or vendor command. Initialization
                // may read standard USB descriptors using the system framework.
                id host = [[hostClass alloc] initWithIOService:service options:0
                    queue:nil error:&error interestHandler:nil];
                [report appendFormat:@"  Private %@ initialization: %@; error=%@\n",
                    NSStringFromClass(hostClass), host ? @"SUCCESS" : @"FAILED", error];
                if (host) [host destroy];
            } @catch (NSException *exception) {
                [report appendFormat:@"  Private framework exception=%@ %@\n", exception.name, exception.reason];
            }
        } else [report appendString:@"  Private USB host initializer unavailable\n"];
    }
    mach_port_t iterator = 0;
    rc = api->children(service, "IOService", &iterator);
    if (rc == KERN_SUCCESS && iterator) {
        mach_port_t child;
        while (*remaining && (child = api->next(iterator))) {
            InspectNode(api, child, depth + 1, remaining, report);
            api->release(child);
        }
        api->release(iterator);
    }
}

NSString *ThermalUSBProbe(void) {
    NSMutableString *report = [NSMutableString stringWithString:
        @"USB diagnostic v3: camera subtree, sandbox checks for actual client classes, private host initialization. No vendor commands or firmware writes.\n"];
    // Keep Objective-C framework code loaded for the lifetime of the process.
    static void *hostLibrary;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        hostLibrary = dlopen("/System/Library/PrivateFrameworks/IOUSBHost.framework/IOUSBHost", RTLD_NOW);
    });
    [report appendFormat:@"Private IOUSBHost framework loaded=%@\n", hostLibrary ? @"YES" : @"NO"];
    void *sandbox = dlopen("/usr/lib/system/libsystem_sandbox.dylib", RTLD_LAZY);
    int (*check)(pid_t, const char *, int, ...) = sandbox ? dlsym(sandbox, "sandbox_check") : NULL;
    const int *noReport = sandbox ? dlsym(sandbox, "SANDBOX_CHECK_NO_REPORT") : NULL;
    if (check && noReport) {
        // Filter 13 and signature are also declared in WebKit's SandboxSPI.h.
        // This queries our own sandbox and does not change policy or privileges.
        for (NSString *name in @[@"AppleUSBHostFrameworkDeviceClient", @"AppleUSBHostFrameworkInterfaceClient",
                                 @"AppleUSBHostDeviceUserClient", @"AppleUSBHostInterfaceUserClient",
                                 @"IOSurfaceRootUserClient", @"ThermalProbeNonexistentClient"]) {
            errno = 0;
            int result = check(getpid(), "iokit-open", 13 | *noReport, name.UTF8String);
            [report appendFormat:@"sandbox_check iokit-open %@: result=%d errno=%d\n", name, result, errno];
        }
        [report appendString:@"Sandbox query: 0=allowed, positive=denied, -1=error. Allowed does not prove driver access. IOSurface is a policy-only control; it is not opened.\n"];
    } else [report appendString:@"sandbox_check unavailable\n"];
    if (sandbox) dlclose(sandbox);
    void *lib = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
    if (!lib) return [report stringByAppendingString:@"IOKit cannot be loaded.\n"];
    CFMutableDictionaryRef (*matching)(const char *) = dlsym(lib, "IOServiceMatching");
    kern_return_t (*services)(mach_port_t, CFDictionaryRef, mach_port_t *) = dlsym(lib, "IOServiceGetMatchingServices");
    ProbeAPI api = {
        .getClass = dlsym(lib, "IOObjectGetClass"), .conforms = dlsym(lib, "IOObjectConformsTo"),
        .properties = dlsym(lib, "IORegistryEntryCreateCFProperties"),
        .children = dlsym(lib, "IORegistryEntryGetChildIterator"),
        .next = dlsym(lib, "IOIteratorNext"), .release = dlsym(lib, "IOObjectRelease"),
        .open = dlsym(lib, "IOServiceOpen"), .close = dlsym(lib, "IOServiceClose"),
        .createPlugin = dlsym(lib, "IOCreatePlugInInterfaceForService"),
        .destroyPlugin = dlsym(lib, "IODestroyPlugInInterface")
    };
    if (!matching || !services || !api.getClass || !api.conforms || !api.properties ||
        !api.children || !api.next || !api.release || !api.open || !api.close) {
        dlclose(lib); return [report stringByAppendingString:@"Required IOKit functions unavailable.\n"];
    }
    CFMutableDictionaryRef query = matching("IOUSBHostDevice");
    if (!query) { dlclose(lib); return [report stringByAppendingString:@"Matching dictionary unavailable\n"]; }
    CFDictionarySetValue(query, CFSTR("IOPropertyMatch"), (__bridge CFDictionaryRef)@{@"idVendor":@0x0bda, @"idProduct":@0x5830});
    mach_port_t iterator = 0;
    kern_return_t rc = services(0, query, &iterator);
    [report appendFormat:@"P2 Pro matching=0x%08x (%s)\n", rc, mach_error_string(rc)];
    unsigned count = 0;
    if (rc == KERN_SUCCESS && iterator) {
        mach_port_t service;
        NSUInteger remaining = 64;
        while (remaining && (service = api.next(iterator))) {
            count++;
            InspectNode(&api, service, 0, &remaining, report);
            api.release(service);
        }
        api.release(iterator);
    }
    [report appendFormat:@"Matching P2 Pro devices=%u\n", count];
    [report appendString:@"A successful open is not proof of streaming. A missing match alone does not prove disconnected hardware.\n"];
    dlclose(lib);
    return report;
}
