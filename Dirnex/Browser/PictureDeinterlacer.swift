import CoreVideo
import Metal

/// Makes one field of an interlaced picture into a whole picture on the GPU (PLAN.md §M42 ▸
/// Deinterlacing), with the kernel in `PictureDeinterlacer.metal`.
///
/// It reads VideoToolbox's own pictures in place, as Metal textures over their IOSurfaces, which the
/// decoder makes only when asked (`SampleBufferPictures`), and writes into pictures of the same format
/// and size from a pool. Three formats are read: packed `2vuy`, which the MPEG-2 decoder gives, and the
/// two-plane `420v` and `420f` H.264's gives. Anything else comes back `nil`, and is shown whole.
///
/// A PAL field costs 0.7 ms on an M4 Max, waiting for the GPU included, against 5.8 ms for a loop of
/// the same kind on one CPU core (measured 2026-12-08). Used on the feed's queue alone.
final class PictureDeinterlacer {
    private let queue: MTLCommandQueue
    private let pipeline: MTLComputePipelineState
    private let textures: CVMetalTextureCache
    private var pool: CVPixelBufferPool?
    /// The format and size `pool` makes.
    private var poolShape: Shape?

    /// A picture's pixel format and size, which its neighbours and its output share.
    private struct Shape: Equatable {
        let format: OSType
        let width: Int
        let height: Int

        init(_ image: CVPixelBuffer) {
            format = CVPixelBufferGetPixelFormatType(image)
            width = CVPixelBufferGetWidth(image)
            height = CVPixelBufferGetHeight(image)
        }
    }

    /// The pixel formats the kernel reads.
    static let formats: Set<OSType> = [
        kCVPixelFormatType_422YpCbCr8,
        kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
    ]

    /// `nil` on a Mac with no Metal device, or when the kernel cannot be loaded.
    init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = try? device.makeDefaultLibrary(
                  bundle: Bundle(for: PictureDeinterlacer.self)
              ),
              let function = library.makeFunction(name: "deinterlaceField"),
              let pipeline = try? device.makeComputePipelineState(function: function)
        else { return nil }
        var textures: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(nil, nil, device, nil, &textures) == kCVReturnSuccess,
              let textures
        else { return nil }
        self.queue = queue
        self.pipeline = pipeline
        self.textures = textures
    }

    /// The field of `picture` kept as given, the other field's rows made up from it and from the
    /// pictures `previous` and `next` either side; `nil` when the picture's format is not one the kernel
    /// reads, or it is not on an IOSurface.
    ///
    /// - Parameters:
    ///   - isTop: Whether the field kept is the top one, the picture's even rows.
    ///   - isSecond: Whether it is the later of the picture's two fields, which is made up with the
    ///     next picture rather than the one before.
    func field(
        of picture: CVPixelBuffer,
        previous: CVPixelBuffer,
        next: CVPixelBuffer,
        isTop: Bool,
        isSecond: Bool
    ) -> CVPixelBuffer? {
        let shape = Shape(picture)
        guard Self.formats.contains(shape.format), let output = makeOutput(shape) else { return nil }
        // Lets go of the textures over pictures the last field read, which nothing holds any more.
        CVMetalTextureCacheFlush(textures, 0)
        // A neighbour of another shape, as across a change of size in the stream, is left out.
        let previous = Shape(previous) == shape ? previous : picture
        let next = Shape(next) == shape ? next : picture
        let pictures = [previous, picture, next, output]
        let planes = pictures.compactMap(planes)
        guard planes.count == pictures.count,
              planes.allSatisfy({ $0.count == planes[3].count }),
              let buffer = queue.makeCommandBuffer(),
              let encoder = buffer.makeComputeCommandEncoder()
        else { return nil }
        encoder.setComputePipelineState(pipeline)
        for plane in planes[3].indices {
            var parameters = Parameters(
                keptParity: isTop ? 0 : 1,
                secondField: isSecond ? 1 : 0,
                layout: planes[3][plane].layout
            )
            for (index, picturePlanes) in planes.enumerated() {
                encoder.setTexture(picturePlanes[plane].texture, index: index)
            }
            encoder.setBytes(&parameters, length: MemoryLayout<Parameters>.size, index: 0)
            let texture = planes[3][plane].texture
            encoder.dispatchThreads(
                MTLSize(width: texture.width, height: texture.height, depth: 1),
                threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1)
            )
        }
        encoder.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        guard buffer.status == .completed else { return nil }
        CVBufferPropagateAttachments(picture, output)
        return output
    }

    /// The kernel's `FieldParameters`.
    private struct Parameters {
        let keptParity: UInt32
        let secondField: UInt32
        let layout: UInt32
    }

    /// One plane of a picture as the kernel reads it: its bytes as a texture of one byte each, and how
    /// they are laid out. The `CVMetalTexture` holds the picture while the GPU reads it.
    private struct Plane {
        let texture: MTLTexture
        let layout: UInt32
        let holder: CVMetalTexture
    }

    /// `image`'s planes, or `nil` when one cannot be read as a texture.
    private func planes(_ image: CVPixelBuffer) -> [Plane]? {
        let planar = CVPixelBufferIsPlanar(image)
        var planes: [Plane] = []
        for plane in 0..<(planar ? CVPixelBufferGetPlaneCount(image) : 1) {
            // Bytes, not samples: `2vuy` has two to a pixel, and the chroma plane a Cb and a Cr.
            let width = planar
                ? CVPixelBufferGetWidthOfPlane(image, plane) * (plane == 0 ? 1 : 2)
                : CVPixelBufferGetWidth(image) * 2
            let height = planar ? CVPixelBufferGetHeightOfPlane(image, plane) : CVPixelBufferGetHeight(
                image
            )
            var holder: CVMetalTexture?
            guard CVMetalTextureCacheCreateTextureFromImage(
                      nil, textures, image, nil, .r8Uint, width, height, plane, &holder
                  ) == kCVReturnSuccess,
                  let holder,
                  let texture = CVMetalTextureGetTexture(holder)
            else { return nil }
            planes.append(Plane(
                texture: texture,
                layout: planar ? (plane == 0 ? 1 : 2) : 0,
                holder: holder
            ))
        }
        return planes
    }

    /// A picture of `shape` to write a field into, from a pool made again when the shape changes.
    private func makeOutput(_ shape: Shape) -> CVPixelBuffer? {
        if poolShape != shape {
            pool = nil
            poolShape = shape
            let attributes: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: shape.format,
                kCVPixelBufferWidthKey: shape.width,
                kCVPixelBufferHeightKey: shape.height,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
                kCVPixelBufferMetalCompatibilityKey: true
            ]
            CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
        }
        guard let pool else { return nil }
        var output: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &output)
        return output
    }
}
