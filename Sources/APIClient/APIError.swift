// APIError.swift

import Foundation

public enum APIError: Error, Sendable, Equatable {
    case invalidURL
    case invalidResponse
    case httpError(statusCode: Int, data: Data)
    case decodingFailed(String)
    case networkError(URLError)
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
        }
    }
}
