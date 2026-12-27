#import "common.h"
#import <CoreAudio/CoreAudio.h>

@interface Channel:NSObject<CMIOExtensionStreamSource>
@property BOOL input;
@property (strong) CMIOExtensionStream *stream;
@property (strong) NSArray *formats;
@property (strong) CMIOExtensionClient *writer;
@property (strong) dispatch_source_t timer;
@property (strong) CMIOExtensionStream *output;
@property BOOL pending;
@property NSUInteger generation;
@end

@implementation Channel
-(instancetype)initInput:(BOOL)input {
    if((self=[super init])){
        _input=input;
        CMFormatDescriptionRef desc=NULL;
        if(CMVideoFormatDescriptionCreate(NULL,kCVPixelFormatType_32BGRA,VC_WIDTH,VC_HEIGHT,NULL,&desc))return nil;
        _formats=@[[[CMIOExtensionStreamFormat alloc] initWithFormatDescription:desc
            maxFrameDuration:duration() minFrameDuration:duration() validFrameDurations:nil]];
        CFRelease(desc);
        NSString *uuid=input?@"2760B741-B490-4532-A108-E59CA7A5A672":@"A087062C-B162-4E9D-9DB7-4E5BF45F52E1";
        _stream=[[CMIOExtensionStream alloc] initWithLocalizedName:input?@"VanishCam Input":@"VanishCam"
            streamID:[[NSUUID alloc]initWithUUIDString:uuid]
            direction:input?CMIOExtensionStreamDirectionSink:CMIOExtensionStreamDirectionSource
            clockType:CMIOExtensionStreamClockTypeHostTime source:self];
    }
    return self;
}
-(NSSet *)availableProperties {
    NSMutableSet *s=[NSMutableSet setWithObjects:CMIOExtensionPropertyStreamActiveFormatIndex,CMIOExtensionPropertyStreamFrameDuration,nil];
    if(_input)[s addObjectsFromArray:@[CMIOExtensionPropertyStreamSinkBufferQueueSize,CMIOExtensionPropertyStreamSinkBuffersRequiredForStartup,
        CMIOExtensionPropertyStreamSinkBufferUnderrunCount,CMIOExtensionPropertyStreamSinkEndOfData]];
    return s;
}
-(CMIOExtensionStreamProperties *)streamPropertiesForProperties:(NSSet *)keys error:(NSError **)error {
    CMIOExtensionStreamProperties *p=[[CMIOExtensionStreamProperties alloc]initWithDictionary:@{}];
    p.activeFormatIndex=@0;
    p.frameDuration=CFBridgingRelease(CMTimeCopyAsDictionary(duration(),NULL));
    if(_input){p.sinkBufferQueueSize=@3;p.sinkBuffersRequiredForStartup=@1;p.sinkBufferUnderrunCount=@0;p.sinkEndOfData=@0;}
    return p;
}
-(BOOL)setStreamProperties:(CMIOExtensionStreamProperties *)p error:(NSError **)e {return p.activeFormatIndex.integerValue==0;}
-(BOOL)authorizedToStartStreamForClient:(CMIOExtensionClient *)client {
    if(!_input)return YES;
    if(![client.signingID isEqualToString:HOST] || (_writer && ![_writer.clientID isEqual:client.clientID]))return NO;
    _writer=client;
    return YES;
}
-(void)readNext {
    if(_pending||!_writer)return;
    _pending=YES;
    NSUInteger g=_generation;
    [_stream consumeSampleBufferFromClient:_writer completionHandler:^(CMSampleBufferRef sample,uint64_t seq,CMIOExtensionStreamDiscontinuityFlags flags,BOOL more,NSError *error){
        if(sample)CFRetain(sample);
        dispatch_async(dispatch_get_main_queue(),^{
            if(g==self.generation){
                self.pending=NO;
                if(sample){
                    CVImageBufferRef buf=CMSampleBufferGetImageBuffer(sample);
                    CMTime t=CMClockGetTime(CMClockGetHostTimeClock());
                    if(buf && CVPixelBufferGetWidth(buf)==VC_WIDTH && CVPixelBufferGetHeight(buf)==VC_HEIGHT &&
                        CVPixelBufferGetPixelFormatType(buf)==kCVPixelFormatType_32BGRA && self.output.streamingClients.count)
                        [self.output sendSampleBuffer:sample discontinuity:flags hostTimeInNanoseconds:nanos(t)];
                    [self.stream notifyScheduledOutputChanged:[[CMIOExtensionScheduledOutput alloc]initWithSequenceNumber:seq hostTimeInNanoseconds:nanos(t)]];
                }
            }
            if(sample)CFRelease(sample);
        });
    }];
}
-(BOOL)startStreamAndReturnError:(NSError **)error {
    if(!_input||_timer)return YES;
    if(!_writer)return NO;
    _timer=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,dispatch_get_main_queue());
    dispatch_source_set_timer(_timer,DISPATCH_TIME_NOW,NSEC_PER_SEC/60,NSEC_PER_MSEC);
    __weak Channel *weak=self;
    dispatch_source_set_event_handler(_timer,^{[weak readNext];});
    dispatch_resume(_timer);
    return YES;
}
-(BOOL)stopStreamAndReturnError:(NSError **)error {
    if(_timer)dispatch_source_cancel(_timer);
    _generation++; _timer=nil; _writer=nil; _pending=NO;
    return YES;
}
@end

@interface Device:NSObject<CMIOExtensionDeviceSource>
@property (strong) CMIOExtensionDevice *device;
@property (strong) Channel *sink,*src;
@end
@implementation Device
-(instancetype)init {
    if((self=[super init])){
        _device=[[CMIOExtensionDevice alloc]initWithLocalizedName:@"VanishCam" deviceID:[[NSUUID alloc]initWithUUIDString:UID] legacyDeviceID:nil source:self];
        _src=[[Channel alloc]initInput:NO]; _sink=[[Channel alloc]initInput:YES]; _sink.output=_src.stream;
        NSError *err=nil;
        if(![_device addStream:_src.stream error:&err]||![_device addStream:_sink.stream error:&err]){NSLog(@"%@",err);return nil;}
    }
    return self;
}
-(NSSet *)availableProperties {return [NSSet setWithObjects:CMIOExtensionPropertyDeviceModel,CMIOExtensionPropertyDeviceTransportType,nil];}
-(CMIOExtensionDeviceProperties *)devicePropertiesForProperties:(NSSet *)s error:(NSError **)e {
    CMIOExtensionDeviceProperties *p=[[CMIOExtensionDeviceProperties alloc]initWithDictionary:@{}];
    p.model=@"VanishCam";p.transportType=@(kAudioDeviceTransportTypeVirtual);return p;
}
-(BOOL)setDeviceProperties:(CMIOExtensionDeviceProperties *)p error:(NSError **)e{return YES;}
@end

@interface Service:NSObject<CMIOExtensionProviderSource>
@property (strong) CMIOExtensionProvider *provider;
@property (strong) Device *cam;
@end
@implementation Service
-(BOOL)connectClient:(CMIOExtensionClient *)client error:(NSError **)e{return YES;}
-(void)disconnectClient:(CMIOExtensionClient *)client {
    if([_cam.sink.writer.clientID isEqual:client.clientID])[_cam.sink stopStreamAndReturnError:NULL];
}
-(NSSet *)availableProperties{return [NSSet setWithObject:CMIOExtensionPropertyProviderManufacturer];}
-(CMIOExtensionProviderProperties *)providerPropertiesForProperties:(NSSet *)s error:(NSError **)e {
    CMIOExtensionProviderProperties *p=[[CMIOExtensionProviderProperties alloc]initWithDictionary:@{}];p.manufacturer=@"VanishCam";return p;
}
-(BOOL)setProviderProperties:(CMIOExtensionProviderProperties *)p error:(NSError **)e{return YES;}
@end
static Service *service;
int main(int argc,char **argv){
    @autoreleasepool {
        service=[Service new];
        service.provider=[[CMIOExtensionProvider alloc]initWithSource:service clientQueue:dispatch_get_main_queue()];
        service.cam=[Device new]; NSError *error=nil;
        if(!service.cam||![service.provider addDevice:service.cam.device error:&error]){NSLog(@"%@",error);return 1;}
        if(argc==2 && !strcmp(argv[1],"--check")){
            NSLog(@"%@, %lu streams",service.cam.device.localizedName,(unsigned long)service.cam.device.streams.count);
            return service.cam.device.streams.count==2?0:1;
        }
        [CMIOExtensionProvider startServiceWithProvider:service.provider];
    }
    dispatch_main();
}
