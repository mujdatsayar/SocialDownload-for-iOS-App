import Foundation

struct RemoteVersionInfo: Decodable {
    let version: String
    let notes: String?
}

enum DownloaderError: LocalizedError {
    case invalidMediaURL
    case unsupportedOrFailed(String)
    case downloadFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidMediaURL:
            return "Geçerli bir bağlantı bulunamadı."
        case .unsupportedOrFailed(let msg):
            return msg
        case .downloadFailed(let msg):
            return msg
        }
    }
}

final class DownloaderService {
    static let shared = DownloaderService()
    private init() {}

    private let browserUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"

    func downloadAndSaveToPhotos(mediaURLString: String) async throws {
        guard let cleanURL = extractFirstURL(from: mediaURLString),
              let url = URL(string: cleanURL) else {
            throw DownloaderError.invalidMediaURL
        }

        let directMediaURL = try await resolveDirectMediaURL(for: url)
        try await downloadFileAndSave(from: directMediaURL)
    }

    func checkForUpdates() async throws -> (isLatest: Bool, message: String) {
        guard let url = URL(string: SharedConfig.remoteVersionURL) else {
            return (true, "Güncel (\(SharedConfig.appVersion))")
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            return (true, "Güncel (\(SharedConfig.appVersion))")
        }
        let info = try JSONDecoder().decode(RemoteVersionInfo.self, from: data)
        if info.version == SharedConfig.appVersion {
            return (true, "Zaten güncel (v\(SharedConfig.appVersion))")
        } else {
            return (false, "Yeni sürüm mevcut: v\(info.version)")
        }
    }

    // MARK: - Platform Extractors (100% On-Device)

    private func resolveDirectMediaURL(for url: URL) async throws -> URL {
        let host = (url.host ?? "").lowercased()

        if host.contains("tiktok.com") {
            return try await extractTikTok(url: url)
        }
        if host.contains("twitter.com") || host.contains("x.com") || host.contains("t.co") {
            return try await extractTwitter(url: url)
        }
        if host.contains("reddit.com") || host.contains("redd.it") {
            return try await extractReddit(url: url)
        }
        if host.contains("instagram.com") {
            return try await extractInstagram(url: url)
        }
        if host.contains("youtube.com") || host.contains("youtu.be") {
            return try await extractYouTube(url: url)
        }

        return try await extractGenericHTML(url: url)
    }

    private func extractTikTok(url: URL) async throws -> URL {
        guard let apiURL = URL(string: "https://www.tikwm.com/api/") else {
            throw DownloaderError.unsupportedOrFailed("TikTok API hatası.")
        }
        var req = URLRequest(url: apiURL)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue(browserUA, forHTTPHeaderField: "User-Agent")

        let encoded = url.absoluteString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? url.absoluteString
        req.httpBody = "url=\(encoded)&hd=1".data(using: .utf8)

        let (data, _) = try await URLSession.shared.data(for: req)
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let payload = json["data"] as? [String: Any] {
            let candidate = (payload["hdplay"] as? String) ?? (payload["play"] as? String)
            if let candidate, let mediaURL = URL(string: candidate) {
                return mediaURL
            }
        }
        throw DownloaderError.unsupportedOrFailed("TikTok videosu çözümlenemedi.")
    }

    private func extractTwitter(url: URL) async throws -> URL {
        // Resolve t.co redirects if needed
        let resolvedURL = try await resolveFinalURL(url)
        guard let tweetID = firstMatch(in: resolvedURL.absoluteString, pattern: #"status/(\d+)"#) else {
            throw DownloaderError.unsupportedOrFailed("Tweet ID bulunamadı.")
        }
        guard let apiURL = URL(string: "https://api.fxtwitter.com/i/status/\(tweetID)") else {
            throw DownloaderError.unsupportedOrFailed("X/Twitter API hatası.")
        }
        var req = URLRequest(url: apiURL)
        req.timeoutInterval = 15
        req.setValue("SocialDownload/1.1", forHTTPHeaderField: "User-Agent")

        let (data, _) = try await URLSession.shared.data(for: req)
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let tweet = json["tweet"] as? [String: Any],
           let media = tweet["media"] as? [String: Any] {
            if let videos = media["videos"] as? [[String: Any]],
               let first = videos.first,
               let urlStr = first["url"] as? String,
               let mediaURL = URL(string: urlStr) {
                return mediaURL
            }
            if let photos = media["photos"] as? [[String: Any]],
               let first = photos.first,
               let urlStr = first["url"] as? String,
               let mediaURL = URL(string: urlStr) {
                return mediaURL
            }
        }
        throw DownloaderError.unsupportedOrFailed("Bu X/Twitter gönderisinde indirilebilir medya bulunamadı.")
    }

    private func extractReddit(url: URL) async throws -> URL {
        let resolvedURL = try await resolveFinalURL(url)
        var clean = resolvedURL.absoluteString.components(separatedBy: "?").first ?? resolvedURL.absoluteString
        if clean.hasSuffix("/") { clean.removeLast() }
        guard let jsonURL = URL(string: "\(clean).json") else {
            throw DownloaderError.unsupportedOrFailed("Reddit bağlantısı geçersiz.")
        }
        var req = URLRequest(url: jsonURL)
        req.timeoutInterval = 15
        req.setValue("SocialDownload/1.1", forHTTPHeaderField: "User-Agent")

        let (data, _) = try await URLSession.shared.data(for: req)
        let rawText = String(data: data, encoding: .utf8) ?? ""
        if let fallback = firstMatch(in: rawText, pattern: #""fallback_url"\s*:\s*"([^"]+)""#) {
            let unescaped = fallback.replacingOccurrences(of: "\\/", with: "/").replacingOccurrences(of: "&amp;", with: "&")
            if let mediaURL = URL(string: unescaped) {
                return mediaURL
            }
        }
        throw DownloaderError.unsupportedOrFailed("Reddit videosu bulunamadı.")
    }

    private func extractInstagram(url: URL) async throws -> URL {
        if let code = firstMatch(in: url.absoluteString, pattern: #"instagram\.com/(?:p|reel|reels|tv)/([A-Za-z0-9_-]+)"#),
           let embedURL = URL(string: "https://www.instagram.com/p/\(code)/embed/captioned/") {
            var req = URLRequest(url: embedURL)
            req.timeoutInterval = 15
            req.setValue(browserUA, forHTTPHeaderField: "User-Agent")
            let (data, _) = try await URLSession.shared.data(for: req)
            let html = String(data: data, encoding: .utf8) ?? ""

            if let videoStr = firstMatch(in: html, pattern: #""video_url"\s*:\s*"([^"]+)""#) {
                let clean = videoStr
                    .replacingOccurrences(of: "\\/", with: "/")
                    .replacingOccurrences(of: "\\u0026", with: "&")
                if let mediaURL = URL(string: clean) {
                    return mediaURL
                }
            }
            if let imgStr = firstMatch(in: html, pattern: #""display_url"\s*:\s*"([^"]+)""#) {
                let clean = imgStr
                    .replacingOccurrences(of: "\\/", with: "/")
                    .replacingOccurrences(of: "\\u0026", with: "&")
                if let mediaURL = URL(string: clean) {
                    return mediaURL
                }
            }
        }
        return try await extractGenericHTML(url: url)
    }

    private func extractYouTube(url: URL) async throws -> URL {
        guard let videoID = firstMatch(in: url.absoluteString, pattern: #"(?:v=|youtu\.be/|shorts/)([A-Za-z0-9_-]{11})"#),
              let playerURL = URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false") else {
            throw DownloaderError.unsupportedOrFailed("YouTube video ID okunamadı.")
        }

        let payload: [String: Any] = [
            "videoId": videoID,
            "context": [
                "client": [
                    "clientName": "TVHTML5_SIMPLY_EMBEDDED_PLAYER",
                    "clientVersion": "2.0"
                ],
                "thirdParty": [
                    "embedUrl": "https://www.youtube.com/"
                ]
            ]
        ]

        var req = URLRequest(url: playerURL)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(browserUA, forHTTPHeaderField: "User-Agent")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, _) = try await URLSession.shared.data(for: req)
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let streaming = json["streamingData"] as? [String: Any],
           let formats = streaming["formats"] as? [[String: Any]] {
            let best = formats.last { ($0["url"] as? String) != nil }
            if let urlStr = best?["url"] as? String, let mediaURL = URL(string: urlStr) {
                return mediaURL
            }
        }
        throw DownloaderError.unsupportedOrFailed("YouTube bu video için doğrudan akışa izin vermedi.")
    }

    private func extractGenericHTML(url: URL) async throws -> URL {
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue(browserUA, forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: req)
        let html = String(data: data, encoding: .utf8) ?? ""

        let patterns = [
            #"<meta[^>]+property=["']og:video(?::url|:secure_url)?["'][^>]+content=["']([^"']+)["']"#,
            #"<video[^>]+src=["']([^"']+)["']"#,
            #"(https://[^\s"'<>\\]+\.mp4(?:\?[^\s"'<>\\]*)?)"#
        ]

        for p in patterns {
            if let match = firstMatch(in: html, pattern: p) {
                let clean = match.replacingOccurrences(of: "&amp;", with: "&")
                if let mediaURL = URL(string: clean) {
                    return mediaURL
                }
            }
        }
        throw DownloaderError.unsupportedOrFailed("Bu sayfadan video bağlantısı çıkarılamadı.")
    }

    // MARK: - Helpers

    private func downloadFileAndSave(from remoteURL: URL) async throws {
        var req = URLRequest(url: remoteURL)
        req.timeoutInterval = 120
        req.setValue(browserUA, forHTTPHeaderField: "User-Agent")

        let (tempURL, response) = try await URLSession.shared.download(for: req)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw DownloaderError.downloadFailed("Medya indirilemedi (HTTP \(http.statusCode)).")
        }

        let mime = (response as? HTTPURLResponse)?.mimeType?.lowercased() ?? ""
        let pathExt = remoteURL.pathExtension.lowercased()
        let ext: String
        if ["mp4", "mov", "jpg", "jpeg", "png", "webp"].contains(pathExt) {
            ext = pathExt
        } else if mime.contains("image/png") {
            ext = "png"
        } else if mime.contains("image/") {
            ext = "jpg"
        } else {
            ext = "mp4"
        }

        let finalURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(ext)

        try FileManager.default.moveItem(at: tempURL, to: finalURL)
        defer { try? FileManager.default.removeItem(at: finalURL) }

        try await PhotoLibrarySaver.saveMedia(at: finalURL)
    }

    private func resolveFinalURL(_ url: URL) async throws -> URL {
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 10
        req.setValue(browserUA, forHTTPHeaderField: "User-Agent")
        let (_, resp) = try await URLSession.shared.data(for: req)
        return resp.url ?? url
    }

    func extractFirstURL(from text: String) -> String? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(text.startIndex..., in: text)
        let match = detector?.firstMatch(in: text, options: [], range: range)
        return match?.url?.absoluteString
    }

    private func firstMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges > 1,
              let captureRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[captureRange])
    }
}
