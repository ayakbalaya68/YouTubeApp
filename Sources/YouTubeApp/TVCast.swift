import Foundation

/// A TV paired through YouTube's "Link with TV code" (works with YouTube TV / TizenTube).
struct TVScreen: Codable {
    var screenId: String
    var name: String
    var loungeToken: String
}

enum TVCastError: LocalizedError {
    case notPaired, badCode, http(Int, String), noSession

    var errorDescription: String? {
        switch self {
        case .notPaired: return "Henüz bir TV'ye bağlı değil."
        case .badCode: return "TV kodu geçersiz veya süresi dolmuş."
        case .http(let code, let body): return "TV isteği başarısız (HTTP \(code)). \(body.prefix(200))"
        case .noSession: return "TV ile oturum açılamadı."
        }
    }
}

/// Minimal client for the YouTube Lounge (MDX) API used by "Link with TV code".
final class LoungeClient {
    static let shared = LoungeClient()

    private let base = "https://www.youtube.com/api/lounge"
    private let defaults = UserDefaults.standard
    private let deviceName = "Mac YouTube"
    private var sid: String?
    private var gsession: String?
    private var rid = 1
    private var ofs = 0

    private lazy var deviceId: String = {
        if let id = defaults.string(forKey: "tv.deviceId") { return id }
        let id = UUID().uuidString
        defaults.set(id, forKey: "tv.deviceId")
        return id
    }()

    var screen: TVScreen? {
        get {
            defaults.data(forKey: "tv.screen").flatMap { try? JSONDecoder().decode(TVScreen.self, from: $0) }
        }
        set {
            defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "tv.screen")
            sid = nil
            gsession = nil
        }
    }

    // MARK: Pairing

    func pair(code rawCode: String) async throws -> TVScreen {
        let code = rawCode.filter(\.isNumber)
        guard code.count >= 8 else { throw TVCastError.badCode }
        let (data, status) = try await post("\(base)/pairing/get_screen", form: ["pairing_code": code])
        guard status == 200,
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let s = json["screen"] as? [String: Any],
            let screenId = s["screenId"] as? String,
            let token = s["loungeToken"] as? String
        else { throw TVCastError.badCode }
        let paired = TVScreen(screenId: screenId, name: (s["name"] as? String) ?? "TV", loungeToken: token)
        screen = paired
        try await connect()
        return paired
    }

    private func refreshToken() async throws {
        guard var s = screen else { throw TVCastError.notPaired }
        let (data, status) = try await post(
            "\(base)/pairing/get_lounge_token_batch", form: ["screen_ids": s.screenId])
        guard status == 200,
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let screens = json["screens"] as? [[String: Any]],
            let token = screens.first?["loungeToken"] as? String
        else { throw TVCastError.http(status, String(decoding: data, as: UTF8.self)) }
        s.loungeToken = token
        screen = s
    }

    // MARK: Session

    private func connect() async throws {
        guard let s = screen else { throw TVCastError.notPaired }
        rid = 1
        ofs = 0
        let url = "\(base)/bc/bind?RID=\(nextRid())&VER=8&CVER=1&auth_failure_option=send_error"
        let (data, status) = try await post(
            url,
            form: [
                "app": "web",
                "mdx-version": "3",
                "name": deviceName,
                "id": deviceId,
                "device": "REMOTE_CONTROL",
                "capabilities": "que,dsdtr,atp",
                "method": "setPlaylist",
                "magnaKey": "cloudPairedDevice",
                "ui": "false",
                "theme": "cl",
                "loungeIdToken": s.loungeToken,
            ])
        let body = String(decoding: data, as: UTF8.self)
        guard status == 200 else { throw TVCastError.http(status, body) }
        sid = firstMatch(#"\["c","([^"]+)""#, in: body)
        gsession = firstMatch(#"\["S","([^"]+)"\]"#, in: body)
        guard sid != nil, gsession != nil else { throw TVCastError.noSession }
    }

    /// Sends a lounge command, reconnecting / refreshing the token once if needed.
    func send(_ command: String, _ params: [String: String] = [:]) async throws {
        guard screen != nil else { throw TVCastError.notPaired }
        do {
            try await sendOnce(command, params)
        } catch TVCastError.http(let code, _) where [400, 401, 403, 404, 410].contains(code) {
            try? await refreshToken()
            try await connect()
            try await sendOnce(command, params)
        }
    }

    private func sendOnce(_ command: String, _ params: [String: String]) async throws {
        if sid == nil { try await connect() }
        guard let s = screen, let sid, let gsession else { throw TVCastError.noSession }
        var q = URLComponents(string: "\(base)/bc/bind")!
        q.queryItems = [
            .init(name: "SID", value: sid), .init(name: "gsessionid", value: gsession),
            .init(name: "RID", value: String(nextRid())), .init(name: "VER", value: "8"),
            .init(name: "CVER", value: "1"), .init(name: "loungeIdToken", value: s.loungeToken),
            .init(name: "auth_failure_option", value: "send_error"),
        ]
        var form = ["count": "1", "ofs": String(ofs), "req0__sc": command]
        for (k, v) in params { form["req0_\(k)"] = v }
        let (data, status) = try await post(q.url!.absoluteString, form: form)
        guard status == 200 else { throw TVCastError.http(status, String(decoding: data, as: UTF8.self)) }
        ofs += 1
    }

    // MARK: Commands

    func play(videoId: String, at seconds: Double = 0, listId: String? = nil) async throws {
        var p = [
            "videoId": videoId, "videoIds": videoId, "currentIndex": "0",
            "currentTime": String(Int(seconds)),
        ]
        if let listId { p["listId"] = listId }
        try await send("setPlaylist", p)
    }

    // MARK: Helpers

    private func nextRid() -> Int {
        defer { rid += 1 }
        return rid
    }

    private func post(_ url: String, form: [String: String]) async throws -> (Data, Int) {
        var req = URLRequest(url: URL(string: url)!)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        req.httpBody = form.map {
            "\($0.key.addingPercentEncoding(withAllowedCharacters: allowed)!)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed)!)"
        }.joined(separator: "&").data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        return (data, (resp as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
            let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
            let r = Range(m.range(at: 1), in: text)
        else { return nil }
        return String(text[r])
    }
}

/// Extracts a video id (and playlist id) from youtube.com/watch, /shorts, /live and youtu.be URLs.
func youTubeIDs(from url: URL?) -> (video: String, list: String?)? {
    guard let url, let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
    let list = c.queryItems?.first { $0.name == "list" }?.value
    if let v = c.queryItems?.first(where: { $0.name == "v" })?.value, !v.isEmpty { return (v, list) }
    let parts = url.pathComponents.filter { $0 != "/" }
    if url.host?.contains("youtu.be") == true, let id = parts.first { return (id, list) }
    if parts.count >= 2, ["shorts", "live", "embed"].contains(parts[0]) { return (parts[1], list) }
    return nil
}
