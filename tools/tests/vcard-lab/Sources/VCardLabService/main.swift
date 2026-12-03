import DocumentServer
import Foundation
import Darwin

#if VCARD_LAB
DocumentContactLab.parserEntered = { data in
    if data.range(of: DocumentContactLab.crashMarker) != nil { raise(SIGABRT) }
}
DocumentContactLab.recognitionEntered = { usleep(750_000) }
DocumentContactLab.pdfEntered = { usleep(750_000) }
#endif

DocumentService.run()
