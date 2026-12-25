import DocumentPortableServer
import DocumentXPC
import IsolatedProcess

ProcessIsolatedHelper.run(.documentRecognition, prepare: PortableDocumentService.prepare, work: PortableDocumentService.answer)
