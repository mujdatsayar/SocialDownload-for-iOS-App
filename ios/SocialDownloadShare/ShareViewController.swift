import SwiftUI
import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        let host = UIHostingController(
            rootView: ShareProgressView(
                onExtractAndDownload: { [weak self] in
                    try await self?.processSharedInput()
                },
                onDismiss: { [weak self] in
                    self?.extensionContext?.completeRequest(returningItems: nil)
                }
            )
        )
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }

    private func processSharedInput() async throws {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else {
            throw DownloaderError.invalidMediaURL
        }

        for item in items {
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    if let url = try await loadURL(from: provider) {
                        try await DownloaderService.shared.downloadAndSaveToPhotos(mediaURLString: url.absoluteString)
                        return
                    }
                }
                if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    if let text = try await loadText(from: provider),
                       let url = DownloaderService.shared.extractFirstURL(from: text) {
                        try await DownloaderService.shared.downloadAndSaveToPhotos(mediaURLString: url)
                        return
                    }
                }
            }
        }
        throw DownloaderError.invalidMediaURL
    }

    private func loadURL(from provider: NSItemProvider) async throws -> URL? {
        try await withCheckedThrowingContinuation { cont in
            provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, error in
                if let error {
                    cont.resume(throwing: error)
                } else {
                    cont.resume(returning: item as? URL)
                }
            }
        }
    }

    private func loadText(from provider: NSItemProvider) async throws -> String? {
        try await withCheckedThrowingContinuation { cont in
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, error in
                if let error {
                    cont.resume(throwing: error)
                } else {
                    cont.resume(returning: item as? String)
                }
            }
        }
    }
}

private struct ShareProgressView: View {
    let onExtractAndDownload: () async throws -> Void
    let onDismiss: () -> Void

    @State private var statusText = "Galeriye indiriliyor..."
    @State private var isDone = false
    @State private var isError = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.65).ignoresSafeArea()

            VStack(spacing: 16) {
                if isDone {
                    Image(systemName: isError ? "xmark.circle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(isError ? .red : .green)
                } else {
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(1.3)
                }

                Text("SocialDownload")
                    .font(.headline)
                    .foregroundStyle(.white)

                Text(statusText)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.8))
                    .multilineTextAlignment(.center)

                if isError {
                    Button("Kapat") { onDismiss() }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(28)
            .frame(maxWidth: 280)
            .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(.white.opacity(0.12), lineWidth: 1)
            )
        }
        .task {
            do {
                try await onExtractAndDownload()
                isDone = true
                statusText = "Galeriye kaydedildi!"
                try? await Task.sleep(nanoseconds: 900_000_000)
                onDismiss()
            } catch {
                isDone = true
                isError = true
                statusText = error.localizedDescription
            }
        }
    }
}
