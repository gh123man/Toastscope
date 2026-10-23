#import <Foundation/Foundation.h>
NSString *ThermalUSBProbe(void);
uint32_t P2DriverOpen(NSString **report);
void P2DriverClose(uint32_t connection);
NSData * _Nullable P2DriverRead(uint32_t connection, NSString **report);
