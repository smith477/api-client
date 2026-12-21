// APIError.swift

import Foundation

public enum APIError: Error, Sendable {
    case invalidURL
    case invalidResponse
    case httpError(statusCode: Int, data: Data)
    case decodingFailed(String)
    case networkError(URLError)
    /// The authenticator could not give a token, so nothing was sent.
    case authenticationFailed(any Error)
}

extension APIError: Equatable {
    public static func == (lhs: APIError, rhs: APIError) -> Bool {
        switch (lhs, rhs) {
        case (.invalidURL, .invalidURL), (.invalidResponse, .invalidResponse):
            true
        case let (.httpError(lhsStatus, lhsData), .httpError(rhsStatus, rhsData)):
            lhsStatus == rhsStatus && lhsData == rhsData
        case let (.decodingFailed(lhs), .decodingFailed(rhs)):
            lhs == rhs
        case let (.networkError(lhs), .networkError(rhs)):
            lhs == rhs
        case let (.authenticationFailed(lhs), .authenticationFailed(rhs)):
            (lhs as NSError).domain == (rhs as NSError).domain && (lhs as NSError).code == (rhs as NSError).code
        default:
            false
        }
    }
}

extension APIError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid URL"
        case .invalidResponse:
            return "Invalid response from server"
        case let .httpError(statusCode, _):
            return "HTTP error: \(statusCode)"
        case let .decodingFailed(message):
            return "Failed to decode response: \(message)"
        case let .networkError(error):
            return "Network error: \(error.localizedDescription)"
        case let .authenticationFailed(error):
            return "Authentication failed: \(error.localizedDescription)"
        }
    }
}
