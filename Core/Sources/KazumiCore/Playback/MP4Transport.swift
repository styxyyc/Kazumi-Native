import Foundation

/// One memory-only pool per selected movie. The test seam replaces the whole
/// exchange, including the per-task observation, without a real proxy.
struct MP4Transport: Sendable {
    struct Response: Sendable {
        let http: HTTPURLResponse
        let data: Data
        let proxied: Bool
    }

    let send: @Sendable (URLRequest, Int) async throws -> Response
    let stop: @Sendable () -> Void

    static func connect(_ route: CatalogRoute) throws -> Self {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForResource = 12
        config.timeoutIntervalForRequest = 9
        try route.apply(to: config)
        let session = URLSession(configuration: config)
        return Self { request, limit in
            let attempt = DiagnosticMetrics.Attempt(.player, .playback(.segment))
            let (stream, response) = try await SafeRedirects.bytes(
                for: request, in: session, scope: SafeRedirects.Scope.none, attempt: attempt)
            do {
                guard let http = response as? HTTPURLResponse else { throw NetworkFailure(.invalidData) }
                // A server ignoring Range or falling back from If-Range may
                // send the whole movie. Reject on headers, before reading it.
                guard http.statusCode == 206 else {
                    stream.task.cancel()
                    return Response(http: http, data: Data(), proxied: false)
                }
                guard http.expectedContentLength < 0 || http.expectedContentLength == Int64(limit) else {
                    throw NetworkFailure(.invalidData)
                }
                var data = Data()
                data.reserveCapacity(limit)
                for try await byte in stream {
                    guard data.count < limit else { throw NetworkFailure(.invalidData) }
                    data.append(byte)
                }
                // Metrics arrive at task completion. Never pass through an
                // unverified prefix while waiting for the actual proxy result.
                return Response(http: http, data: data, proxied: attempt.record.proxy)
            } catch {
                stream.task.cancel()
                throw error
            }
        } stop: {
            session.invalidateAndCancel()
        }
    }
}
