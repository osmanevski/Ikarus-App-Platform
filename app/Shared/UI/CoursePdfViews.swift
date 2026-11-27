import SwiftUI
import PDFKit

// MARK: - Ders sayfasındaki PDF listesi (v1.5)

/// Ders sayfasının altında: dersin telefon PDF'leri. Dokununca görüntüleyici açılır.
struct CoursePdfList: View {
    var pdfs: [CoursePdf]

    var body: some View {
        PageSection("PDF'ler") {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(pdfs.enumerated()), id: \.element.id) { i, pdf in
                    if i > 0 { RowDivider(inset: Theme.cardPad + Theme.iconSize + Theme.Space.m) }
                    NavigationLink(value: NotesRoute.pdf(pdf)) { CoursePdfRow(pdf: pdf) }
                        .buttonStyle(.plain)
                }
            }
            .card()
        }
    }
}

struct CoursePdfRow: View {
    var pdf: CoursePdf
    var body: some View {
        HStack(spacing: Theme.Space.m) {
            PageIcon(emoji: nil, symbol: "doc.richtext")
            VStack(alignment: .leading, spacing: 2) {
                Text(pdf.title).font(Theme.noteTitle).foregroundStyle(Theme.ink).lineLimit(2)
                Text(meta).metaText().lineLimit(1)
            }
            Spacer(minLength: Theme.Space.s)
            Image(systemName: "chevron.right").font(Theme.f(.footnote).weight(.semibold)).foregroundStyle(Theme.inkFaint)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, Theme.cardPad)
        .padding(.vertical, Theme.Space.s + 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("PDF'i aç")
    }

    var meta: String {
        var parts = [pdf.sizeText]
        if let d = pdf.modified { parts.append(d.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "tr_TR")))) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Görüntüleyici

/// İndirir (önbellekte varsa oradan), sonra PDFKit ile açar: yakınlaştırma, kaydırma, paylaşma.
struct CoursePdfScreen: View {
    @Environment(AppModel.self) private var model
    var pdf: CoursePdf
    @State private var url: URL?
    @State private var error: String?
    @State private var page = 1
    @State private var pageCount = 0

    var body: some View {
        Group {
            if let url {
                PDFKitView(url: url, page: $page, pageCount: $pageCount)
                    .ignoresSafeArea(edges: .bottom)
                    .overlay(alignment: .bottom) {
                        if pageCount > 1 {
                            Text("\(page) / \(pageCount)")
                                .font(Theme.meta).foregroundStyle(Theme.inkSecondary)
                                .padding(.horizontal, Theme.Space.m).padding(.vertical, Theme.Space.xs)
                                .cardSurface(Capsule())
                                .padding(.bottom, Theme.Space.l)
                                .accessibilityLabel("Sayfa \(page) / \(pageCount)")
                        }
                    }
            } else if let error {
                ScrollView {
                    NoticeView(title: "PDF açılamadı", message: error, isError: true,
                               actionTitle: "Yeniden dene") { Task { await load() } }
                        .padding(.horizontal, Theme.edge)
                }
            } else {
                VStack(spacing: Theme.Space.m) {
                    ProgressView()
                    Text("İndiriliyor · \(pdf.sizeText)").font(Theme.meta).foregroundStyle(Theme.free)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .screenBackground()
        .navigationTitle(pdf.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)      // okurken tüm ekran sayfanın
        #endif
        .toolbar {
            if let url {
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: url) { Label("Paylaş", systemImage: "square.and.arrow.up") }
                }
            }
        }
        .task { if url == nil { await load() } }
    }

    func load() async {
        error = nil
        guard let api = model.api else { error = APIError.notConfigured.localizedDescription; return }
        do { url = try await CoursePdfCache().file(for: pdf, api: api) }
        catch { self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }
}

/// PDFKit'in `PDFView`'ı: sürekli dikey kaydırma, sığdırarak başlar, iki parmakla yakınlaşır.
struct PDFKitView {
    var url: URL
    @Binding var page: Int
    @Binding var pageCount: Int

    func makeCoordinator() -> Coordinator { Coordinator(page: $page, pageCount: $pageCount) }

    func make(_ c: Coordinator) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.displayDirection = .vertical
        v.displaysPageBreaks = true
        v.backgroundColor = .clear
        c.observe(v)
        load(v, c)
        return v
    }

    func update(_ v: PDFView, _ c: Coordinator) {
        if c.url != url { load(v, c) }
    }

    private func load(_ v: PDFView, _ c: Coordinator) {
        c.url = url
        v.document = PDFDocument(url: url)
        v.maxScaleFactor = 8
        c.sync(v)
    }

    final class Coordinator: NSObject {
        var page: Binding<Int>
        var pageCount: Binding<Int>
        var url: URL?
        init(page: Binding<Int>, pageCount: Binding<Int>) { self.page = page; self.pageCount = pageCount }

        func observe(_ v: PDFView) {
            NotificationCenter.default.addObserver(self, selector: #selector(pageChanged(_:)),
                                                   name: .PDFViewPageChanged, object: v)
        }

        @objc func pageChanged(_ n: Notification) {
            guard let v = n.object as? PDFView else { return }
            sync(v)
        }

        func sync(_ v: PDFView) {
            guard let doc = v.document else { return }
            let p = v.currentPage.map { doc.index(for: $0) + 1 } ?? 1
            let count = doc.pageCount
            DispatchQueue.main.async {
                if self.page.wrappedValue != p { self.page.wrappedValue = p }
                if self.pageCount.wrappedValue != count { self.pageCount.wrappedValue = count }
            }
        }
    }
}

#if os(iOS)
extension PDFKitView: UIViewRepresentable {
    func makeUIView(context: Context) -> PDFView { make(context.coordinator) }
    func updateUIView(_ v: PDFView, context: Context) { update(v, context.coordinator) }
}
#else
extension PDFKitView: NSViewRepresentable {
    func makeNSView(context: Context) -> PDFView { make(context.coordinator) }
    func updateNSView(_ v: PDFView, context: Context) { update(v, context.coordinator) }
}
#endif
