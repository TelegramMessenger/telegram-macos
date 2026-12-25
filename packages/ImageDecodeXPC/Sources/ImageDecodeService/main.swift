import DocumentIcons
import ImageDecodeTransport
import IsolatedProcess

ProcessIsolatedHelper.run(.imageDecode, prepare: PortableFonts.prepare, work: PortableImageDecodeService.answer)
