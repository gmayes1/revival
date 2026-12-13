import AppKit
import Metal
import simd

enum RenderError: Error, CustomStringConvertible {
    case noDevice
    case setup(String)
    case gpu(String)

    var description: String {
        switch self {
        case .noDevice: "no Metal device"
        case .setup(let text): "Metal setup failed: \(text)"
        case .gpu(let text): "GPU command failed: \(text)"
        }
    }
}

func perspective(fovY: Float, aspect: Float, near: Float, far: Float) -> simd_float4x4 {
    let y = 1 / tan(fovY / 2)
    let x = y / aspect
    let z = far / (near - far)
    return simd_float4x4(columns: (SIMD4(x, 0, 0, 0), SIMD4(0, y, 0, 0), SIMD4(0, 0, z, -1), SIMD4(0, 0, z * near, 0)))
}

func cameraViewProjection(_ state: CameraState, aspect: Float) -> simd_float4x4 {
    let forward = simd_normalize(state.target - state.eye)
    let side = simd_normalize(simd_cross(forward, SIMD3(0, 1, 0)))
    let up = simd_normalize(SIMD3<Float>(0, 1, 0) * cos(state.roll) + side * sin(state.roll))
    let view = lookAt(eye: state.eye, target: state.target, up: up)
    return perspective(fovY: state.fov * .pi / 180, aspect: aspect, near: 0.02, far: 40) * view
}

func lookAt(eye: SIMD3<Float>, target: SIMD3<Float>, up: SIMD3<Float>) -> simd_float4x4 {
    let f = simd_normalize(target - eye)
    let s = simd_normalize(simd_cross(f, up))
    let u = simd_cross(s, f)
    return simd_float4x4(
        columns: (
            SIMD4(s.x, u.x, -f.x, 0), SIMD4(s.y, u.y, -f.y, 0), SIMD4(s.z, u.z, -f.z, 0),
            SIMD4(-simd_dot(s, eye), -simd_dot(u, eye), simd_dot(f, eye), 1)
        ))
}

struct TextLine {
    let text: NSAttributedString
    let x: CGFloat
    let y: CGFloat
}

func fillText(_ texture: any MTLTexture, lines: [TextLine]) throws {
    let width = texture.width
    let height = texture.height
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else {
        throw RenderError.setup("text context")
    }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    for line in lines {
        line.text.draw(at: NSPoint(x: line.x, y: CGFloat(height) - line.y))
    }
    NSGraphicsContext.current = nil
    guard let data = context.data else { throw RenderError.setup("text data") }
    texture.replace(
        region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: data, bytesPerRow: width * 4)
}

func textTexture(device: any MTLDevice, width: Int, height: Int, lines: [TextLine]) throws -> any MTLTexture {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else {
        throw RenderError.setup("text context")
    }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    for line in lines {
        line.text.draw(at: NSPoint(x: line.x, y: CGFloat(height) - line.y))
    }
    NSGraphicsContext.current = nil
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .rgba8Unorm_srgb, width: width, height: height, mipmapped: false)
    descriptor.usage = .shaderRead
    descriptor.storageMode = .shared
    guard let texture = device.makeTexture(descriptor: descriptor), let data = context.data else {
        throw RenderError.setup("text texture")
    }
    texture.replace(
        region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: data, bytesPerRow: width * 4)
    return texture
}
