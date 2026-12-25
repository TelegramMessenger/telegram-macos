import DocumentPortableServer
import DocumentXPC
import IsolatedProcess

ProcessIsolatedHelper.run(.document, prepare: PortableDocumentService.prepare, work: PortableDocumentService.answer)
