import AppKit
import Metal
import MetalEngine
import GeneralRows
import TGUIKit
import XCTest
@testable import PeerInfoUI

final class ProfileGiftGlassTests: XCTestCase {
    private let side = 176

    private func render(
        _ passes: [ProfileGiftDropLayer.Pass],
        parameters: ProfileGiftDropLayer.Parameters,
        device: MTLDevice,
        background: MTLClearColor = MTLClearColorMake(0, 0, 0, 0),
        stars: [Float] = [],
        symbol: MTLTexture? = nil
    ) throws -> [UInt8] {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: side, height: side, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = .renderTarget
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let command = try XCTUnwrap(device.makeCommandQueue()?.makeCommandBuffer())
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = background
        pass.colorAttachments[0].storeAction = .store
        let encoder = try XCTUnwrap(command.makeRenderCommandEncoder(descriptor: pass))
        for drawPass in passes {
            ProfileGiftDropLayer.draw(drawPass, encoder: encoder, rect: CGRect(x: 0, y: 0, width: 1, height: 1),
                                      size: CGSize(width: side, height: side), parameters: parameters, stars: stars, symbol: symbol)
        }
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        XCTAssertEqual(command.status, .completed)
        XCTAssertNil(command.error)
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        texture.getBytes(&bytes, bytesPerRow: side * 4, from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0)
        return bytes
    }

    func testMusicLightingDimsTheBackdropAndAddsGiftColor() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let center = Float(side) / 2
        let parameters = ProfileGiftDropLayer.Parameters(
            geometry: SIMD4(center, center, 32, 1), motion: SIMD4(0, 0, 1, 0),
            pullSquash: .zero, tint: .zero, extra: SIMD4(1, 0, 0, 0)
        )
        let background = MTLClearColorMake(0.5, 0.5, 0.5, 1)
        let empty = try render([.club], parameters: parameters, device: device, background: background)
        let lit = try render([.club], parameters: parameters, device: device, background: background,
                             stars: [center, center, 16, 1, 0, 0, 1])
        let pixel = ((side / 2) * side + (side / 2)) * 4
        XCTAssertEqual(Double(empty[pixel + 2]), 64, accuracy: 2)
        XCTAssertEqual(lit[pixel], empty[pixel])
        XCTAssertGreaterThan(lit[pixel + 2], empty[pixel + 2] + 80)
    }

    private func coveredColumns(in mask: [UInt8]) throws -> ClosedRange<Int> {
        let y = side / 2
        let covered = (0 ..< side).filter { mask[((y * side + $0) * 4) + 3] > 128 }
        return try XCTUnwrap(covered.first) ... XCTUnwrap(covered.last)
    }

    func testGiftForegroundSpansTheTableAndPassesEmptyHitsThrough() {
        UITestBootstrap.install()
        let viewport = View(frame: CGRect(x: 0, y: 0, width: 700, height: 700))
        let table = TableView(frame: CGRect(x: 12, y: 28, width: 676, height: 640))
        let navigation = View(frame: CGRect(x: 12, y: 28, width: 676, height: 64))
        table.layer?.cornerRadius = 24
        viewport.addSubview(table)
        viewport.addSubview(navigation)

        let spawn = SpawnGiftsView(frame: CGRect(x: 38, y: 100, width: 600, height: 260))
        table.contentView.addSubview(spawn)
        spawn.updateViewport(in: table)

        let foreground = spawn.displayHost(for: 0)
        XCTAssertTrue(spawn.displayHost(for: -1) === spawn)
        XCTAssertTrue(spawn.displayHost(for: 500) === foreground)
        XCTAssertTrue(viewport.subviews[0] === table)
        XCTAssertTrue(viewport.subviews[1] === foreground)
        XCTAssertTrue(viewport.subviews[2] === navigation)
        XCTAssertEqual(foreground.frame, table.frame)
        XCTAssertEqual(foreground.layer?.cornerRadius, table.layer?.cornerRadius)
        XCTAssertEqual(spawn.motionBounds.size, table.bounds.size)
        XCTAssertGreaterThan(spawn.motionBounds.maxY, spawn.bounds.maxY)
        XCTAssertNil(foreground.layer?.mask)
        XCTAssertEqual(foreground.layer?.isOpaque, false)
        XCTAssertNil(foreground.hitTest(CGPoint(x: 200, y: 450)))

        table.frame.size.height += 20
        spawn.updateViewport(in: table)
        XCTAssertEqual(foreground.frame, table.frame)

        spawn.removeFromSuperview()
        spawn.updateViewport(in: nil)
        XCTAssertNil(foreground.superview)
        XCTAssertTrue(spawn.motionBounds.isEmpty)
    }

    func testGiftBubbleOutlineStaysBelowTheViewportTop() throws {
        UITestBootstrap.install()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let viewport = View(frame: CGRect(x: 0, y: 0, width: 680, height: 640))
        let table = TableView(frame: CGRect(x: 12, y: 24, width: 656, height: 600))
        let container = GeneralRowContainerView(frame: CGRect(x: 0, y: 36, width: 656, height: 240))
        let spawn = SpawnGiftsView(frame: container.bounds)
        viewport.addSubview(table)
        table.contentView.addSubview(container)
        container.addSubview(spawn)
        spawn.updateViewport(in: table)
        let area = spawn.motionBounds
        XCTAssertLessThan(area.minY, spawn.bounds.minY)
        let foreground = spawn.displayHost(for: 1)
        let orbit = ProfileOrbit(ids: ["gift"])
        var moment = try XCTUnwrap(orbit.step(dt: 1.0 / 60, now: 1, pulse: .silence).first)
        let center = Float(side) / 2
        let radius: CGFloat = 34
        for (depth, pull) in [(CGFloat(-20), CGSize.zero), (CGFloat(40), CGSize(width: 20, height: -240))] {
            moment.pull = pull
            moment.squash = pull == .zero ? .zero : CGSize(width: 0.3, height: 0)
            moment.liquid = 1.5
            let liquidPull = ProfileGiftGlass.liquidPull(pull, radius: radius, orbitRadius: moment.radius)
            let parameters = ProfileGiftDropLayer.Parameters(
                geometry: SIMD4(center, center, Float(radius), 1), motion: SIMD4(1, 0.9, 1.575, 0),
                pullSquash: SIMD4(Float(liquidPull.width), Float(liquidPull.height), Float(moment.squash.width), Float(moment.squash.height)),
                tint: .zero, extra: .zero
            )
            let mask = try render([.lensMask], parameters: parameters, device: device)
            let top = try XCTUnwrap((0 ..< side).first { y in
                (0 ..< side).contains { x in mask[(y * side + x) * 4 + 3] > 128 }
            })
            let topExtent = CGFloat(center) - CGFloat(top)
            let host = spawn.displayHost(for: depth)
            let hostTop = spawn.convert(CGPoint.zero, from: host).y
            let rawPosition = CGPoint(x: 270, y: hostTop + 15)
            XCTAssertLessThan(host.convert(rawPosition, from: spawn).y, topExtent)
            let clearance = ProfileGiftGlass.topClearance(radius: radius, moment: moment)
            let fitted = spawn.displayPosition(rawPosition, in: host, viewport: area, clearance: clearance)
            XCTAssertGreaterThanOrEqual(host.convert(fitted, from: spawn).y, topExtent)
            XCTAssertEqual(fitted.x, rawPosition.x)
        }

        let clearance = ProfileGiftGlass.topClearance(radius: radius, moment: moment)
        let comfortable = CGPoint(x: 270, y: area.minY + clearance + 20)
        XCTAssertEqual(spawn.displayPosition(comfortable, in: foreground, viewport: area, clearance: clearance), comfortable)

        container.frame.origin.y -= 60
        spawn.updateViewport(in: table)
        let movedArea = spawn.motionBounds
        XCTAssertEqual(movedArea.minY - area.minY, 60, accuracy: 0.001)
        for host in [spawn, foreground] {
            let fitted = spawn.displayPosition(.zero, in: host, viewport: movedArea, clearance: clearance)
            XCTAssertGreaterThanOrEqual(fitted.y - movedArea.minY, clearance)
        }
    }

    func testForegroundLensRefractsWindowContents() throws {
        UITestBootstrap.install()
        let size = CGSize(width: 420, height: 420)
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: 120, y: 120), size: size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hasShadow = false
        defer { window.close() }

        let viewport = View(frame: size.bounds)
        window.contentView = viewport
        let table = TableView(frame: size.bounds)
        viewport.addSubview(table)
        let pattern = View(frame: size.bounds)
        table.contentView.addSubview(pattern)
        for index in 0..<30 {
            let stripe = View(frame: CGRect(x: index * 14, y: 0, width: 14, height: 420))
            stripe.backgroundColor = index.isMultiple(of: 2) ? .systemBlue : .systemYellow
            pattern.addSubview(stripe)
        }
        let spawn = SpawnGiftsView(frame: CGRect(x: 0, y: 0, width: 420, height: 120))
        table.contentView.addSubview(spawn)
        spawn.updateViewport(in: table)
        let foreground = try XCTUnwrap(spawn.displayHost(for: 500).layer)
        let bubble = SimpleLayer()
        bubble.bounds = CGRect(x: 0, y: 0, width: 140, height: 140)
        bubble.position = CGPoint(x: 210, y: 210)
        foreground.addSublayer(bubble)

        let glass = try XCTUnwrap(ProfileGiftGlass(tint: .systemBlue))
        glass.attach(to: bubble, sticker: SimpleLayer())
        let orbit = ProfileOrbit(ids: ["gift"])
        let moment = try XCTUnwrap(orbit.step(dt: 1.0 / 60.0, now: 1, pulse: ProfileOrbitPulse()).first)
        window.orderFrontRegardless()

        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let address = try XCTUnwrap(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"))
        let captureWindow = unsafeBitCast(address, to: Capture.self)
        func capture(lens: Bool) throws -> (interiors: [PixelBuffer], outside: PixelBuffer) {
            glass.update(radius: 70, scale: window.backingScaleFactor, time: 1, moment: moment, stars: [], showsLens: lens)
            MetalEngine.shared.rootLayer.displayIfNeeded()
            CATransaction.flush()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.25))
            let options: CGWindowImageOption = [.boundsIgnoreFraming, .bestResolution]
            guard let image = captureWindow(.null, CGWindowListOption.optionIncludingWindow.rawValue,
                                            UInt32(window.windowNumber), options.rawValue)?.takeRetainedValue(),
                  image.width > 0 else {
                throw XCTSkip("WindowServer did not provide an image of the test window")
            }
            let scale = CGFloat(image.width) / size.width
            let interiors = try stride(from: 161, through: 259, by: 14).map { center in
                let stripeInterior = CGRect(x: (CGFloat(center) - 1) * scale, y: 175 * scale, width: 2 * scale, height: 70 * scale)
                return PixelBuffer(try XCTUnwrap(image.cropping(to: stripeInterior)))
            }
            let outside = CGRect(x: 20 * scale, y: 180 * scale, width: 40 * scale, height: 40 * scale)
            let outsidePixels = PixelBuffer(try XCTUnwrap(image.cropping(to: outside)))
            if let proof = ProcessInfo.processInfo.environment["PEER_INFO_BUBBLE_VIEWPORT_PROOF"] {
                let name = lens ? "native-bubble-viewport-refracted.png" : "native-bubble-viewport-no-lens.png"
                PixelBuffer(image).write(to: URL(fileURLWithPath: proof).appendingPathComponent(name).path)
            }
            return (interiors, outsidePixels)
        }
        let baseline = try capture(lens: false)
        let refracted = try capture(lens: true)
        let interiorChanges = zip(baseline.interiors, refracted.interiors).reduce(0) { total, stripe in
            total + stripe.0.differingPixels(from: stripe.1, tolerance: 12)
        }
        XCTAssertGreaterThan(interiorChanges, 150)
        XCTAssertEqual(baseline.outside.differingPixels(from: refracted.outside, tolerance: 12), 0)
    }

    func testHeldGiftCanCrossTheActionRow() throws {
        let orbit = ProfileOrbit(ids: ["gift"])
        orbit.center = .zero
        orbit.bounds = CGRect(x: -205, y: -120, width: 410, height: 660)
        orbit.cruise = 0
        _ = orbit.step(dt: 1.0 / 60.0, now: 0, pulse: ProfileOrbitPulse())
        let idle = try XCTUnwrap(orbit.step(dt: 1.0 / 60.0, now: 1, pulse: ProfileOrbitPulse()).first)
        XCTAssertEqual(orbit.drag(translation: .zero, from: idle.position, now: 1), .grabbed("gift"))
        let translation = CGSize(width: -45, height: 430)
        _ = orbit.drag(translation: translation, from: idle.position, now: 1.1)
        var held = idle
        for tick in 0..<60 {
            held = try XCTUnwrap(orbit.step(dt: 1.0 / 60.0, now: 1.1 + Double(tick) / 60.0, pulse: ProfileOrbitPulse()).first)
        }
        XCTAssertGreaterThan(held.position.y, 300)
        XCTAssertGreaterThan(held.z, 0)
        XCTAssertGreaterThan(held.radius, idle.radius)
    }

    func testSharedIOSGiftShaderDrawsMovingGlassAndLens() throws {
        _ = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        XCTAssertTrue(ProfileGiftDropLayer.isAvailable)
        let device = MetalEngine.shared.device
        let center = Float(side / 2)
        let idle = ProfileGiftDropLayer.Parameters(
            geometry: SIMD4(center, center, 30, 1),
            motion: SIMD4(0, 0, 1, 0),
            pullSquash: .zero,
            tint: SIMD4(0.52, 0.91, 0.66, 1),
            extra: SIMD4(0, 1, 0, 0)
        )
        var pulled = idle
        pulled.pullSquash.x = 16.5
        pulled.tint.w = 2
        let restMask = try coveredColumns(in: render([.lensMask], parameters: idle, device: device))
        let pulledMask = try coveredColumns(in: render([.lensMask], parameters: pulled, device: device))
        XCTAssertGreaterThan(pulledMask.upperBound - restMask.upperBound, 14)
        XCTAssertLessThan(pulledMask.lowerBound, pulledMask.upperBound)
        XCTAssertLessThan(pulledMask.upperBound, side - 16)

        var mapping = pulled
        mapping.tint.w = 0.7
        mapping.extra.z = 54
        mapping.extra.w = 1.47
        let map = try render([.lensMap], parameters: mapping, device: device)
        let nearRim = ((side / 2) * side + pulledMask.upperBound - 3) * 4
        XCTAssertLessThanOrEqual(abs(Int(map[2]) - 128), 1)
        XCTAssertGreaterThan(abs(Int(map[nearRim + 2]) - 128), 10)

        let starImage = try XCTUnwrap(generateImage(CGSize(width: 16, height: 16), contextGenerator: { size, context in
            context.setFillColor(NSColor.white.cgColor)
            context.fillEllipse(in: size.bounds.insetBy(dx: 2, dy: 2))
        }))
        let symbol = try XCTUnwrap(ProfileGiftDropLayer.symbolAtlas(starImage))
        let background = MTLClearColorMake(0.64, 0.36, 0.55, 1)
        let stars = ProfileGiftSparkles().packed(radius: 30, time: 0, grow: 0, beat: 0)
        let gold = try render([.body, .front], parameters: idle, device: device, background: background, stars: stars, symbol: symbol)
        let withoutSymbol = try render([.body, .front], parameters: idle, device: device, background: background, stars: stars)
        XCTAssertEqual(Array(gold[0 ..< 4]), [140, 92, 163, 255])
        XCTAssertGreaterThan(zip(gold, withoutSymbol).filter { abs(Int($0.0) - Int($0.1)) > 10 }.count, 40)

        if let proof = ProcessInfo.processInfo.environment["PEER_INFO_PROFILE_PROOF"] {
            let held = try render([.body, .front], parameters: pulled, device: device, background: background, stars: stars, symbol: symbol)
            for (name, bytes) in [("idle", gold), ("pulled", held)] {
                let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
                let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue).union(.byteOrder32Little)
                let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
                let image = try XCTUnwrap(CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: space,
                                                  bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
                PixelBuffer(image).write(to: URL(fileURLWithPath: proof).appendingPathComponent("native-ios-gift-\(name).png").path)
            }
        }
    }

    func testIOSAvatarRimLightsTheSideFacingTheGift() throws {
        _ = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let device = MetalEngine.shared.device
        let center = Float(side / 2)
        let parameters = ProfileGiftDropLayer.Parameters(geometry: SIMD4(center, center, 49, 1), motion: .zero,
                                                       pullSquash: .zero, tint: .zero, extra: .zero)
        let backdrop = MTLClearColorMake(0.20, 0.28, 0.38, 1)
        let leftLight: [Float] = [18, center, 25, 1, 0.4, 0.2, 0.75]
        let rightLight: [Float] = [158, center, 25, 1, 0.4, 0.2, 0.75]
        let left = try render([.rim], parameters: parameters, device: device, background: backdrop, stars: leftLight)
        let right = try render([.rim], parameters: parameters, device: device, background: backdrop, stars: rightLight)

        let leftPixel = ((side / 2) * side + 40) * 4
        let rightPixel = ((side / 2) * side + 135) * 4
        XCTAssertGreaterThan(Int(left[leftPixel + 2]), Int(right[leftPixel + 2]) + 80)
        XCTAssertGreaterThan(Int(right[rightPixel + 2]), Int(left[rightPixel + 2]) + 80)
        XCTAssertEqual(left[leftPixel + 3], 255)
        XCTAssertEqual(right[rightPixel + 3], 255)

        let rim = ProfileGiftDropLayer(pass: .rim)
        rim.updateRim(frame: CGRect(x: -7, y: -7, width: 134, height: 134), radius: 60, scale: 2, lights: leftLight)
        MetalEngine.shared.rootLayer.displayIfNeeded()
        XCTAssertNotNil(rim.contents)
        XCTAssertEqual(rim.compositingFilter as? String, "plusL")
        rim.clear()
        MetalEngine.shared.rootLayer.displayIfNeeded()
        XCTAssertNil(rim.contents)
    }

    func testMetalGiftLayerSubmitsItsSurfacesAndClearsThemWhenHidden() throws {
        _ = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let glass = try XCTUnwrap(ProfileGiftGlass(tint: .green))
        let host = SimpleLayer()
        host.bounds = CGRect(x: 0, y: 0, width: 64, height: 64)
        let sticker = SimpleLayer()
        glass.attach(to: host, sticker: sticker)
        XCTAssertTrue(host.sublayers?[1] === sticker)

        let orbit = ProfileOrbit(ids: ["gift"])
        let moment = try XCTUnwrap(orbit.step(dt: 1.0 / 60.0, now: 1, pulse: ProfileOrbitPulse()).first)
        glass.update(radius: 32, scale: 2, time: 1, moment: moment, stars: [], showsLens: true)
        MetalEngine.shared.rootLayer.displayIfNeeded()
        XCTAssertEqual(host.sublayers?.count, 4)
        let colorLayers = try XCTUnwrap(host.sublayers?.compactMap { $0 as? ProfileGiftDropLayer })
        XCTAssertEqual(colorLayers.count, 2)
        XCTAssertTrue(colorLayers.allSatisfy { $0.contents != nil })

        glass.release()
        MetalEngine.shared.rootLayer.displayIfNeeded()
        XCTAssertEqual(host.sublayers?.count, 3)
        XCTAssertTrue(colorLayers.allSatisfy { $0.contents == nil })
    }
}
