import Foundation

struct EngineStatusResponse: Decodable {
    let current_version: String
    let latest_version: String?
    let update_available: Bool
    let message: String
}

struct EngineUpdateResponse: Decodable {
    let updated: Bool
    let current_version: String
    let message: String
}

enum DownloaderError: LocalizedError {
    case invalidServerURL
    case invalidMediaURL
    case serverError(String)

    var errorDescription: String? {
        switch self {
        case .invalidServerURL:
            return "Sunucu adresi geçersiz. Ayarlardan kontrol edin."
        case .invalidMediaURL:
            return "Geçerli bir sosyal medya bağlantısı bulunamadı."
        case .serverError(let msg):
            return msg
        }
    }
}

final class DownloaderService {
    static let shared = DownloaderService()
    private init() {}

    func downloadAndSaveToPhotos(mediaURLString: String) async throws {
        guard let cleanMediaURL = extractFirstURL(from: mediaURLString) else {
            throw DownloaderError.invalidMediaURL
        }

        let base = SharedConfig.serverBaseURL
        // Fast 4-second reachability check so UI never spins for 180s when server/firewall is unreachable
        guard let healthURL = URL(string: "\(base)/api/health") else {
            throw DownloaderError.invalidServerURL
        }
        var healthReq = URLRequest(url: healthURL)
        healthReq.timeoutInterval = 4
        do {
            let (_, healthResp) = try await URLSession.shared.data(for: healthReq)
            guard let http = healthResp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw DownloaderError.serverError("Sunucu yanıt vermiyor (\(base)).")
            }
        } catch let err as DownloaderError {
            throw err
        } catch {
            throw DownloaderError.serverError("Sunucuya ulaşılamadı (\(base)). PC'de sunucunun açık ve aynı Wi-Fi'da olduğundan emin olun.")
        }

        guard var components = URLComponents(string: "\(base)/api/download") else {
            throw DownloaderError.invalidServerURL
        }
        components.queryItems = [
            URLQueryItem(name: "url", value: cleanMediaURL),
            URLQueryItem(name: "preset", value: "best_mp4")
        ]
        guard let requestURL = components.url else {
            throw DownloaderError.invalidServerURL
        }

        var request = URLRequest(url: requestURL)
        request.timeoutInterval = 180

        let (tempURL, response) = try await URLSession.shared.download(for: request)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            if let data = try? Data(contentsOf: tempURL),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let detail = json["detail"] as? String {
                throw DownloaderError.serverError(detail)
            }
            throw DownloaderError.serverError("Sunucu hatası (HTTP \(http.statusCode))")
        }

        let suggestedExt = (response.suggestedFilename as NSString?)?.pathExtension
        let ext = (suggestedExt?.isEmpty == false) ? suggestedExt! : "mp4"
        let finalURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(ext)

        try FileManager.default.moveItem(at: tempURL, to: finalURL)
        defer { try? FileManager.default.removeItem(at: finalURL) }

        try await PhotoLibrarySaver.saveMedia(at: finalURL)
    }

    func checkEngineStatus() async throws -> EngineStatusResponse {
        guard let url = URL(string: "\(SharedConfig.serverBaseURL)/api/engine/status") else {
            throw DownloaderError.invalidServerURL
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw DownloaderError.serverError("Sunucuya bağlanılamadı.")
        }
        return try JSONDecoder().decode(EngineStatusResponse.self, from: data)
    }

    func updateEngine() async throws -> EngineUpdateResponse {
        guard let url = URL(string: "\(SharedConfig.serverBaseURL)/api/engine/update") else {
            throw DownloaderError.invalidServerURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw DownloaderError.serverError("Güncelleme başarısız oldu.")
        }
        return try JSONDecoder().decode(EngineUpdateResponse.self, from: data)
    }

    func extractFirstURL(from text: String) -> String? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(text.startIndex..., in: text)
        let match = detector?.firstMatch(in: text, options: [], range: range)
        return match?.url?.absoluteString
    }
}
