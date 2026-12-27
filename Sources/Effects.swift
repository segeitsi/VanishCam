import AppKit
import Metal
import Vision
import CoreImage

enum Effect: Int, CaseIterable, Identifiable {
    case blink, singularity, glitch, tape, lag, smoke, gravity, lost
    var id: Int { rawValue }
    var name: String {
        ["Мгновение", "Чёрная дыра", "Глитч", "Видеокассета", "Зависание", "Дым", "Гравитация", "Обрыв связи"][rawValue]
    }
    var icon: String {
        ["bolt.fill","hurricane","waveform.path.ecg","videoprojector","square.grid.3x3.topleft.filled","smoke.fill","arrow.down.to.line","wifi.slash"][rawValue]
    }
    var duration: Double { [0,1.58,0.42,0.88,1.11,1.86,0.67,1.25][rawValue] }
    var controlName: String {
        ["", "Размер воронки", "Сдвиг каналов", "Сила помех", "Размер блоков", "Плотность дыма", "Длина шлейфа", "Затемнение"][rawValue]
    }
    var needsMask: Bool { self == .singularity || self == .smoke || self == .gravity }
}

enum Raster {
    static let w = 1280, h = 720
    static let bounds = CGRect(x:0,y:0,width:w,height:h)
    static let rgb = CGColorSpace(name:CGColorSpace.sRGB)!
    static let layout = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    static func context() -> CGContext {
        CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:rgb,bitmapInfo:layout)!
    }
    static func image(_ name:String) -> CGImage {
        let u = Bundle.main.url(forResource:name,withExtension:"png")!
        return CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(u as CFURL,nil)!,0,nil)!
    }
    static let room = image("Room")
    static let guest = image("Guest")
    static let scene: CGImage = {
        let c = context()
        c.draw(room,in:bounds)
        c.draw(guest,in:bounds)
        return c.makeImage()!
    }()
    static func disconnected() -> CGImage {
        let c=context()
        c.setFillColor(NSColor(calibratedWhite:0.105, alpha:1).cgColor)
        c.fill(bounds)
        let ns = NSGraphicsContext(cgContext:c,flipped:false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=ns
        for (text,size,y) in [("Соединение потеряно",42.0,308.0),("Повторное подключение…",26.0,252.0)] {
            let str=NSAttributedString(string:text,attributes:[
                .font:NSFont.systemFont(ofSize:size,weight:size>30 ? .semibold:.regular),
                .foregroundColor:NSColor(white:size>30 ? 0.96:0.64,alpha:1)])
            str.draw(at:CGPoint(x:640-str.size().width/2,y:y))
        }
        let icon=NSImage(systemSymbolName:"wifi.slash",accessibilityDescription:nil)?
            .withSymbolConfiguration(.init(hierarchicalColor:.systemRed))
        icon?.draw(in:CGRect(x:590,y:400,width:100,height:82))
        NSGraphicsContext.restoreGraphicsState()
        return c.makeImage()!
    }
}

struct Matte {
    let bytes: [UInt8]
    let center: SIMD2<Float>
    static let empty=Matte(bytes:[UInt8](repeating:0,count:Raster.w*Raster.h),center:[0.5,0.5])
    static func make(_ image:CGImage,demo:Bool) -> Matte? {
        let w=Raster.w,h=Raster.h
        var data=[UInt8](repeating:0,count:w*h)
        if demo {
            let c=Raster.context()
            c.draw(Raster.guest,in:Raster.bounds)
            let src=c.data!.assumingMemoryBound(to:UInt8.self)
            for i in data.indices { data[i]=src[i*4+3] }
        } else {
            let request=VNGeneratePersonSegmentationRequest()
            request.qualityLevel = .balanced
            request.outputPixelFormat=kCVPixelFormatType_OneComponent8
            do { try VNImageRequestHandler(cgImage:image).perform([request]) } catch { return nil }
            guard let buffer=request.results?.first?.pixelBuffer else { return nil }
            let ci=CIImage(cvPixelBuffer:buffer)
            let resized=ci.transformed(by:CGAffineTransform(scaleX:CGFloat(w)/ci.extent.width,y:CGFloat(h)/ci.extent.height))
                .clampedToExtent().applyingGaussianBlur(sigma:1.75).cropped(to:Raster.bounds)
            guard let mask=VideoConverter.context.createCGImage(resized,from:Raster.bounds) else {return nil}
            data.withUnsafeMutableBytes { raw in
                let c=CGContext(data:raw.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,
                                space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue)!
                c.draw(mask,in:Raster.bounds)
            }
        }
        var x=0,y=0,n=0
        for i in stride(from:0,to:w*h,by:4) where data[i]>120 {
            x+=i%w;y+=i/w;n+=1
        }
        guard n>w*h/1500 else {return nil}
        return Matte(bytes:data,center:[Float(x)/Float(n*w),Float(y)/Float(n*h)])
    }
}

struct RenderError: LocalizedError {
    var errorDescription:String?
    init(_ text:String){errorDescription=text}
}

// The textures are reused across frames. All methods run on the render queue.
final class Renderer {
    private let queue:MTLCommandQueue
    private let pipeline:MTLComputePipelineState
    private let textures:[MTLTexture]
    private var params=SIMD4<Float>()
    private var amount:Float=0.5
    private let pixels=Raster.context()
    init() throws {
        guard let device=MTLCreateSystemDefaultDevice(),let q=device.makeCommandQueue(),
              let url=Bundle.main.url(forResource:"Transitions",withExtension:"metal") else {
            throw RenderError("Не удалось запустить Metal.")
        }
        queue=q
        let library=try device.makeLibrary(source:String(contentsOf:url,encoding:.utf8),options:nil)
        guard let kernel=library.makeFunction(name:"transition") else {throw RenderError("Ошибка загрузки переходов.")}
        pipeline=try device.makeComputePipelineState(function:kernel)
        textures=try (0..<4).map { i in
            let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:i==2 ? .r8Unorm:.bgra8Unorm,
                width:Raster.w,height:Raster.h,mipmapped:false)
            desc.usage=i==3 ? .shaderWrite:.shaderRead
            desc.storageMode = .shared
            guard let texture=device.makeTexture(descriptor:desc) else {throw RenderError("Недостаточно памяти для перехода.")}
            return texture
        }
    }
    private var region:MTLRegion { MTLRegionMake2D(0,0,Raster.w,Raster.h) }
    func prepare(_ effect:Effect, source:CGImage, target:CGImage, matte:Matte,amount:Double=50) {
        self.amount=Float(amount/100)
        params=[Float(effect.rawValue),0,matte.center.x,matte.center.y]
        let c=Raster.context()
        for (i,image) in [source,target].enumerated() {
            c.draw(image,in:Raster.bounds)
            textures[i].replace(region:region,mipmapLevel:0,withBytes:c.data!,bytesPerRow:Raster.w*4)
        }
        matte.bytes.withUnsafeBytes { textures[2].replace(region:region,mipmapLevel:0,withBytes:$0.baseAddress!,bytesPerRow:Raster.w) }
    }
    func frame(_ fraction:Double) -> CGImage? {
        guard let command=queue.makeCommandBuffer(),let encoder=command.makeComputeCommandEncoder() else { return nil }
        params.y=Float(fraction)
        encoder.setComputePipelineState(pipeline)
        for (i,texture) in textures.enumerated(){encoder.setTexture(texture,index:i)}
        encoder.setBytes(&params,length:MemoryLayout<SIMD4<Float>>.size,index:0)
        encoder.setBytes(&amount,length:MemoryLayout<Float>.size,index:1)
        encoder.dispatchThreads(.init(width:Raster.w,height:Raster.h,depth:1),
                                threadsPerThreadgroup:.init(width:16,height:16,depth:1))
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else {return nil}
        textures[3].getBytes(pixels.data!,bytesPerRow:Raster.w*4,from:region,mipmapLevel:0)
        return pixels.makeImage()
    }
}
