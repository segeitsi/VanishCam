import AVFoundation
import CoreImage
import Accelerate

enum VideoConverter {
    static let context=CIContext(options:[.cacheIntermediates:false])
    static func convert(_ buffer:CVPixelBuffer, mirrored:Bool) -> CGImage? {
        var ci=CIImage(cvPixelBuffer:buffer)
        let bounds=Raster.bounds
        if mirrored {ci=ci.oriented(.upMirrored)}
        let s=max(bounds.width/ci.extent.width,bounds.height/ci.extent.height)
        ci=ci.transformed(by:CGAffineTransform(scaleX:s,y:s))
        ci=ci.transformed(by:CGAffineTransform(translationX:bounds.midX-ci.extent.midX,y:bounds.midY-ci.extent.midY))
        return context.createCGImage(ci,from:bounds,format:.BGRA8,colorSpace:Raster.rgb)
    }
}

struct SoundGate {
    private var floor:Float=0.001
    private var previous:Float=0
    private var start:Double?
    private var candidate:(time:Double,loud:Float)?
    private var lastHit = -10.0
    // Accept a sharp, broadband attack followed by a short decay.
    mutating func process(_ data:UnsafeBufferPointer<Float>,now:Double,sensitivity:Double) -> (Double,Bool) {
        guard data.count>1 else {return (0,false)}
        var power:Float=0,peak:Float=0,high:Float=0
        for i in data.indices {
            let v=data[i]; power+=v*v;peak=max(peak,abs(v))
            if i>0 {let d=v-data[i-1];high+=d*d}
        }
        let rms=sqrt(power/Float(data.count))
        var hit=false
        if start==nil {start=now}
        if let c=candidate {
            if now-c.time>0.14 {candidate=nil}
            else if now-c.time>0.017 && rms<max(c.loud*0.43,floor*1.65) {
                lastHit=now;candidate=nil;hit=true
            } else {candidate=(c.time,max(c.loud,rms))}
        } else if now-start!>0.35 && now-lastHit>0.82 &&
            peak>pow(10,Float(-12-0.32*sensitivity)/20) &&
            rms>max(floor*3,previous*1.7) && high>power*0.085 && peak>rms*1.65 {
            candidate=(now,rms)
        }
        if candidate==nil {floor+=0.035*(min(rms,0.001+floor*4)-floor)}
        previous=rms
        return (max(0,min(1,(20*log10(Double(max(peak,0.00001)))+60)/60)),hit)
    }
}

final class Capture:NSObject,AVCaptureVideoDataOutputSampleBufferDelegate,AVCaptureAudioDataOutputSampleBufferDelegate {
    private let queue=DispatchQueue(label:"local.oshi.capture",qos:.userInitiated)
    private var session:AVCaptureSession?
    private var observer:NSObjectProtocol?
    private var detector=SoundGate()
    private var lastUpdate=0.0
    private var level=0.0
    private let isVideo:Bool
    private var generation=0
    private var mirror=true
    private var sensitivity=65.0
    var picture:((CGImage)->Void)?
    var audio:((Double,Bool)->Void)?
    var state:((Bool,String?)->Void)?
    init(video:Bool){isVideo=video}
    static func devices(video:Bool) -> [AVCaptureDevice] {
        let types:[AVCaptureDevice.DeviceType] = video ? [.builtInWideAngleCamera,.external,.continuityCamera]:[.microphone,.external]
        return AVCaptureDevice.DiscoverySession(deviceTypes:types,mediaType:video ? .video:.audio,position:.unspecified).devices
            .filter{!$0.localizedName.lowercased().contains("vanishcam")}
    }
    func configure(mirror:Bool,sensitivity:Double) {
        queue.async {self.mirror=mirror;self.sensitivity=sensitivity}
    }
    func stop() {
        generation+=1
        queue.async {self.shutdown()}
    }
    private func shutdown() {
        if let observer {NotificationCenter.default.removeObserver(observer)}
        observer=nil
        session?.stopRunning();session=nil
    }
    func start(_ uid:String) {
        stop()
        let token=generation
        let type:AVMediaType=isVideo ? .video:.audio
        AVCaptureDevice.requestAccess(for:type){[weak self] granted in
            DispatchQueue.main.async {
                guard let self,token==self.generation else{return}
                guard granted else {
                    self.state?(false,"Разреши доступ к \(self.isVideo ? "камере" : "микрофону") в настройках macOS → Конфиденциальность и безопасность.")
                    return
                }
                self.queue.async {
                    do {try self.setup(uid,type,token)}
                    catch { self.shutdown();self.report(token,false,error.localizedDescription) }
                }
            }
        }
    }
    private func report(_ token:Int,_ ok:Bool,_ message:String?){
        DispatchQueue.main.async{if self.generation==token {self.state?(ok,message)}}
    }
    private func setup(_ uid:String,_ type:AVMediaType,_ token:Int) throws {
        let available=Self.devices(video:isVideo)
        let chosen=uid.isEmpty ? (available.first{$0.uniqueID==AVCaptureDevice.default(for:type)?.uniqueID} ?? available.first)
            : available.first{$0.uniqueID==uid}
        guard let device=chosen else { throw RenderError("Устройство недоступно. Проверь подключение или выбери другое.") }
        let s=AVCaptureSession()
        let input=try AVCaptureDeviceInput(device:device)
        guard s.canAddInput(input) else {throw RenderError("Не удалось подключить устройство.")}
        s.addInput(input)
        let out:AVCaptureOutput
        if isVideo {
            if s.canSetSessionPreset(.hd1280x720){s.sessionPreset = .hd1280x720}
            let v=AVCaptureVideoDataOutput()
            v.videoSettings=[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA]
            v.alwaysDiscardsLateVideoFrames=true
            v.setSampleBufferDelegate(self,queue:queue);out=v
        } else {
            detector=SoundGate()
            let a=AVCaptureAudioDataOutput()
            a.audioSettings=[AVFormatIDKey:kAudioFormatLinearPCM,AVLinearPCMIsFloatKey:true,AVLinearPCMBitDepthKey:32,
                             AVLinearPCMIsBigEndianKey:false,AVNumberOfChannelsKey:1,AVSampleRateKey:48000.0,
                             AVLinearPCMIsNonInterleaved:false]
            a.setSampleBufferDelegate(self,queue:queue);out=a
        }
        guard s.canAddOutput(out) else {throw RenderError("Не удалось открыть поток.")}
        s.addOutput(out)
        observer=NotificationCenter.default.addObserver(forName:AVCaptureSession.runtimeErrorNotification,object:s,queue:nil){[weak self] n in
            self?.report(token,false,(n.userInfo?[AVCaptureSessionErrorKey] as? Error)?.localizedDescription ?? "Устройство отключено.")
        }
        session=s
        s.startRunning()
        guard s.isRunning else {throw RenderError("Не удалось запустить захват.")}
        report(token,true,nil)
    }
    func captureOutput(_ output:AVCaptureOutput,didOutput sample:CMSampleBuffer,from connection:AVCaptureConnection) {
        guard let session,session.outputs.first===output else {return}
        let now=ProcessInfo.processInfo.systemUptime
        if isVideo {
            guard now-lastUpdate>=0.028,let buffer=CMSampleBufferGetImageBuffer(sample),
                  let image=VideoConverter.convert(buffer,mirrored:mirror) else {return}
            lastUpdate=now
            DispatchQueue.main.async {self.picture?(image)}
        } else {
            guard let buffer=CMSampleBufferGetDataBuffer(sample) else {return}
            var data:UnsafeMutablePointer<Int8>?
            var len=0
            guard CMBlockBufferGetDataPointer(buffer,atOffset:0,lengthAtOffsetOut:&len,totalLengthOut:nil,dataPointerOut:&data)==0,
                  let data else {return}
            let count=len/MemoryLayout<Float>.size
            let floats=UnsafeRawPointer(data).assumingMemoryBound(to:Float.self)
            var hit=false
            for i in stride(from:0,to:count,by:480) {
                let (peak,fire)=detector.process(UnsafeBufferPointer(start:floats+i,count:min(480,count-i)),
                    now:now-Double(count-i)/48000,sensitivity:sensitivity)
                level=max(peak,level*0.95);hit=hit || fire
            }
            if hit || now-lastUpdate>0.046 {
                lastUpdate=now
                let h=hit,l=level
                DispatchQueue.main.async {self.audio?(l,h)}
            }
        }
    }
}
