import Foundation
import ModelIO

enum ModelPreviewImportInterop {
    static func rowExtent(offset: Int, stride: Int, count: Int, rowBytes: Int, length: Int) -> Int? {
        guard offset >= 0, offset <= length, count > 0, rowBytes > 0,
              stride >= rowBytes, rowBytes <= length - offset,
              count - 1 <= (length - offset - rowBytes) / stride else { return nil }
        return (count - 1) * stride + rowBytes
    }

    static func attribute(_ attribute: MDLVertexAttributeData, named name: String, in mesh: MDLMesh, rowBytes: Int) -> Data? {
        guard let descriptor = mesh.vertexDescriptor.attributeNamed(name),
              mesh.vertexBuffers.indices.contains(descriptor.bufferIndex) else { return nil }
        let map = attribute.map
        let start = attribute.dataStart
        let (offset, underflow) = UInt(bitPattern: start).subtractingReportingOverflow(UInt(bitPattern: map.bytes))
        guard !underflow, let byteOffset = Int(exactly: offset),
              let length = rowExtent(offset: byteOffset, stride: attribute.stride, count: mesh.vertexCount,
                                     rowBytes: rowBytes, length: min(attribute.bufferSize, mesh.vertexBuffers[descriptor.bufferIndex].length)) else {
            return nil
        }
        return mappedBytes(start: start, length: length, retaining: map)
    }

    static func buffer(_ buffer: any MDLMeshBuffer, length: Int) -> Data? {
        guard length >= 0, length <= buffer.length else { return nil }
        guard length > 0 else { return Data() }
        let map = buffer.map()
        return mappedBytes(start: map.bytes, length: length, retaining: map)
    }

    private static func mappedBytes(start: UnsafeMutableRawPointer, length: Int, retaining map: MDLMeshBufferMap) -> Data {
        Data(bytesNoCopy: start, count: length, deallocator: .custom { _, _ in withExtendedLifetime(map) {} })
    }
}
