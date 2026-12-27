#import "common.h"
#import <AppKit/AppKit.h>
#import <SystemExtensions/SystemExtensions.h>
#import <Security/Security.h>

static CMSimpleQueueRef queue;
static CMIOStreamID stream;
static CMIODeviceID camera;

static NSData *ids(CMIOObjectID obj,UInt32 prop,UInt32 scope){
    CMIOObjectPropertyAddress addr={prop,scope,kCMIOObjectPropertyElementMain};
    UInt32 size=0;
    if(CMIOObjectGetPropertyDataSize(obj,&addr,0,NULL,&size)||!size)return nil;
    NSMutableData *d=[NSMutableData dataWithLength:size];
    if(CMIOObjectGetPropertyData(obj,&addr,0,NULL,size,&size,d.mutableBytes))return nil;
    d.length=size;
    return d;
}
int vc_open(void){
    @autoreleasepool {
        if(queue)return 1;
        NSData *devs=ids(kCMIOObjectSystemObject,kCMIOHardwarePropertyDevices,kCMIOObjectPropertyScopeGlobal);
        for(unsigned i=0;i<devs.length/4;i++){
            CMIODeviceID dev=((UInt32*)devs.bytes)[i];
            CMIOObjectPropertyAddress a={kCMIODevicePropertyDeviceUID,kCMIOObjectPropertyScopeGlobal,0};
            CFStringRef uid=NULL; UInt32 used=0;
            if(CMIOObjectGetPropertyData(dev,&a,0,NULL,sizeof(uid),&used,&uid)||!uid)continue;
            if([CFBridgingRelease(uid) caseInsensitiveCompare:UID]!=NSOrderedSame)continue;
            NSData *streams=ids(dev,kCMIODevicePropertyStreams,kCMIODevicePropertyScopeOutput);
            if(!streams.length)streams=ids(dev,kCMIODevicePropertyStreams,kCMIOObjectPropertyScopeGlobal);
            for(unsigned j=0;j<streams.length/4;j++){
                CMIOStreamID sid=((UInt32*)streams.bytes)[j];
                NSData *dir=ids(sid,kCMIOStreamPropertyDirection,kCMIOObjectPropertyScopeGlobal);
                if(dir.length!=4||*(UInt32*)dir.bytes!=0)continue;
                CMSimpleQueueRef q=NULL;
                if(CMIOStreamCopyBufferQueue(sid,NULL,NULL,&q)||!q)continue;
                if(CMIODeviceStartStream(dev,sid)){CFRelease(q);continue;}
                stream=sid;camera=dev;queue=q;return 1;
            }
        }
        return 0;
    }
}
void vc_close(void){
    if(queue){CMIODeviceStopStream(camera,stream);CFRelease(queue);queue=NULL;}
}
static CMSampleBufferRef sampleFor(const uint8_t *bytes){
    CVPixelBufferRef buf=NULL;
    NSDictionary *attrs=@{(id)kCVPixelBufferIOSurfacePropertiesKey:@{}};
    if(CVPixelBufferCreate(NULL,VC_WIDTH,VC_HEIGHT,kCVPixelFormatType_32BGRA,(__bridge CFDictionaryRef)attrs,&buf))return NULL;
    if(CVPixelBufferLockBaseAddress(buf,0)){CFRelease(buf);return NULL;}
    uint8_t *base=CVPixelBufferGetBaseAddress(buf);
    for(int y=0;y<VC_HEIGHT;y++)memcpy(base+y*CVPixelBufferGetBytesPerRow(buf),bytes+y*VC_WIDTH*4,VC_WIDTH*4);
    CVPixelBufferUnlockBaseAddress(buf,0);
    CMVideoFormatDescriptionRef fmt=NULL;
    CMSampleBufferRef sample=NULL;
    CMSampleTimingInfo timing={duration(),CMClockGetTime(CMClockGetHostTimeClock()),kCMTimeInvalid};
    if(!CMVideoFormatDescriptionCreateForImageBuffer(NULL,buf,&fmt)){
        CMSampleBufferCreateReadyWithImageBuffer(NULL,buf,fmt,&timing,&sample);
        CFRelease(fmt);
    }
    CFRelease(buf);return sample;
}
int vc_send(const uint8_t *data,size_t size){
    @autoreleasepool {
        if(!queue||!data||size!=VC_WIDTH*VC_HEIGHT*4)return -1;
        if(CMSimpleQueueGetFullness(queue)>=1)return 0;
        CMSampleBufferRef sample=sampleFor(data);
        if(!sample)return -1;
        if(CMSimpleQueueEnqueue(queue,sample)){CFRelease(sample);return -1;}
        return 1;
    }
}
int vc_check(const uint8_t *data,size_t size){
    @autoreleasepool{
        if(!data||size!=VC_WIDTH*VC_HEIGHT*4)return 0;
        CMSampleBufferRef s=sampleFor(data);
        if(!s)return 0;
        CVPixelBufferRef b=CMSampleBufferGetImageBuffer(s);
        CVPixelBufferLockBaseAddress(b,kCVPixelBufferLock_ReadOnly);
        int good=1;
        for(int y=0;y<VC_HEIGHT;y++)if(memcmp(CVPixelBufferGetBaseAddress(b)+y*CVPixelBufferGetBytesPerRow(b),data+y*VC_WIDTH*4,VC_WIDTH*4))good=0;
        CVPixelBufferUnlockBaseAddress(b,kCVPixelBufferLock_ReadOnly);
        CFRelease(s);return good;
    }
}
static void alert(NSString *title,NSString *message){
    NSAlert *a=[NSAlert new];a.messageText=title;a.informativeText=message;[a runModal];
}
@interface Activation:NSObject<OSSystemExtensionRequestDelegate>
@end
@implementation Activation
-(void)requestNeedsUserApproval:(OSSystemExtensionRequest *)request{
    alert(@"Нужно разрешение macOS",@"В системных настройках откройте «Основные» → «Объекты входа и расширения» → «Расширения камеры». Разрешите VanishCam.");
}
-(void)request:(OSSystemExtensionRequest *)request didFinishWithResult:(OSSystemExtensionRequestResult)result{
    alert(@"VanishCam",result==OSSystemExtensionRequestCompleted?@"Камера зарегистрирована. Откройте сеанс заново и выберите VanishCam в Discord.":@"Для завершения установки перезагрузите Mac.");
}
-(void)request:(OSSystemExtensionRequest *)request didFailWithError:(NSError *)error{
    alert(@"Не удалось установить камеру",error.localizedDescription);
}
-(OSSystemExtensionReplacementAction)request:(OSSystemExtensionRequest *)request actionForReplacingExtension:(OSSystemExtensionProperties *)old withExtension:(OSSystemExtensionProperties *)update{
    return OSSystemExtensionReplacementActionReplace;
}
@end
static Activation *activation;
int vc_signed(void){
    SecTaskRef task=SecTaskCreateFromSelf(NULL);
    if(!task)return 0;
    id ok=CFBridgingRelease(SecTaskCopyValueForEntitlement(task,CFSTR("com.apple.developer.system-extension.install"),NULL));
    CFRelease(task);return [ok boolValue];
}
void vc_install(void){
    if(!vc_signed()){
        alert(@"Доступен локальный просмотр",@"В этой сборке нет подписи Apple с правом установки расширения. Для Discord можно показать окно «Камера — предпросмотр» через демонстрацию экрана.");
        return;
    }
    activation=[Activation new];
    OSSystemExtensionRequest *request=[OSSystemExtensionRequest activationRequestForExtension:EXT queue:dispatch_get_main_queue()];
    request.delegate=activation;
    [OSSystemExtensionManager.sharedManager submitRequest:request];
}
