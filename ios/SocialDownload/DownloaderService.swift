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

    private let mobileUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
    private let desktopUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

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
            return (true, "Güncel (v\(SharedConfig.appVersion))")
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            return (true, "Güncel (v\(SharedConfig.appVersion))")
        }
        let info = try JSONDecoder().decode(RemoteVersionInfo.self, from: data)
        if info.version == SharedConfig.appVersion {
            return (true, "Zaten güncel (v\(SharedConfig.appVersion))")
        } else {
            return (false, "Yeni sürüm mevcut: v\(info.version)")
        }
    }

    // MARK: - Platform Routing (100% On-Device)

    private func resolveDirectMediaURL(for url: URL) async throws -> URL {
        let resolved = await resolveRedirectsIfNeeded(url)
        let host = (resolved.host ?? url.host ?? "").lowercased()

        if host.contains("tiktok.com") {
            return try await extractTikTok(url: resolved)
        }
        if host.contains("twitter.com") || host.contains("x.com") || host.contains("t.co") {
            return try await extractTwitter(url: resolved)
        }
        if host.contains("reddit.com") || host.contains("redd.it") {
            return try await extractReddit(url: resolved)
        }
        if host.contains("instagram.com") {
            return try await extractInstagram(url: resolved)
        }
        if host.contains("youtube.com") || host.contains("youtu.be") {
            return try await extractYouTube(url: resolved)
        }

        return try await extractGenericHTML(url: resolved)
    }

    // MARK: - TikTok (Tested: tikwm.com/api/)

    private func extractTikTok(url: URL) async throws -> URL {
        guard let apiURL = URL(string: "https://www.tikwm.com/api/") else {
            throw DownloaderError.unsupportedOrFailed("TikTok API hatası.")
        }
        var req = URLRequest(url: apiURL)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue(mobileUA, forHTTPHeaderField: "User-Agent")

        let encoded = url.absoluteString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? url.absoluteString
        req.httpBody = "url=\(encoded)&hd=1".data(using: .utf8)

        let (data, _) = try await URLSession.shared.data(for: req)
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let payload = json["data"] as? [String: Any] {
            let candidate = (payload["hdplay"] as? String) ?? (payload["play"] as? String)
            if let candidate, !candidate.isEmpty, let mediaURL = URL(string: candidate) {
                return mediaURL
            }
        }
        throw DownloaderError.unsupportedOrFailed("TikTok videosu çözümlenemedi.")
    }

    // MARK: - X / Twitter (fxtwitter API)

    private func extractTwitter(url: URL) async throws -> URL {
        guard let tweetID = firstMatch(in: url.absoluteString, pattern: #"status/(\d+)"#) else {
            throw DownloaderError.unsupportedOrFailed("Tweet ID bulunamadı.")
        }
        guard let apiURL = URL(string: "https://api.fxtwitter.com/i/status/\(tweetID)") else {
            throw DownloaderError.unsupportedOrFailed("X/Twitter API hatası.")
        }
        var req = URLRequest(url: apiURL)
        req.timeoutInterval = 15
        req.setValue("SocialDownload/1.2", forHTTPHeaderField: "User-Agent")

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
        throw DownloaderError.unsupportedOrFailed("Bu X/Twitter gönderisinde medya bulunamadı.")
    }

    // MARK: - Reddit

    private func extractReddit(url: URL) async throws -> URL {
        var clean = url.absoluteString.components(separatedBy: "?").first ?? url.absoluteString
        if clean.hasSuffix("/") { clean.removeLast() }
        guard let jsonURL = URL(string: "\(clean).json") else {
            throw DownloaderError.unsupportedOrFailed("Reddit bağlantısı geçersiz.")
        }
        var req = URLRequest(url: jsonURL)
        req.timeoutInterval = 15
        req.setValue("SocialDownload/1.2", forHTTPHeaderField: "User-Agent")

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

    // MARK: - Instagram (Tested: GraphQL PolarisLoggedOutDesktopWWWPostRootContentQuery + Cookie)

    private func extractInstagram(url: URL) async throws -> URL {
        guard let code = firstMatch(in: url.absoluteString, pattern: #"instagram\.com/(?:p|reel|reels|tv)/([A-Za-z0-9_-]+)"#),
              let mediaID = shortcodeToPK(code) else {
            return try await extractGenericHTML(url: url)
        }

        // Step 1: Fetch Instagram home to obtain csrftoken cookie & LSD token
        guard let homeURL = URL(string: "https://www.instagram.com/") else {
            throw DownloaderError.unsupportedOrFailed("Instagram hatası.")
        }
        var homeReq = URLRequest(url: homeURL)
        homeReq.timeoutInterval = 15
        homeReq.setValue(mobileUA, forHTTPHeaderField: "User-Agent")
        let (homeData, _) = try await URLSession.shared.data(for: homeReq)
        let homeHTML = String(data: homeData, encoding: .utf8) ?? ""

        let lsd = firstMatch(in: homeHTML, pattern: #""LSD",\[\],\{"token":"([^"]+)""#) ?? "AVqbxe3J_YA"
        let csrf = HTTPCookieStorage.shared.cookies(for: homeURL)?.first(where: { $0.name == "csrftoken" })?.value ?? ""

        // Step 2: Query GraphQL
        guard let gqlURL = URL(string: "https://www.instagram.com/api/graphql") else {
            throw DownloaderError.unsupportedOrFailed("Instagram GraphQL hatası.")
        }

        let variables = "{\"media_id\":\"\(mediaID)\"}"
        let formPairs = [
            "lsd=\(urlEncode(lsd))",
            "fb_api_caller_class=RelayModern",
            "fb_api_req_friendly_name=PolarisLoggedOutDesktopWWWPostRootContentQuery",
            "server_timestamps=true",
            "variables=\(urlEncode(variables))",
            "doc_id=27130156389949648"
        ]

        var gqlReq = URLRequest(url: gqlURL)
        gqlReq.httpMethod = "POST"
        gqlReq.timeoutInterval = 15
        gqlReq.setValue(mobileUA, forHTTPHeaderField: "User-Agent")
        gqlReq.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        gqlReq.setValue("936619743392459", forHTTPHeaderField: "X-IG-App-ID")
        gqlReq.setValue("PolarisLoggedOutDesktopWWWPostRootContentQuery", forHTTPHeaderField: "X-FB-Friendly-Name")
        gqlReq.setValue(lsd, forHTTPHeaderField: "X-FB-LSD")
        gqlReq.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        gqlReq.setValue(url.absoluteString, forHTTPHeaderField: "Referer")
        if !csrf.isEmpty {
            gqlReq.setValue(csrf, forHTTPHeaderField: "X-CSRFToken")
        }
        gqlReq.httpBody = formPairs.joined(separator: "&").data(using: .utf8)

        let (gqlData, _) = try await URLSession.shared.data(for: gqlReq)
        if let json = try? JSONSerialization.jsonObject(with: gqlData) as? [String: Any],
           let found = findInstagramMediaURL(in: json),
           let mediaURL = URL(string: found) {
            return mediaURL
        }

        throw DownloaderError.unsupportedOrFailed("Instagram gönderisi çözümlenemedi (özel hesap veya geçici kısıt).")
    }

    private func findInstagramMediaURL(in obj: Any) -> String? {
        if let dict = obj as? [String: Any] {
            if let videoVersions = dict["video_versions"] as? [[String: Any]],
               let first = videoVersions.first,
               let urlStr = first["url"] as? String {
                return urlStr
            }
            if let videoURL = dict["video_url"] as? String, !videoURL.isEmpty {
                return videoURL
            }
            if let imageVersions = dict["image_versions2"] as? [String: Any],
               let candidates = imageVersions["candidates"] as? [[String: Any]],
               let first = candidates.first,
               let urlStr = first["url"] as? String {
                return urlStr
            }
            for val in dict.values {
                if let found = findInstagramMediaURL(in: val) {
                    return found
                }
            }
        } else if let arr = obj as? [Any] {
            for item in arr {
                if let found = findInstagramMediaURL(in: item) {
                    return found
                }
            }
        }
        return nil
    }

    private func shortcodeToPK(_ shortcode: String) -> String? {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        var pk: UInt64 = 0
        for ch in shortcode {
            guard let idx = alphabet.firstIndex(of: ch) else { return nil }
            pk = pk &* 64 &+ UInt64(idx)
        }
        return String(pk)
    }

    // MARK: - YouTube (Tested: ANDROID Innertube API)

    private func extractYouTube(url: URL) async throws -> URL {
        guard let videoID = firstMatch(in: url.absoluteString, pattern: #"(?:v=|youtu\.be/|shorts/|embed/)([A-Za-z0-9_-]{11})"#),
              let playerURL = URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false") else {
            throw DownloaderError.unsupportedOrFailed("YouTube video ID okunamadı.")
        }

        let androidUA = "com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip"
        let payload: [String: Any] = [
            "videoId": videoID,
            "context": [
                "client": [
                    "clientName": "ANDROID",
                    "clientVersion": "20.10.38",
                    "androidSdkVersion": 30,
                    "userAgent": androidUA,
                    "hl": "en",
                    "gl": "US"
                ]
            ]
        ]

        var req = URLRequest(url: playerURL)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(androidUA, forHTTPHeaderField: "User-Agent")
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
        throw DownloaderError.unsupportedOrFailed("YouTube videosu çözümlenemedi.")
    }

    // MARK: - Generic HTML Fallback

    private func extractGenericHTML(url: URL) async throws -> URL {
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue(desktopUA, forHTTPHeaderField: "User-Agent")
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
        req.setValue(mobileUA, forHTTPHeaderField: "User-Agent")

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

    private func resolveRedirectsIfNeeded(_ url: URL) async -> URL {
        let host = (url.host ?? "").lowercased()
        let isShort = host.contains("t.co") || host.contains("youtu.be") || url.path.contains("/share/")
        guard isShort else { return url }

        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 8
        req.setValue(mobileUA, forHTTPHeaderField: "User-Agent")
        if let (_, resp) = try? await URLSession.shared.data(for: req),
           let final = resp.url {
            return final
        }
        return url
    }

    private func urlEncode(_ str: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=?/:{}[]\",")
        return str.addingPercentEncoding(withAllowedCharacters: allowed) ?? str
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
