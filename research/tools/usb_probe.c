#include <libusb.h>
#include <stdio.h>
#include <stdlib.h>

// Read descriptors only: no vendor commands, reset, or firmware writes.
int main(void) {
    libusb_context *ctx = NULL;
    libusb_device **list = NULL;
    if (libusb_init(&ctx)) return 1;
    ssize_t count = libusb_get_device_list(ctx, &list);
    int found = 0;
    for (ssize_t n = 0; n < count; n++) {
        struct libusb_device_descriptor d;
        if (libusb_get_device_descriptor(list[n], &d)) continue;
        if (d.idVendor != 0x0bda || d.idProduct != 0x5830) continue;
        found = 1;
        printf("P2 Pro %04x:%04x USB=%04x firmware=%04x class=%02x/%02x/%02x configurations=%u speed=%d\n", d.idVendor, d.idProduct, d.bcdUSB, d.bcdDevice, d.bDeviceClass, d.bDeviceSubClass, d.bDeviceProtocol, d.bNumConfigurations, libusb_get_device_speed(list[n]));
        for (int c = 0; c < d.bNumConfigurations; c++) {
            struct libusb_config_descriptor *cfg = NULL;
            int rc = libusb_get_config_descriptor(list[n], c, &cfg);
            if (rc) { printf("configuration error: %s\n", libusb_error_name(rc)); continue; }
            printf("config=%u interfaces=%u power=%umA attributes=%02x\n", cfg->bConfigurationValue, cfg->bNumInterfaces, cfg->MaxPower * 2, cfg->bmAttributes);
            for (int i = 0; i < cfg->bNumInterfaces; i++) {
                for (int a = 0; a < cfg->interface[i].num_altsetting; a++) {
                    const struct libusb_interface_descriptor *it = &cfg->interface[i].altsetting[a];
                    printf(" interface=%u alternate=%u class=%02x subclass=%02x protocol=%02x endpoints=%u\n", it->bInterfaceNumber, it->bAlternateSetting, it->bInterfaceClass, it->bInterfaceSubClass, it->bInterfaceProtocol, it->bNumEndpoints);
                    printf("  extra=");
                    for (int b=0; b<it->extra_length; b++) printf("%02x", it->extra[b]);
                    printf("\n");
                    for (int e = 0; e < it->bNumEndpoints; e++) {
                        const struct libusb_endpoint_descriptor *ep = &it->endpoint[e];
                        printf("  endpoint=%02x attributes=%02x packet=%u interval=%u\n", ep->bEndpointAddress, ep->bmAttributes, ep->wMaxPacketSize, ep->bInterval);
                    }
                }
            }
            libusb_free_config_descriptor(cfg);
        }
        libusb_device_handle *h = NULL;
        int rc = libusb_open(list[n], &h);
        printf("open=%s\n", libusb_error_name(rc));
        if (h) libusb_close(h);
    }
    libusb_free_device_list(list, 1);
    libusb_exit(ctx);
    return found ? 0 : 2;
}
