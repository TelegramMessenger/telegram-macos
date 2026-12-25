import DocumentPortableServer
import DocumentXPC
import IsolatedProcess

private func serve() -> Never {
    #if os(Linux)
    let recognition = LinuxRecognitionService()
    ProcessIsolatedHelper.run(.documentRecognition, prepare: {
        PortableDocumentService.prepare()
        recognition.prepare()
    }) { request, isCancelled in
        PortableDocumentService.answer(request, isCancelled: isCancelled, readText: recognition.read)
    }
    #else
    let recognition = WindowsRecognitionService()
    ProcessIsolatedHelper.run(.documentRecognition, prepare: PortableDocumentService.prepare) { request, isCancelled in
        PortableDocumentService.answer(request, isCancelled: isCancelled, readText: recognition.read)
    }
    #endif
}

serve()
