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
                              noiseSigma: Float, radius: Int = 4) -> [Float] {
        guard valid(values, width, height), noiseSigma.isFinite, noiseSigma > 0,
              (1...8).contains(radius) else { return values }
        // Center before computing moments to avoid cancellation at large absolute
        // temperatures. Double accumulation also keeps uniform regions uniform.
        let origin = Double(values[0])
        let centered = values.map { Double($0)-origin }
        let mean = boxMean(centered, width, height, radius)
        let squareMean = boxMean(centered.map { $0*$0 }, width, height, radius)
        let sigma = Double(min(0.12, noiseSigma))
        let regularization = 2*sigma*sigma
        var a = [Double](repeating: 0, count: values.count), b = a
        for i in values.indices {
            let variance = max(0, squareMean[i]-mean[i]*mean[i])
            a[i] = variance/(variance+regularization)
            b[i] = (1-a[i])*mean[i]
        }
        // Average overlapping local linear models (self-guided filter). Flat areas
        // approach their local mean; high-contrast structure retains its shape.
        // Averaging coefficients avoids visible boundaries between local windows.
        let meanA = boxMean(a, width, height, radius)
        let meanB = boxMean(b, width, height, radius)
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
