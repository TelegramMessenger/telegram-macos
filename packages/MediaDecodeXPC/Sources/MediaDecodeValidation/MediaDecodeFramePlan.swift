import Foundation
import TelegramRust

public struct MediaDecodeFramePlan {
    public enum Format: Int64 { case bgra, videoRangeNV12, other }

    public enum Conversion: Equatable {
        case bgra
        case transfer
        case orientedNV12(rotated: Bool, resample: Bool)
    }

    public let conversion: Conversion
    public let transferSize: CGSize

    public init?(width: Int, height: Int, output: CGSize, format: Format, a: Double, b: Double, c: Double, d: Double) {
        var input = (Int64(width), Int64(height), Double(output.width), Double(output.height), format.rawValue, a, b, c, d)
        var plan = (conversion: Int64(0), width: 0.0, height: 0.0)
        guard telegram_media_check(5, &input, 72, &plan, 24) == TELEGRAM_RUST_DONE else { return nil }
        transferSize = CGSize(width: plan.width, height: plan.height)
        switch plan.conversion {
        case 0: conversion = .bgra
        case 1: conversion = .transfer
        case 2 ... 5: conversion = .orientedNV12(rotated: plan.conversion >= 4, resample: plan.conversion & 1 != 0)
        default: return nil
        }
    }

    public static func fit(_ bounds: CGSize, within maximum: CGSize) -> (scale: CGFloat, size: CGSize)? {
        var input = (Double(bounds.width), Double(bounds.height), Double(maximum.width), Double(maximum.height))
        var fit = (scale: 0.0, width: 0.0, height: 0.0)
        guard telegram_media_check(4, &input, 32, &fit, 24) == TELEGRAM_RUST_DONE else { return nil }
        return (CGFloat(fit.scale), CGSize(width: fit.width, height: fit.height))
    }
}
