import DocumentIcons
import ImageDecodeTransport
import IsolatedProcess

ProcessIsolatedHelper.run(.imageDecode, prepare: PortableImageDecodeService.prepare, work: PortableImageDecodeService.answer)
