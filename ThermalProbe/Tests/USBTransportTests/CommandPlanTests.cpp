#include "../../Shared/P2CommandPlan.hpp"
#include <assert.h>
#include <stdio.h>
int main() {
    static_assert(sizeof(P2CommandReply)==8192);
    P2CommandPlan p = {};
    assert(p.build(P2DeviceInfo,7,0,0));
    const uint8_t info[] = {0x05,0x84,7,0,0,0,0,16};
    assert(p.steps[1].mailbox==0x1d00 && !memcmp(p.steps[1].data,info,8));
    assert(p.steps[3].kind==P2CommandStep::read && p.steps[3].length==16);
    assert(p.build(P2PaletteSet,0,3,0));
    const uint8_t palette[] = {0x09,0xc4,0,0,0,0,0,1};
    assert(!memcmp(p.steps[1].data,palette,8)); assert(p.steps[3].data[0]==3);
    assert(p.build(P2MeasurementSet,3,128,0));
    const uint8_t ems[] = {0x14,0xc5,0,3,0,0,0,128};
    assert(!memcmp(p.steps[1].data,ems,8));
    assert(p.build(P2MeasurementGet,1,0,0));
    assert(p.steps[2].data[7]==2 && p.steps[4].mailbox==0x1d10);
    assert(p.build(P2Point,(256<<16)|192,0,0));
    const uint8_t point[] = {0x11,0x86,0,0,1,0,0,192};
    assert(!memcmp(p.steps[1].data,point,8));
    assert(p.build(P2ZoomPointOut,1,4,(1<<16)|1));
    assert(p.steps[1].data[0]==0x12 && p.steps[1].data[1]==4);
    assert(p.steps[1].data[2]==1 && p.steps[1].data[3]==4);
    assert(!p.build(P2PaletteSet,0,2,0));
    assert(!p.build(P2MeasurementSet,3,0,0));
    assert(!p.build(P2MeasurementSet,3,129,0));
    assert(!p.build(P2AutoShutterSet,3,0,0));
    assert(!p.build(P2AutoShutterSet,1,4,0));
    assert(!p.build(P2ImageSet,0,4,0));
    assert(!p.build(P2Point,0,0,0));
    assert(!p.build(P2Rectangle,(2<<16)|2,(1<<16)|1,0));
    assert(!p.build(P2Calibrate,1,0,0)); // factory OOC deliberately excluded
    assert(!p.build(0x0805,0,0,0)); // no ROM reset escape
    assert(!p.build(0xc201,0,0,0)); // no flash write escape
    assert(!p.build(P2ImageGet,UINT64_MAX,0,0));
    for (unsigned op=1; op<=28; ++op) {
        unsigned arg=0,v=0,e=0;
        if(op==P2PaletteSet) v=1;
        if(op==P2Point || op==P2Line || op==P2Rectangle) {arg=(1<<16)|1; if(op!=P2Point) v=(2<<16)|2;}
        if(op>=P2ZoomIn && op<=P2ZoomPointOut) {v=1; if(op>=P2ZoomPointIn)e=(1<<16)|1;}
        assert(p.build(op,arg,v,e)); assert(p.count<=8);
        for(unsigned i=0;i<p.count;++i) assert(p.steps[i].length<=64);
    }
    puts("Command codec tests passed: endian golden vectors, all operations, ranges, maintenance exclusion");
}
