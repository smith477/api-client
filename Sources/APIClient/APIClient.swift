// APIClient.swift

import Foundation
import OSLog

public protocol APIClientProtocol: Sendable {
    func send<T: Decodable & Sendable>(_ endpoint: Endpoint) async throws(APIError) -> T
    func data(_ endpoint: Endpoint) async throws(APIError) -> Data
}

public actor APIClient: APIClientProtocol {
    private let baseURL: URL
    private let session: URLSession
    private let decoder: JSONDecoder
    private let retryPolicy: RetryPolicy
    private let authenticator: (any Authenticator)?
    private let logger: Logger

    public init(
        baseURL: URL,
        session: URLSession = .shared,
        decoder: JSONDecoder = .init(),
        retryPolicy: RetryPolicy = .default,
        authenticator: (any Authenticator)? = nil
    ) {
        self.baseURL = baseURL
        self.session = session
        self.decoder = decoder
        self.retryPolicy = retryPolicy
        self.authenticator = authenticator
        self.logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "APIClient", category: "Network")
    }

    public func send<T: Decodable & Sendable>(_ endpoint: Endpoint) async throws(APIError) -> T {
        try decodeResponse(await data(endpoint))
    }

    public func data(_ endpoint: Endpoint) async throws(APIError) -> Data {
        var request: URLRequest
        do {
            request = try endpoint.urlRequest(baseURL: baseURL)
        } catch {
            throw .invalidURL
        }

        let accessToken = try await accessToken()
        if let accessToken {
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        }

        do {
            return try await send(request, endpoint: endpoint)
        } catch let .httpError(statusCode, data) where statusCode == 401 || statusCode == 403 {
            if let authenticator, let accessToken {
                await authenticator.refused(statusCode: statusCode, data: data, accessToken: accessToken)
            }
            throw .httpError(statusCode: statusCode, data: data)
        }
    }

    private func accessToken() async throws(APIError) -> String? {
        guard let authenticator else { return nil }
        do {
            return try await authenticator.accessToken()
        } catch is CancellationError {
            throw .networkError(URLError(.cancelled))
        } catch {
            throw .authenticationFailed(error)
        }
    }

    private func send(_ request: URLRequest, endpoint: Endpoint) async throws(APIError) -> Data {

        var lastError: APIError = .invalidResponse

        for attempt in 0...retryPolicy.maxRetries {
            if attempt > 0 {
                let delay = retryPolicy.delay(for: attempt)
                logger.info("Retry attempt \(attempt) after \(delay)s for \(endpoint.path)")
                do {
                    try await Task.sleep(for: .seconds(delay))
                } catch {
                    throw .networkError(URLError(.cancelled))
                }
            }

            do {
                return try await performRequest(request, endpoint: endpoint)
            } catch {
                lastError = error

                if endpoint.method != .GET || !retryPolicy.shouldRetry(error) {
                    throw error
                }

                logger.warning("Request failed: \(error.localizedDescription), will retry")
            }
        }

        throw lastError
    }

    private func performRequest(_ request: URLRequest, endpoint: Endpoint) async throws(APIError) -> Data {
        logger.debug("→ \(endpoint.method.rawValue) \(endpoint.path)")
        let startTime = CFAbsoluteTimeGetCurrent()

        let data: Data
        let response: URLResponse

        do {
            (data, response) = try await session.data(for: request)
        } catch {
            logger.error("✗ Network error: \(error.localizedDescription)")
            throw .networkError(error as? URLError ?? URLError(.unknown, userInfo: [NSUnderlyingErrorKey: error]))
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw .invalidResponse
        }

        let duration = CFAbsoluteTimeGetCurrent() - startTime
        logger.debug("← \(httpResponse.statusCode) \(endpoint.path) (\(String(format: "%.2f", duration))s)")

        guard 200 ..< 300 ~= httpResponse.statusCode else {
            logger.error("✗ HTTP \(httpResponse.statusCode) for \(endpoint.path)")
            throw .httpError(statusCode: httpResponse.statusCode, data: data)
        }

        return data
    }

    private func decodeResponse<T: Decodable>(_ data: Data) throws(APIError) -> T {
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            logger.error("✗ Decoding failed: \(error.localizedDescription)")
            throw .decodingFailed(error.localizedDescription)
        }
    }
}
