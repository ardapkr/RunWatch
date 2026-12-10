import AuthenticationServices
import Foundation
import Observation
import Security
import UIKit

/// Direct upload to Strava through its free API, using your own API app (create it at strava.com/settings/api,
/// "Authorization Callback Domain" = localhost). Keys and tokens live in the iOS Keychain, never in the repo.
@Observable
final class Strava: NSObject, ASWebAuthenticationPresentationContextProviding {
    struct Auth: Codable {
        var clientID: String
        var clientSecret: String
        var accessToken: String?
        var refreshToken: String?
        var expiresAt: Double?
    }

    enum Failure: LocalizedError {
        case message(String)
        var errorDescription: String? { if case .message(let m) = self { return m } else { return nil } }
    }

    private(set) var auth: Auth?
    var busy = false
    @ObservationIgnored private var authSession: ASWebAuthenticationSession?  // must stay alive while the sheet is up

    override init() {
        super.init()
        auth = Keychain.load()
    }

    var hasKeys: Bool { !(auth?.clientID.isEmpty ?? true) && !(auth?.clientSecret.isEmpty ?? true) }
    var connected: Bool { auth?.refreshToken != nil }

    func setKeys(clientID: String, clientSecret: String) {
        let id = clientID.trimmingCharacters(in: .whitespaces), secret = clientSecret.trimmingCharacters(in: .whitespaces)
        auth = Auth(clientID: id, clientSecret: secret)
        Keychain.save(auth)
    }

    func disconnect() {
        auth?.accessToken = nil
        auth?.refreshToken = nil
        auth?.expiresAt = nil
        Keychain.save(auth)
    }

    func forgetAll() {
        auth = nil
        Keychain.save(nil)
    }

    // MARK: OAuth

    @MainActor
    func connect() async throws {
        guard let a = auth, hasKeys else { throw Failure.message("Add your Strava Client ID and Secret first.") }
        var c = URLComponents(string: "https://www.strava.com/oauth/mobile/authorize")!
        c.queryItems = [
            URLQueryItem(name: "client_id", value: a.clientID),
            URLQueryItem(name: "redirect_uri", value: "runwatch://localhost/strava"),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "approval_prompt", value: "auto"),
            URLQueryItem(name: "scope", value: "activity:write"),
        ]
        let code: String = try await withCheckedThrowingContinuation { cont in
            let session = ASWebAuthenticationSession(url: c.url!, callbackURLScheme: "runwatch") { [weak self] url, error in
                self?.authSession = nil
                if let error {
                    cont.resume(throwing: error)
                    return
                }
                let items = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
                if let code = items.first(where: { $0.name == "code" })?.value {
                    cont.resume(returning: code)
                } else {
                    let reason = items.first(where: { $0.name == "error" })?.value ?? "no code returned"
                    cont.resume(throwing: Failure.message("Strava sign-in failed: \(reason)"))
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            authSession = session
            if !session.start() { cont.resume(throwing: Failure.message("Couldn't open the Strava sign-in page.")) }
        }
        try await token(["client_id": a.clientID, "client_secret": a.clientSecret, "code": code,
                         "grant_type": "authorization_code"])
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
    }

    private func token(_ form: [String: String]) async throws {
        var req = URLRequest(url: URL(string: "https://www.strava.com/oauth/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(form.map { "\($0.key)=\(Self.encode($0.value))" }.joined(separator: "&").utf8)
        let json = try await send(req)
        guard let access = json["access_token"] as? String, let refresh = json["refresh_token"] as? String else {
            throw Failure.message("Strava didn't return a token: \(json["message"] as? String ?? "unknown error")")
        }
        auth?.accessToken = access
        auth?.refreshToken = refresh
        auth?.expiresAt = (json["expires_at"] as? Double) ?? (json["expires_at"] as? Int).map(Double.init)
        Keychain.save(auth)
    }

    private func validAccessToken() async throws -> String {
        guard let a = auth, let refresh = a.refreshToken else { throw Failure.message("Connect Strava in Settings first.") }
        if let t = a.accessToken, let exp = a.expiresAt, exp > Date().timeIntervalSince1970 + 120 { return t }
        try await token(["client_id": a.clientID, "client_secret": a.clientSecret, "refresh_token": refresh,
                         "grant_type": "refresh_token"])
        guard let t = auth?.accessToken else { throw Failure.message("Strava token refresh failed.") }
        return t
    }

    // MARK: Upload

    /// Uploads a TCX file and waits until Strava has turned it into an activity. Returns the activity id.
    func upload(tcx: Data, name: String, description: String, trainer: Bool, externalID: String) async throws -> Int {
        let access = try await validAccessToken()
        let boundary = "RunWatch-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("data_type", "tcx")
        field("name", name)
        field("description", description)
        field("trainer", trainer ? "1" : "0")
        field("external_id", externalID)
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(externalID)\"\r\nContent-Type: application/xml\r\n\r\n".utf8))
        body.append(tcx)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var req = URLRequest(url: URL(string: "https://www.strava.com/api/v3/uploads")!)
        req.httpMethod = "POST"
        req.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        var json = try await send(req)
        guard let uploadID = (json["id"] as? Int) ?? (json["id"] as? Int64).map(Int.init) else {
            throw Failure.message("Upload rejected: \(Self.describe(json))")
        }
        for _ in 0..<20 {
            if let activity = json["activity_id"] as? Int { return activity }
            if let err = json["error"] as? String, !err.isEmpty { throw Failure.message("Strava: \(err)") }
            try await Task.sleep(nanoseconds: 2_000_000_000)
            var poll = URLRequest(url: URL(string: "https://www.strava.com/api/v3/uploads/\(uploadID)")!)
            poll.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
            json = try await send(poll)
        }
        throw Failure.message("Strava is still processing the upload. It should appear on Strava shortly.")
    }

    private func send(_ req: URLRequest) async throws -> [String: Any] {
        let (data, response) = try await URLSession.shared.data(for: req)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw Failure.message("Strava error \(http.statusCode): \(Self.describe(json))")
        }
        return json
    }

    static func describe(_ json: [String: Any]) -> String {
        if let m = json["message"] as? String {
            let errors = (json["errors"] as? [[String: Any]])?.compactMap { $0["code"] as? String }.joined(separator: ", ") ?? ""
            return errors.isEmpty ? m : "\(m) (\(errors))"
        }
        return json["error"] as? String ?? "unknown error"
    }

    static func encode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }
}

/// One Keychain item holding the Strava keys and tokens.
enum Keychain {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "RunWatch",
        kSecAttrAccount as String: "strava",
    ]

    static func load() -> Strava.Auth? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(Strava.Auth.self, from: data)
    }

    static func save(_ auth: Strava.Auth?) {
        SecItemDelete(query as CFDictionary)
        guard let auth, let data = try? JSONEncoder().encode(auth) else { return }
        var q = query
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(q as CFDictionary, nil)
    }
}
