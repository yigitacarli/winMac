import CoreGraphics
import Foundation

/// One bounded, editor-only raster. Full-resolution source/export never
/// uses this cache. The key changes only on committed marks or preview size.
@MainActor
final class CapturePreviewRaster {
    static let maxPixels=4_000_000
    private struct Key: Equatable {
        let revision:UInt64
        let width:Int
        let height:Int
    }
    private var key:Key?
    private var cached:CGImage?
    private(set) var builds=0
    func invalidate() { key=nil; cached=nil }

    func image(base:CGImage,strokes:[CaptureStroke],revision:UInt64,size:CGSize,scale:CGFloat)->CGImage? {
        guard size.width.isFinite,size.height.isFinite,scale.isFinite,
              size.width>0,size.height>0,scale>0 else { return nil }
        // Preserve aspect ratio, cap one raster at 16 MB.
        let safeScale=min(scale,4)
        let requestedW=size.width*safeScale,requestedH=size.height*safeScale
        guard requestedW.isFinite,requestedH.isFinite,requestedW*requestedH > 0 else { return nil }
        let cap=min(1, sqrt(Double(Self.maxPixels)/(requestedW*requestedH)),
                    16_384/max(requestedW,requestedH))
        guard cap.isFinite,cap>0 else { return nil }
        let width=max(1,Int(floor(requestedW*cap))),height=max(1,Int(floor(requestedH*cap)))
        guard width*height<=Self.maxPixels else { return nil }
        let next=Key(revision:revision,width:width,height:height)
        if key == next,let cached { return cached }
        invalidate()
        guard let context=CaptureBitmap.context(width:width,height:height,source:base) else { return nil }
        let pixels=CGSize(width:width,height:height)
        context.interpolationQuality = .medium
        context.draw(base,in:CGRect(origin:.zero,size:pixels))
        context.translateBy(x:0,y:pixels.height)
        context.scaleBy(x:1,y:-1)
        CaptureAnnotations.draw(strokes,in:context,size:pixels,referencePixelSize:CGSize(width:base.width,height:base.height))
        guard let image=context.makeImage() else { return nil }
        key=next; cached=image; builds+=1
        return image
    }
}
