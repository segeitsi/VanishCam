import Vision
import AppKit
import AVFoundation

func writePNG(_ img:CGImage, _ name:String) throws {
    let b=NSBitmapImageRep(cgImage:img)
    try b.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:name+".png"))
}
func checkRenderer() throws {
    let r=try Renderer()
    guard let mask=Matte.make(Raster.scene,demo:true) else {throw RenderError("Mask")}
    print("Center",mask.center)
    let target=Raster.disconnected()
    let grid=CGContext(data:nil,width:1280,height:720,bitsPerComponent:8,bytesPerRow:5120,space:Raster.rgb,bitmapInfo:Raster.layout)!
    for e in Effect.allCases {
        let back=e == .lost ? target:Raster.room
        r.prepare(e,source:Raster.scene,target:back,matte:mask)
        let start=ProcessInfo.processInfo.systemUptime
        for i in 0...18 {
            guard let img=r.frame(Double(i)/18) else {throw RenderError("Metal failed")}
            if i==9 {
                grid.draw(img,in:CGRect(x:e.rawValue%4*320,y:360-(e.rawValue/4)*270,width:320,height:180))
                if e == .singularity {try writePNG(img,".build/hole")}
            }
            if i==0 || i==18 {
                let x=Raster.context(),y=Raster.context()
                x.draw(img,in:Raster.bounds);y.draw(i==0 ? Raster.scene:back,in:Raster.bounds)
                precondition(memcmp(x.data,y.data,1280*720*4)==0,"Endpoint \(e)")
            }
        }
        print(e.name,(ProcessInfo.processInfo.systemUptime-start)/19*1000)
    }
    try writePNG(grid.makeImage()!,".build/fx2")
    try writePNG(Raster.scene,".build/demo")
    var gate=SoundGate(),hits=0
    for i in 0..<350 {
        var samples=[Float](repeating:0,count:480)
        for j in samples.indices {
            if [51,54,170,171,172].contains(i){samples[j]=j%4==0 ? 0.21:0}
            if i>230 {samples[j]=0.1*sin(Float(j)*0.043)}
        }
        samples.withUnsafeBufferPointer {data in
            if gate.process(data,now:Double(i)/100,sensitivity:65).1 {hits+=1}
        }
    }
    precondition(hits==2)
    var raw:CVPixelBuffer?
    let attrs=[kCVPixelBufferCGImageCompatibilityKey:true,kCVPixelBufferCGBitmapContextCompatibilityKey:true] as CFDictionary
    precondition(CVPixelBufferCreate(nil,1280,720,kCVPixelFormatType_32BGRA,attrs,&raw)==0)
    let buffer=raw!
    VideoConverter.context.render(CIImage(cgImage:Raster.scene),to:buffer)
    let image=VideoConverter.convert(buffer,mirrored:true)!
    precondition(image.width==1280 && image.height==720)
    let request=VNGeneratePersonSegmentationRequest()
    request.qualityLevel = .balanced
    request.outputPixelFormat=kCVPixelFormatType_OneComponent8
    try VNImageRequestHandler(cgImage:image).perform([request])
    precondition(request.results?.first != nil)
    print("Vision, mirror, capture format and sound gate OK")
    for e in Effect.allCases where e != .blink {
        var images=[CGImage]()
        for intensity:Double in [0,100] {
            r.prepare(e,source:Raster.scene,target:Raster.room,matte:mask,amount:intensity)
            images.append(r.frame(0.52)!)
        }
        let x=Raster.context(),y=Raster.context()
        x.draw(images[0],in:Raster.bounds);y.draw(images[1],in:Raster.bounds)
        precondition(memcmp(x.data,y.data,1280*720*4) != 0,"Control failed: \(e)")
    }
    print("Check passed")
}
