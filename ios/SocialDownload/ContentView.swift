import SwiftUI
import UIKit

struct ContentView: View {
    @State private var isDownloading = false
    @State private var isCheckingUpdate = false
    @State private var updateAvailable = false
    @State private var pulse = false

    @State private var statusMessage: String?
    @State private var statusIsError = false

    // Clipboard paste confirmation alert
    @State private var showPasteAlert = false
    @State private var detectedURL = ""

    // Manual input fallback when clipboard is empty
    @State private var showManualAlert = false
    @State private var manualURL = ""

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            RadialGradient(
                colors: [
                    (isDownloading ? Color.blue : Color.indigo).opacity(0.28),
                    Color.black.opacity(0.0)
                ],
                center: .center,
                startRadius: 20,
                endRadius: 260
            )
            .ignoresSafeArea()

            VStack {
                // Top bar: Title & Update icon
                HStack {
                    Color.clear.frame(width: 42, height: 42)

                    Spacer()

                    Text("SocialDownload")
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85))

                    Spacer()

                    Button {
                        Task { await handleUpdateTap() }
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(.white.opacity(0.85))
                                .rotationEffect(.degrees(isCheckingUpdate ? 360 : 0))
                                .animation(
                                    isCheckingUpdate
                                        ? .linear(duration: 0.9).repeatForever(autoreverses: false)
                                        : .default,
                                    value: isCheckingUpdate
                                )
                                .frame(width: 42, height: 42)
                                .background(.white.opacity(0.08), in: Circle())

                            if updateAvailable && !isCheckingUpdate {
                                Circle()
                                    .fill(Color.orange)
                                    .frame(width: 10, height: 10)
                                    .offset(x: -2, y: 2)
                            }
                        }
                    }
                    .disabled(isCheckingUpdate)
                    .accessibilityLabel("Güncelleme Kontrolü")
                }
                .padding(.horizontal, 22)
                .padding(.top, 12)

                Spacer()

                // Center BlackHole Circle Button
                Button {
                    handleCenterTap()
                } label: {
                    ZStack {
                        Circle()
                            .stroke(
                                LinearGradient(
                                    colors: [.blue.opacity(0.7), .purple.opacity(0.5), .blue.opacity(0.2)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: isDownloading ? 4 : 2.5
                            )
                            .frame(width: 224, height: 224)
                            .scaleEffect(pulse ? 1.07 : 0.96)
                            .opacity(pulse ? 0.9 : 0.45)

                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [Color(white: 0.08), .black],
                                    center: .center,
                                    startRadius: 10,
                                    endRadius: 105
                                )
                            )
                            .frame(width: 200, height: 200)
                            .overlay(
                                Circle()
                                    .stroke(.white.opacity(0.14), lineWidth: 1)
                            )
                            .shadow(color: .blue.opacity(isDownloading ? 0.55 : 0.25), radius: 28)

                        VStack(spacing: 10) {
                            if isDownloading {
                                ProgressView()
                                    .progressViewStyle(.circular)
                                    .tint(.white)
                                    .scaleEffect(1.3)
                                Text("İndiriliyor...")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.9))
                            } else {
                                Image(systemName: "arrow.down")
                                    .font(.system(size: 38, weight: .semibold))
                                    .foregroundStyle(.white)
                                Text("Yapıştır")
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.75))
                            }
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(isDownloading)

                Spacer()

                if let msg = statusMessage {
                    Text(msg)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(statusIsError ? Color.red.opacity(0.95) : Color.green.opacity(0.95))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(
                            (statusIsError ? Color.red : Color.green).opacity(0.14),
                            in: Capsule()
                        )
                        .padding(.horizontal, 24)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                } else {
                    Text("Linki kopyala ve daireye dokun")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.45))
                }

                Spacer().frame(height: 36)
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
        .alert("Bağlantıyı Yapıştır", isPresented: $showPasteAlert) {
            Button("Yapıştır ve İndir") {
                Task { await startDownload(url: detectedURL) }
            }
            Button("İptal", role: .cancel) {}
        } message: {
            Text(detectedURL)
        }
        .alert("Bağlantı Gir", isPresented: $showManualAlert) {
            TextField("https://...", text: $manualURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("İndir") {
                Task { await startDownload(url: manualURL) }
            }
            Button("İptal", role: .cancel) {}
        } message: {
            Text("Panoda geçerli bir bağlantı bulunamadı. Bağlantıyı buraya yapıştırabilirsiniz.")
        }
    }

    private func handleCenterTap() {
        statusMessage = nil
        if let clip = UIPasteboard.general.string,
           let url = DownloaderService.shared.extractFirstURL(from: clip) {
            detectedURL = url
            showPasteAlert = true
        } else {
            manualURL = ""
            showManualAlert = true
        }
    }

    private func startDownload(url: String) async {
        isDownloading = true
        statusMessage = nil
        defer { isDownloading = false }

        do {
            try await DownloaderService.shared.downloadAndSaveToPhotos(mediaURLString: url)
            withAnimation {
                statusIsError = false
                statusMessage = "Galeriye kaydedildi!"
            }
        } catch {
            withAnimation {
                statusIsError = true
                statusMessage = error.localizedDescription
            }
        }
    }

    private func handleUpdateTap() async {
        isCheckingUpdate = true
        defer { isCheckingUpdate = false }

        do {
            let res = try await DownloaderService.shared.checkForUpdates()
            updateAvailable = !res.isLatest
            withAnimation {
                statusIsError = false
                statusMessage = res.message
            }
        } catch {
            withAnimation {
                statusIsError = true
                statusMessage = "Güncelleme kontrol edilemedi."
            }
        }
    }
}
