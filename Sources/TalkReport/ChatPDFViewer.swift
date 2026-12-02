import AppKit
import PDFKit
import SwiftUI

struct ChatPDFViewer: NSViewRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.delegate = context.coordinator
        view.autoScales = true
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        if view.document?.documentURL != url {
            view.document = PDFDocument(url: url)
        }
    }
    final class Coordinator: NSObject, PDFViewDelegate {
        func pdfViewWillClick(onLink view: PDFView, with url: URL) {
            Task { @MainActor [weak view] in
                if let view { Coordinator.open(url, from: view) }
            }
        }

        @MainActor
        private static func open(_ url: URL, from view: PDFView) {
            if url.scheme != nil {
                _ = NSWorkspace.shared.open(url)
                return
            }
            if let pdf = view.document?.documentURL,
               let file = ChatExport.resolveAttachmentLink(url, beside: pdf),
               NSWorkspace.shared.open(file) {
                return
            }
            guard let window = view.window else { return }
            let alert = NSAlert()
            alert.messageText = "첨부 파일을 열 수 없어요."
            alert.informativeText = "PDF 옆의 ‘파일’ 폴더에 첨부 파일이 있는지 확인해 주세요."
            alert.addButton(withTitle: "확인")
            alert.beginSheetModal(for: window)
        }
    }
}
