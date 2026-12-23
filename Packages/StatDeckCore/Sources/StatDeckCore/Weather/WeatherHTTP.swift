import Foundation

/// Minimal HTTP abstraction so providers can be exercised with canned responses in tests.
public protocol HTTPClient: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// Production client: ephemeral session (no cookies, no URL cache, no credential storage),
/// short timeout, fails fast when offline instead of waiting for connectivity.
public struct URLSessionHTTPClient: HTTPClient {
    /// "StatDeck/<version> (macOS; local weather)"
    public static let defaultUserAgent: String = {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        let trimmed = version?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return "StatDeck/\(trimmed.isEmpty ? "1.0" : trimmed) (macOS; local weather)"
    }()

    private let session: URLSession
    public let userAgent: String

    public init(timeout: TimeInterval = 15, userAgent: String = URLSessionHTTPClient.defaultUserAgent) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.waitsForConnectivity = false
        configuration.httpAdditionalHeaders = ["User-Agent": userAgent]
        self.session = URLSession(configuration: configuration)
        self.userAgent = userAgent
    }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var request = request
        if request.value(forHTTPHeaderField: "User-Agent") == nil {
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw WeatherError.network(String(localized: "The server returned a non-HTTP response."))
            }
            return (data, http)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError {
            throw WeatherError.network(error.localizedDescription)
        }
    }
}

public enum WeatherError: Error, Sendable, Equatable {
    case rateLimited(retryAfter: Date?)
    case http(status: Int)
    case decoding(String)
    case network(String)
    case notConfigured(String)

    /// Plain-language description suitable for showing in the UI.
    public var message: String {
        switch self {
        case .rateLimited(let retryAfter):
            if let retryAfter {
                let time = retryAfter.formatted(date: .omitted, time: .shortened)
                return String(localized: "The weather service asked StatDeck to slow down. It will try again after \(time).")
            }
            return String(localized: "The weather service asked StatDeck to slow down. It will try again later.")
        case .http(let status):
            return String(localized: "The weather service returned an error (HTTP \(status)).")
        case .decoding(let detail):
            return String(localized: "The weather data could not be read: \(detail)")
        case .network(let detail):
            return String(localized: "Couldn't reach the weather service: \(detail)")
        case .notConfigured(let detail):
            return detail
        }
    }
}

extension WeatherError: LocalizedError {
    public var errorDescription: String? { message }
}

/// Shared response handling for the weather HTTP providers.
enum WeatherHTTP {
    /// Default back-off when a 429 carries no usable Retry-After header.
    static let defaultRateLimitBackoff: TimeInterval = 15 * 60

    /// Parses `Retry-After` as either delta-seconds or an HTTP-date (RFC 9110).
    static func retryAfter(from response: HTTPURLResponse, now: Date) -> Date? {
        guard let raw = response.value(forHTTPHeaderField: "Retry-After")?
            .trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        if let seconds = TimeInterval(raw), seconds.isFinite, seconds >= 0 {
            return now.addingTimeInterval(seconds)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in ["EEE, dd MMM yyyy HH:mm:ss zzz", "EEEE, dd-MMM-yy HH:mm:ss zzz", "EEE MMM d HH:mm:ss yyyy"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: raw) { return date }
        }
        return nil
    }

    /// Throws `.rateLimited` for HTTP 429 (Retry-After or now + 15 min).
    static func throwIfRateLimited(_ response: HTTPURLResponse, now: Date) throws {
        if response.statusCode == 429 {
            throw WeatherError.rateLimited(
                retryAfter: retryAfter(from: response, now: now) ?? now.addingTimeInterval(defaultRateLimitBackoff))
        }
    }

    static func request(url: URL, accept: String, userAgent: String?) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "GET"
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if let userAgent { request.setValue(userAgent, forHTTPHeaderField: "User-Agent") }
        return request
    }
}

extension KeyedDecodingContainer {
    /// Decodes a value if present and well-formed; anything else becomes nil instead of failing the parent.
    func weatherLenient<T: Decodable>(_ type: T.Type, forKey key: Key) -> T? {
        (try? decodeIfPresent(type, forKey: key)) ?? nil
    }
}
