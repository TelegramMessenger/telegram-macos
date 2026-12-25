import DocumentPortableServer
import DocumentXPC
import IsolatedProcess

ProcessIsolatedHelper.run(.documentFast, prepare: PortableDocumentService.prepare, work: PortableDocumentService.answer)
