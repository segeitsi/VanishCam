import AppKit
func testWindow(_ window:NSWindow,_ vm:Studio){
    func shot(_ name:String){
        let v=window.contentView!
        v.layoutSubtreeIfNeeded()
        guard let rep=v.bitmapImageRepForCachingDisplay(in:v.bounds) else {fatalError()}
        v.cacheDisplay(in:v.bounds,to:rep)
        try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:".build/"+name+".png"))
    }
    DispatchQueue.main.asyncAfter(deadline:.now()+0.8){
        shot("native")
        window.setContentSize(NSSize(width:1000,height:705))
        vm.toggle()
        DispatchQueue.main.asyncAfter(deadline:.now()+0.77){shot("native-small")}
        DispatchQueue.main.asyncAfter(deadline:.now()+2.1){
            precondition(vm.phase == .hidden && vm.warning==nil)
            vm.openOutput()
            vm.toggle()
            DispatchQueue.main.asyncAfter(deadline:.now()+2.1){
                precondition(vm.phase == .visible && vm.sharing)
                vm.cleanWindow?.close()
                precondition(!vm.sharing)
                print("GUI OK")
                NSApp.terminate(nil)
            }
        }
    }
}
