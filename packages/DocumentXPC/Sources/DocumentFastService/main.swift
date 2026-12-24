import DocumentPortableServer
import DocumentXPC
import IsolatedProcess

ProcessIsolatedHelper.run(.documentFast, work: PortableDocumentService.answer)
