import Foundation

/// Display-only, spatial noise reduction. No persistent history: movement and scene
/// cuts cannot inherit trails. Always estimate noise from the original sensor grid,
/// since interpolation makes adjacent output noise correlated.
public enum ThermalPreviewDenoiser {
    public static func noiseSigma(_ values: [Float], width: Int, height: Int) -> Float {
        guard valid(values, width, height) else { return 0 }
        var residuals: [Float] = []
        residuals.reserveCapacity(width*height/4)
        for y in stride(from: 0, to: height-1, by: 2) {
            for x in stride(from: 0, to: width-1, by: 2) {
                let i = y*width+x
                // Unit-energy diagonal high-pass cancels constant fields and ramps.
                residuals.append(abs((values[i]-values[i+1]-values[i+width]+values[i+width+1])/2))
            }
        }
        residuals.sort()
        // Robust Gaussian noise estimate. Cap conservatively so fine texture cannot
        // drive arbitrarily aggressive smoothing. This is a preview tuning limit,
        // not a measured/calibrated specification of the camera's noise.
        return min(0.12, residuals[residuals.count/2]/0.67449)
    }

    public static func smooth(_ values: [Float], width: Int, height: Int,
                              noiseSigma: Float, radius: Int = 4, subsample: Int = 1) -> [Float] {
        guard valid(values, width, height), noiseSigma.isFinite, noiseSigma > 0,
              (1...8).contains(radius), (1...2).contains(subsample) else { return values }
        // Center before computing moments to avoid cancellation at large absolute
        // temperatures. Double accumulation also keeps uniform regions uniform.
        let origin = Double(values[0])
        let centered = values.map { Double($0)-origin }
        // Fast guided-filter strategy: calculate slowly varying coefficients on
        // a half-sized grid, but apply them to every original high-resolution value.
        // This saves the four full-size box passes without downsampling the detail.
        let step = subsample == 2 && width%2 == 0 && height%2 == 0 && width >= 4 && height >= 4 ? 2 : 1
        let w = width/step, h = height/step, r = max(1,radius/step)
        let guide: [Double], guideSquare: [Double]
        if step == 2 {
            guide = (0..<w*h).map { i in
                let j = (i/w)*2*width+(i%w)*2
                return (centered[j]+centered[j+1]+centered[j+width]+centered[j+width+1])/4
            }
            // Pool second moments separately. Squaring the pooled mean would
            // erase thin/hot features from the variance estimate and soften them.
            guideSquare = (0..<w*h).map { i in
                let j = (i/w)*2*width+(i%w)*2
                return (centered[j]*centered[j]+centered[j+1]*centered[j+1]
                    + centered[j+width]*centered[j+width]+centered[j+width+1]*centered[j+width+1])/4
            }
        } else { guide = centered; guideSquare = centered.map { $0*$0 } }
        let mean = boxMean(guide, w, h, r)
        let squareMean = boxMean(guideSquare, w, h, r)
        let sigma = Double(min(0.12, noiseSigma))
        let noiseVariance = sigma*sigma
        var a = [Double](repeating: 0, count: guide.count), b = a
        for i in guide.indices {
            let variance = max(0, squareMean[i]-mean[i]*mean[i])
            // Subtract expected noise power in flat neighborhoods; cap the gain
            // at the previous guided-filter response in textured neighborhoods.
            // This avoids trading stronger flat-field cleanup for noisier edges.
            let signalGain = max(0, variance-noiseVariance)/max(variance,noiseVariance)
            a[i] = min(signalGain,variance/(variance+2*noiseVariance))
            b[i] = (1-a[i])*mean[i]
        }
        // Average overlapping local linear models (self-guided filter). Flat areas
        // approach their local mean; high-contrast structure retains its shape.
        // Averaging coefficients avoids visible boundaries between local windows.
        let meanA = boxMean(a, w, h, r)
        let meanB = boxMean(b, w, h, r)
        if step == 2 {
            return values.indices.map { i in
                let x = min(Double(w-1),max(0,(Double(i%width)+0.5)/2-0.5))
                let y = min(Double(h-1),max(0,(Double(i/width)+0.5)/2-0.5))
                let ix = Int(x), iy = Int(y), jx = min(w-1,ix+1), jy = min(h-1,iy+1)
                let fx = x-Double(ix), fy = y-Double(iy)
                func sample(_ field: [Double]) -> Double {
                    (field[iy*w+ix]*(1-fx)+field[iy*w+jx]*fx)*(1-fy)
                        + (field[jy*w+ix]*(1-fx)+field[jy*w+jx]*fx)*fy
                }
                let filtered = Float(origin+sample(meanA)*centered[i]+sample(meanB))
                // Protect high-contrast small features that coarse coefficients
                // could dilute. Do not clip corrections in noise-only regions:
                // that leaves isolated bright/dark noise speckles behind.
                if abs(centered[i]-sample(mean)) > 6*sigma {
                    let limit = Float(sigma)
                    return min(values[i]+limit,max(values[i]-limit,filtered))
                }
                return filtered
            }
        }
        return values.indices.map { Float(origin+meanA[$0]*centered[$0]+meanB[$0]) }
    }

    private static func valid(_ values: [Float], _ width: Int, _ height: Int) -> Bool {
        (2...512).contains(width) && (2...384).contains(height)
            && values.count == width*height && values.allSatisfy(\.isFinite)
    }

    /// Separable running sums: work stays linear in the image size, including
    /// clipped border windows, instead of visiting a full square per output pixel.
    private static func boxMean(_ values: [Double], _ width: Int, _ height: Int, _ radius: Int) -> [Double] {
        var horizontal = values, output = values
        for y in 0..<height {
            let row = y*width
            var sum = values[row...row+min(radius, width-1)].reduce(0,+)
            for x in 0..<width {
                horizontal[row+x] = sum/Double(min(width-1,x+radius)-max(0,x-radius)+1)
                if x-radius >= 0 { sum -= values[row+x-radius] }
                if x+radius+1 < width { sum += values[row+x+radius+1] }
            }
        }
        for x in 0..<width {
            var sum = (0...min(radius,height-1)).reduce(0.0) { $0+horizontal[$1*width+x] }
            for y in 0..<height {
                output[y*width+x] = sum/Double(min(height-1,y+radius)-max(0,y-radius)+1)
                if y-radius >= 0 { sum -= horizontal[(y-radius)*width+x] }
                if y+radius+1 < height { sum += horizontal[(y+radius+1)*width+x] }
            }
        }
        return output
    }
}
