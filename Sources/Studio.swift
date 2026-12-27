import AppKit
import Combine
import AVFoundation

final class Monitor: ObservableObject {
    @Published var frame=Raster.scene
}
final class Levels: ObservableObject {
    @Published var volume=0.0
    @Published var heard=false
}
enum Phase: Equatable {
    case setup, visible, countdown(Int), rendering, hidden
    var idle:Bool { self == .visible || self == .hidden }
    var counting:Bool { if case .countdown = self {return true};return false }
}

final class Studio:ObservableObject {
    let output=Monitor()
    let levels=Levels()
    let camera=Capture(video:true), mic=Capture(video:false)
    @Published var cameras=[AVCaptureDevice]()
    @Published var microphones=[AVCaptureDevice]()
    @Published var cameraID=UserDefaults.standard.string(forKey:"camera") ?? ""
    @Published var micID=UserDefaults.standard.string(forKey:"mic") ?? ""
    @Published var effect=Effect(rawValue:UserDefaults.standard.object(forKey:"effect") as? Int ?? 1) ?? .singularity {
        didSet {UserDefaults.standard.set(effect.rawValue,forKey:"effect")}
    }
    @Published private var amounts=UserDefaults.standard.dictionary(forKey:"intensities") as? [String:Double] ?? [:]
    var amount:Double {
        get { amounts[String(effect.rawValue)] ?? 50 }
        set {
            amounts[String(effect.rawValue)]=newValue
            UserDefaults.standard.set(amounts,forKey:"intensities")
        }
    }
    @Published var speed=UserDefaults.standard.object(forKey:"speed") as? Double ?? 1 {
        didSet { UserDefaults.standard.set(speed,forKey:"speed") }
    }
    @Published var sensitivity=UserDefaults.standard.object(forKey:"sensitivity") as? Double ?? 65 {
        didSet { UserDefaults.standard.set(sensitivity,forKey:"sensitivity");mic.configure(mirror:false,sensitivity:sensitivity) }
    }
    @Published var mirror=UserDefaults.standard.object(forKey:"mirror") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(mirror,forKey:"mirror")
            camera.configure(mirror:mirror,sensitivity:0)
            if cameraOn {invalidate();plate=nil;phase = .setup}
        }
    }
    @Published var phase:Phase = .visible
    @Published var cameraOn=false
    @Published var micOn=false
    @Published var startingCamera=false
    @Published var startingMic=false
    @Published var hasFrame=false
    @Published var help=false
    @Published var sharing=false
    @Published var virtual=false
    @Published var warning:String?
    var cleanWindow:NSWindow?
    let canInstall=vc_signed() != 0
    private var frame=Raster.scene
    private var plate:CGImage?=Raster.room
    private var hidden=Raster.room
    private var previous:Phase = .visible
    private var active=Effect.singularity
    private var generation=0
    private var timer:Timer?
    private var lastFrameTime=0.0
    private var suppressUntil=0.0
    private var render:Renderer?
    private let queue=DispatchQueue(label:"local.oshi.render",qos:.userInitiated)
    private var virtualTimer:Timer?
    private let virtualCanvas=Raster.context()
    private lazy var lost=Raster.disconnected()
    private var observers=[NSObjectProtocol]()
    private var now:Double {ProcessInfo.processInfo.systemUptime}
    var canTrigger:Bool {phase.idle && !startingCamera && (!cameraOn || hasFrame)}
    var status:String {
        if startingCamera{return "Подключение"}
        switch phase {
        case .visible:return cameraOn ? "В кадре":"Демо"
        case .hidden:return "Вне кадра"
        case .setup:return hasFrame ? "Сними фон":"Ждём камеру"
        case .rendering:return "Переход"
        case .countdown:return "Съёмка фона"
        }
    }
    init(test:Bool=false) {
        queue.async { [weak self] in self?.render=try? Renderer() }
        guard !test else {return}
        refresh()
        camera.configure(mirror:mirror,sensitivity:0)
        mic.configure(mirror:false,sensitivity:sensitivity)
        camera.picture={ [weak self] img in
            guard let self, self.cameraOn else {return}
            self.lastFrameTime=self.now
            self.frame=img
            if !self.hasFrame {self.hasFrame=true}
            if self.phase == .visible || self.phase == .setup {self.output.frame=img}
        }
        camera.state={ [weak self] ok,error in
            guard let self else{return}
            self.startingCamera=false
            if !ok {self.stopCamera();self.warning=error;return}
            self.cameraOn=true
            self.phase = .setup
            self.plate=nil
            self.refresh()
        }
        mic.state={ [weak self] ok,error in
            guard let self else{return}
            self.startingMic=false;self.micOn=ok
            if !ok {self.stopMic();self.warning=error}
            self.refresh()
        }
        mic.audio={ [weak self] power,hit in
            guard let self,self.micOn else{return}
            self.levels.volume=power
            guard hit else{return}
            self.levels.heard=true
            DispatchQueue.main.asyncAfter(deadline:.now()+0.54){self.levels.heard=false}
            if !self.help && self.now>=self.suppressUntil && self.canTrigger {self.toggle()}
        }
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            observers.append(NotificationCenter.default.addObserver(forName:name,object:nil,queue:.main){[weak self] _ in self?.refresh()})
        }
    }
    func refresh() {
        cameras=Capture.devices(video:true);microphones=Capture.devices(video:false)
        if !cameraID.isEmpty && !cameras.contains(where:{$0.uniqueID==cameraID}) {
            if cameraOn {stopCamera();warning="Камера отключилась."}
            cameraID=""
        }
        if !micID.isEmpty && !microphones.contains(where:{$0.uniqueID==micID}) {
            if micOn {stopMic();warning="Микрофон отключился."}
            micID=""
        }
    }
    func chooseCamera(_ id:String){
        cameraID=id;UserDefaults.standard.set(id,forKey:"camera")
        if cameraOn {startCamera()}
    }
    func chooseMic(_ id:String){
        micID=id;UserDefaults.standard.set(id,forKey:"mic")
        if micOn {startMic()}
    }
    func startCamera(){
        stopCamera()
        warning=nil;startingCamera=true;camera.start(cameraID)
    }
    func stopCamera(){
        invalidate();camera.stop()
        cameraOn=false;startingCamera=false;hasFrame=false
        frame=Raster.scene;plate=Raster.room;hidden=Raster.room
        phase = .visible;output.frame=frame
        stopVirtual()
    }
    func startMic(){
        warning=nil;startingMic=true;mic.start(micID)
    }
    func stopMic(){
        mic.stop();micOn=false;startingMic=false;levels.volume=0;levels.heard=false
    }
    func invalidate(){
        generation+=1
        timer?.invalidate();timer=nil
    }
    func capture(){
        if phase.counting {invalidate();phase=previous;return}
        guard cameraOn,hasFrame,phase != .rendering else{return}
        invalidate();warning=nil;previous=phase
        let end=now+4
        phase = .countdown(4)
        let clock=Timer(timeInterval:0.065,repeats:true){[weak self] _ in
            guard let self else{return}
            let left=Int(ceil(end-self.now))
            if left>0 {
                if self.phase != .countdown(left){self.phase = .countdown(left)}
                return
            }
            self.invalidate()
            guard self.now-self.lastFrameTime<0.7 else {
                self.phase=self.previous;self.warning="Камера перестала передавать кадры. Переподключи её.";return
            }
            self.plate=self.frame
            self.hidden=self.frame
            self.output.frame=self.frame
            self.phase = .visible
            self.suppressUntil=self.now+0.9
        }
        timer=clock;RunLoop.main.add(clock,forMode:.common)
    }
    func toggle(){
        guard canTrigger,let room=plate else {return}
        warning=nil
        let reverse=phase == .hidden
        if !reverse {
            active=effect
            hidden=active == .lost ? lost:room
        }
        let kind=active,source=frame,target=hidden,demo = !cameraOn
        let duration=kind.duration/speed, intensity=amount
        invalidate()
        let token=generation
        phase = .rendering
        guard duration>0 else {finish(reverse);return}
        queue.async { [weak self] in
            guard let self else{return}
            guard let engine=self.render else {
                DispatchQueue.main.async {self.fallback(token,reverse,"Metal недоступен. Применён мгновенный переход.")};return
            }
            let mask=kind.needsMask ? Matte.make(source,demo:demo):Matte.empty
            guard let mask else {
                DispatchQueue.main.async {self.fallback(token,reverse,"Силуэт не найден. Применён мгновенный переход.")};return
            }
            engine.prepare(kind,source:source,target:target,matte:mask,amount:intensity)
            DispatchQueue.main.async {
                guard token==self.generation else{return}
                self.renderStep(engine,token:token,start:self.now,duration:duration,reverse:reverse)
            }
        }
    }
    private func renderStep(_ engine:Renderer,token:Int,start:Double,duration:Double,reverse:Bool) {
        guard token==generation else{return}
        let elapsed=now-start
        if elapsed>=duration {finish(reverse);return}
        let p=elapsed/duration
        let next=DispatchTime.now()+1.0/60
        queue.async { [weak self] in
            let image=engine.frame(reverse ? 1-p:p)
            DispatchQueue.main.async {
                guard let self,self.generation==token else{return}
                guard let image else {self.fallback(token,reverse,"Не удалось отрисовать переход.");return}
                self.output.frame=image
                DispatchQueue.main.asyncAfter(deadline:next){
                    self.renderStep(engine,token:token,start:start,duration:duration,reverse:reverse)
                }
            }
        }
    }
    private func fallback(_ token:Int,_ reverse:Bool,_ message:String){
        guard token==generation else{return}
        warning=message;finish(reverse)
    }
    private func finish(_ reverse:Bool) {
        output.frame=reverse ? frame:hidden
        phase=reverse ? .visible:.hidden
        suppressUntil=now+0.25
    }
    func toggleVirtual(){
        if virtual {stopVirtual();return}
        guard canInstall else {return}
        guard vc_open() != 0 else {vc_install();return}
        virtual=true
        let t=Timer(timeInterval:1.0/30,repeats:true){[weak self] _ in
            guard let self else{return}
            self.virtualCanvas.draw(self.output.frame,in:Raster.bounds)
            if vc_send(self.virtualCanvas.data!.assumingMemoryBound(to:UInt8.self),1280*720*4)<0 {
                self.stopVirtual();self.warning="Виртуальная камера отключилась."
            }
        }
        virtualTimer=t;RunLoop.main.add(t,forMode:.common)
    }
    func stopVirtual(){virtualTimer?.invalidate();virtualTimer=nil;if virtual {vc_close()};virtual=false}
    func shutdown(){
        for o in observers {NotificationCenter.default.removeObserver(o)}
        observers.removeAll();stopMic();stopCamera();cleanWindow?.close()
    }
}
