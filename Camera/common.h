#import <Foundation/Foundation.h>
#import <CoreMediaIO/CoreMediaIO.h>
#import <CoreMediaIO/CMIOExtension.h>
#import <CoreVideo/CoreVideo.h>
#define HOST @"local.oshi.VanishCam"
#define EXT HOST @".Camera"
#define UID @"401AD7AE-BF4C-4AD4-9380-BC9048326156"
#define VC_WIDTH 1280
#define VC_HEIGHT 720
static inline CMTime duration(void){return CMTimeMake(1,30);}
static inline uint64_t nanos(CMTime t){return CMTimeConvertScale(t,1000000000,kCMTimeRoundingMethod_Default).value;}
