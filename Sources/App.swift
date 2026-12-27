import SwiftUI
import AppKit

extension Studio {
    func openOutput(){
        if let cleanWindow {cleanWindow.makeKeyAndOrderFront(nil);return}
        let win=NSWindow(contentRect:NSRect(x:0,y:0,width:896,height:504),styleMask:[.titled,.resizable,.miniaturizable,.closable],backing:.buffered,defer:false)
        win.title="VanishCam Live"
        win.isReleasedWhenClosed=false
        win.contentAspectRatio=NSSize(width:16,height:9)
        win.contentMinSize=NSSize(width:320,height:180)
        win.backgroundColor = .black
        let view=FrameView(monitor:output).onTapGesture(count:2){[weak win] in win?.toggleFullScreen(nil)}
        win.contentView=NSHostingView(rootView:view)
        cleanWindow=win
        sharing=true
        win.center()
        win.makeKeyAndOrderFront(nil)
    }
}

@main
final class Application:NSObject,NSApplicationDelegate,NSWindowDelegate {
    private var window:NSWindow!
    private var studio:Studio!
    private var monitor:Any?
    private var observer:Any?
    static func main(){
        let app=NSApplication.shared
        let owner=Application()
        app.delegate=owner
        app.setActivationPolicy(.regular)
        withExtendedLifetime(owner){app.run()}
    }
    func applicationDidFinishLaunching(_ n:Notification){
        let check=CommandLine.arguments.contains("--ui-test")
        let vm=Studio(test:check)
        studio=vm
        NSApp.appearance=NSAppearance(named:.darkAqua)
        makeMenu()
        let visible=NSScreen.main?.visibleFrame.size ?? CGSize(width:1280,height:850)
        let size=NSSize(width:min(1180,visible.width-40),height:min(790,visible.height-50))
        let win=NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        window=win
        win.delegate=self
        win.title="VanishCam"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent=true
        win.backgroundColor=NSColor(srgbRed:0.067,green:0.072,blue:0.085,alpha:1)
        win.isReleasedWhenClosed=false
        let content=NSHostingView(rootView:Workspace(vm:vm))
        win.contentView=content
        win.contentMinSize=NSSize(width:1000,height:705)
        win.setContentSize(size)
        win.center()
        if !check {win.setFrameAutosaveName("VanishCam.Studio.2")}
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        monitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown){[weak self] event in
            guard let self,let vm=self.studio,!vm.help,!event.isARepeat,
                  event.modifierFlags.intersection([.command,.control,.option]).isEmpty else{return event}
            switch event.keyCode {
            case 49: vm.toggle()
            case 11: vm.capture()
            case 53 where vm.phase.counting:vm.capture()
            default:
                if let str=event.charactersIgnoringModifiers,let n=Int(str),let effect=Effect(rawValue:n-1),
                   vm.phase == .visible || vm.phase == .setup {vm.effect=effect}
                else {return event}
            }
            return nil
        }
        observer=NotificationCenter.default.addObserver(forName:NSWindow.willCloseNotification,object:nil,queue:.main){[weak vm] n in
            if let win=n.object as? NSWindow,win === vm?.cleanWindow {vm?.cleanWindow=nil;vm?.sharing=false}
        }
        #if TESTING
        if check {testWindow(win,vm)}
        #endif
    }
    func makeMenu(){
        let bar=NSMenu()
        let first=bar.addItem(withTitle:"VanishCam",action:nil,keyEquivalent:"")
        let main=NSMenu(title:"VanishCam")
        main.addItem(withTitle:"О VanishCam",action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent:"")
        main.addItem(withTitle:"Как пользоваться",action:#selector(help),keyEquivalent:"?")
        main.addItem(.separator())
        main.addItem(withTitle:"Скрыть VanishCam",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        main.addItem(withTitle:"Завершить VanishCam",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        first.submenu=main
        let other=bar.addItem(withTitle:"Окно",action:nil,keyEquivalent:"")
        let windows=NSMenu(title:"Окно")
        windows.addItem(withTitle:"Открыть окно показа",action:#selector(showOutput),keyEquivalent:"o")
        windows.addItem(withTitle:"Свернуть",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        windows.addItem(withTitle:"Закрыть",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        other.submenu=windows
        NSApp.mainMenu=bar
    }
    @objc func help(){studio.help=true}
    @objc func showOutput(){studio.openOutput()}
    func windowWillClose(_ n:Notification){NSApp.terminate(nil)}
    func applicationWillTerminate(_ n:Notification){
        if let monitor {NSEvent.removeMonitor(monitor)}
        if let observer {NotificationCenter.default.removeObserver(observer)}
        studio.shutdown()
    }
}
