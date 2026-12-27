import SwiftUI
import AVFoundation

extension Color {
    static let lime = Color(red:0.76,green:0.96,blue:0.47)
    static let base = Color(red:0.067,green:0.072,blue:0.085)
    static let panel = Color(red:0.091,green:0.097,blue:0.113)
    static let surface = Color.white.opacity(0.055)
    static let stroke = Color.white.opacity(0.095)
    static let dim = Color(red:0.68,green:0.69,blue:0.73)
}
struct Control:ButtonStyle {
    var selected=false
    var primary=false
    var height:CGFloat=36
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration:Configuration) -> some View {
        Content(label:configuration.label,selected:selected,primary:primary,pressed:configuration.isPressed,height:height)
            .opacity(enabled ? 1:0.43)
    }
    struct Content: View {
        var label:ButtonStyleConfiguration.Label
        let selected:Bool,primary:Bool,pressed:Bool,height:CGFloat
        @State var hover=false
        var body:some View {
            label.font(.system(size:13,weight:.medium))
                .padding(.horizontal,12).frame(height:height)
                .foregroundStyle(primary ? Color.base:(selected ? .lime:.white))
                .background(primary ? Color.lime:selected ? Color.lime.opacity(0.105):Color.surface,
                            in:RoundedRectangle(cornerRadius:10))
                .overlay(RoundedRectangle(cornerRadius:10).stroke(selected ? Color.lime.opacity(0.68):Color.stroke))
                .brightness(pressed ? -0.07:hover ? 0.065:0)
                .contentShape(Rectangle()).onHover{hover=$0}
        }
    }
}
struct FrameView:View {
    @ObservedObject var monitor:Monitor
    var body:some View {
        Image(decorative:monitor.frame,scale:1).resizable().aspectRatio(16/9,contentMode:.fit)
            .frame(maxWidth:.infinity,maxHeight:.infinity).background(.black)
    }
}
struct Meter:View {
    @ObservedObject var levels:Levels
    let sensitivity:Double
    var body:some View {
        VStack(spacing:8) {
            GeometryReader { geo in
                let n=32
                HStack(spacing:3) {
                    ForEach(0..<n,id:\.self) { i in
                        RoundedRectangle(cornerRadius:2)
                            .fill(Double(i)/Double(n)<levels.volume ? Color.lime:Color.white.opacity(0.115))
                    }
                }
                Capsule().fill(Color.orange).frame(width:2,height:20)
                    .offset(x:geo.size.width*(48-0.32*sensitivity)/60,y:-3)
            }.frame(height:14)
            HStack {
                Text(levels.heard ? "Сигнал принят":"Уровень звука").foregroundStyle(levels.heard ? Color.lime:Color.dim)
                Spacer()
                Text("Порог").foregroundStyle(.orange.opacity(0.95))
            }.font(.system(size:11,weight:.medium))
        }
    }
}
struct PickerRow:View {
    let devices:[AVCaptureDevice],id:String,choose:(String)->Void
    let label:String
    var body:some View {
        Menu {
            Button {choose("")} label:{Label("По умолчанию",systemImage:id.isEmpty ? "checkmark":"circle")}
            Divider()
            ForEach(devices,id:\.uniqueID){item in
                Button {choose(item.uniqueID)} label:{
                    Label(item.localizedName,systemImage:item.uniqueID==id ? "checkmark":"circle")
                }
            }
        } label:{
            HStack {
                Text(devices.first{$0.uniqueID==id}?.localizedName ?? "По умолчанию").lineLimit(1).truncationMode(.middle)
                Spacer(minLength:5)
                Image(systemName:"chevron.up.chevron.down").font(.system(size:11)).foregroundStyle(Color.dim)
            }.padding(.horizontal,12).frame(height:37)
                .background(Color.surface,in:RoundedRectangle(cornerRadius:9))
                .overlay(RoundedRectangle(cornerRadius:9).stroke(Color.stroke))
                .contentShape(Rectangle())
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel(label)
    }
}
struct Inspector:View {
    @ObservedObject var vm:Studio
    func title(_ icon:String,_ text:String)->some View {
        Label(text,systemImage:icon).font(.system(size:16,weight:.semibold))
    }
    func slider(_ label:String,_ value:Binding<Double>,_ range:ClosedRange<Double>,_ step:Double,_ caption:String)->some View{
        VStack(spacing:5) {
            HStack {Text(label).foregroundStyle(Color.dim);Spacer();Text(caption).monospacedDigit().foregroundStyle(Color.lime)}
            Slider(value:value,in:range,step:step).controlSize(.small).accessibilityLabel(label)
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            HStack {
                title("video","Камера")
                Spacer()
                Toggle("Камера",isOn:Binding(get:{vm.cameraOn||vm.startingCamera},set:{if $0 {vm.startCamera()}else{vm.stopCamera()}}))
                    .labelsHidden().disabled(vm.startingCamera)
            }
            PickerRow(devices:vm.cameras,id:vm.cameraID,choose:vm.chooseCamera,label:"Камера")
                .disabled(vm.startingCamera)
            HStack {
                Text("Зеркальное видео")
                Spacer()
                Toggle("Зеркальное видео",isOn:$vm.mirror).labelsHidden().disabled(vm.phase.counting)
            }
            Button(action:vm.capture) {
                Label(vm.phase.counting ? "Отменить отсчёт":vm.phase == .setup || !vm.cameraOn ? "Снять фон":"Обновить фон",systemImage:vm.phase.counting ? "xmark":"camera.viewfinder")
                    .frame(maxWidth:.infinity)
            }.buttonStyle(Control(selected:vm.phase == .setup && vm.hasFrame,height:38))
                .disabled(!vm.cameraOn || !vm.hasFrame || vm.phase == .rendering)
            Divider().padding(.vertical,3)
            HStack {
                title("waveform","Щелчок и хлопок")
                Spacer()
                Toggle("Микрофон",isOn:Binding(get:{vm.micOn||vm.startingMic},set:{if $0 {vm.startMic()}else{vm.stopMic()}}))
                    .labelsHidden().disabled(vm.startingMic)
            }
            PickerRow(devices:vm.microphones,id:vm.micID,choose:vm.chooseMic,label:"Микрофон")
                .disabled(vm.startingMic)
            Meter(levels:vm.levels,sensitivity:vm.sensitivity).padding(.top,3)
            slider("Чувствительность",$vm.sensitivity,0...100,1,"\(Int(vm.sensitivity)) %")
            Divider().padding(.vertical,3)
            title("speedometer","Переход")
            slider("Скорость",$vm.speed,0.5...2,0.25,
                   vm.effect == .blink ? "Мгновенно":String(format:"%g×",vm.speed).replacingOccurrences(of:".",with:","))
                .disabled(vm.effect == .blink || !vm.phase.idle)
            HStack{
                Text("Длительность").foregroundStyle(Color.dim)
                Spacer()
                Text(String(format:"%.2f с",vm.effect.duration/vm.speed).replacingOccurrences(of:".",with:",")).monospacedDigit()
            }
            if vm.effect != .blink {
                slider(vm.effect.controlName,$vm.amount,0...100,1,"\(Int(vm.amount)) %")
                    .disabled(vm.phase == .rendering)
            }
            Spacer(minLength:0)
            if vm.canInstall {
                Button(action:vm.toggleVirtual){
                    Label(vm.virtual ? "Остановить вывод":"Виртуальная камера",systemImage:"video.badge.checkmark").frame(maxWidth:.infinity)
                }.buttonStyle(Control(selected:vm.virtual))
            }
        }.font(.system(size:13)).toggleStyle(.switch).controlSize(.small)
        .padding(.horizontal,22).padding(.vertical,24)
        .frame(width:306).frame(maxHeight:.infinity,alignment:.top)
        .background(Color.panel)
    }
}

struct Workspace:View {
    @ObservedObject var vm:Studio
    private var header:some View {
        HStack(spacing:12) {
            HStack(spacing:3) {
                ForEach([8,17,26,18,10],id:\.self){h in Capsule().fill(Color.lime).frame(width:4,height:CGFloat(h))}
            }
            Text("VanishCam").font(.system(size:20,weight:.bold)).tracking(-0.7)
            Spacer()
            Button {vm.help=true} label:{Label("Как пользоваться",systemImage:"questionmark.circle")}
                .buttonStyle(Control(height:34))
            Button {vm.openOutput()} label:{Label("Окно показа",systemImage:"rectangle.on.rectangle")}
                .buttonStyle(Control(selected:vm.sharing,height:34))
        }.padding(.horizontal,23).frame(height:61)
    }
    private var picture:some View {
        ZStack {
            FrameView(monitor:vm.output)
            if case .countdown(let left)=vm.phase {
                Color.black.opacity(0.53)
                VStack(spacing:5){
                    Text("Выйди из кадра").font(.title2.bold())
                    Text("\(left)").font(.system(size:76,weight:.bold,design:.rounded)).foregroundStyle(Color.lime)
                    Text("Сохраняем пустую комнату").font(.body)
                }
            }
        }.overlay(alignment:.topLeading){
            HStack(spacing:7){
                Circle().fill(vm.phase == .hidden ? .orange:Color.lime).frame(width:7,height:7)
                Text(vm.status).font(.system(size:12,weight:.medium))
            }.padding(.horizontal,12).padding(.vertical,7).background(.black.opacity(0.66),in:Capsule()).padding(14)
        }.overlay(alignment:.bottom){
            if let message=vm.warning {
                HStack {
                    Text(message).font(.system(size:13))
                    Button {vm.warning=nil} label:{Image(systemName:"xmark")}.buttonStyle(.plain)
                }.padding(12).background(.black.opacity(0.85),in:RoundedRectangle(cornerRadius:10)).padding()
            }
        }.clipShape(RoundedRectangle(cornerRadius:16))
        .overlay(RoundedRectangle(cornerRadius:16).stroke(Color.white.opacity(0.09)))
    }
    private var transport:some View {
        HStack(spacing:11) {
            Button(action:vm.toggle){
                HStack(spacing:10){
                    Image(systemName:vm.phase == .hidden ? "eye":"eye.slash")
                    Text(vm.phase == .hidden ? "Вернуться":vm.phase == .rendering ? "Переход…":"Исчезнуть")
                }.font(.system(size:15,weight:.semibold)).frame(width:154)
            }.buttonStyle(Control(primary:true,height:44)).disabled(!vm.canTrigger)
            Text("Пробел").font(.system(size:11,weight:.medium)).foregroundStyle(Color.dim)
                .padding(.horizontal,7).padding(.vertical,4).overlay(RoundedRectangle(cornerRadius:5).stroke(Color.stroke))
            Spacer()
            if !vm.cameraOn {
                Button {vm.startCamera()} label:{
                    Label(vm.startingCamera ? "Подключение…":"Включить камеру",systemImage:"video.fill")
                }.buttonStyle(Control(height:42)).disabled(vm.startingCamera)
            }else if vm.phase == .setup {
                Text("Сними фон перед первым переходом →").foregroundStyle(Color.lime).font(.system(size:13))
            }else{
                Label(vm.micOn ? "Управление звуком включено":"Управление с клавиатуры",systemImage:vm.micOn ? "waveform":"keyboard")
                    .font(.system(size:13)).foregroundStyle(Color.dim)
            }
        }
    }
    private var gallery:some View {
        VStack(spacing:12) {
            HStack {
                Text("Эффекты").font(.system(size:17,weight:.semibold))
                Spacer()
                Text("Клавиши 1–8").foregroundStyle(Color.dim).font(.system(size:12))
            }
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:9),count:4),spacing:9){
                ForEach(Effect.allCases){effect in
                    Button {vm.effect=effect} label:{
                        HStack(spacing:9) {
                            Image(systemName:effect.icon).font(.system(size:16,weight:.medium)).frame(width:21)
                            Text(effect.name).lineLimit(1).minimumScaleFactor(0.84)
                            Spacer(minLength:0)
                        }.frame(maxWidth:.infinity)
                    }.buttonStyle(Control(selected:vm.effect==effect,height:46))
                    .accessibilityValue(vm.effect==effect ? "Выбран":"")
                }
            }.disabled(vm.phase != .visible && vm.phase != .setup)
        }
    }
    var body:some View {
        VStack(spacing:0){
            header
            Divider()
            HStack(spacing:0) {
                VStack(spacing:17) {
                    picture.frame(maxWidth:.infinity,maxHeight:.infinity)
                    transport
                    Divider()
                    gallery
                }.padding(22)
                Divider()
                Inspector(vm:vm)
            }
        }.frame(minWidth:1000,minHeight:705)
        .background(Color.base).foregroundStyle(.white).tint(Color.lime)
        .preferredColorScheme(.dark)
        .sheet(isPresented:$vm.help){Guide()}
    }
}
struct Guide:View {
    @Environment(\.dismiss) var dismiss
    var body:some View {
        VStack(alignment:.leading,spacing:22){
            HStack {
                Text("Как пользоваться").font(.title2.bold());Spacer()
                Button("Готово"){dismiss()}.buttonStyle(Control(primary:true,height:31)).keyboardShortcut(.defaultAction)
            }
            step("01","Попробуй эффект","В демо выбери эффект и нажми пробел. Следующее нажатие вернёт тебя в кадр. Цифры 1–8 переключают эффекты, когда ты в кадре.")
            step("02","Сними пустую комнату","Выбери камеру и включи её. Нажми «Снять фон» или B и выйди из кадра на 4 секунды. Вернись после отсчёта. Если сдвинешь камеру, обнови фон.")
            step("03","Настрой микрофон","Включи «Щелчок и хлопок». Если звук слишком тихий, повысь чувствительность. Если срабатывают клавиши, снизь её. После перехода хлопни ещё раз, чтобы вернуться.")
            step("04","Покажи видео","Открой «Окно показа» и выбери VanishCam Live в демонстрации экрана Discord. В этом окне нет кнопок и подсказок. Двойной щелчок развернёт его на весь экран.")
            Text("Видео и звук обрабатываются на Mac. Фон хранится в памяти до отключения камеры.").font(.callout).foregroundStyle(Color.dim)
        }.padding(28).frame(width:540).background(Color.panel).preferredColorScheme(.dark)
    }
    func step(_ n:String,_ title:String,_ body:String)->some View {
        HStack(alignment:.top,spacing:14) {
            Text(n).font(.system(size:15,weight:.medium,design:.monospaced)).foregroundStyle(Color.lime)
            VStack(alignment:.leading,spacing:6) {
                Text(title).font(.headline)
                Text(body).foregroundStyle(Color.dim).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
            }
        }
    }
}
