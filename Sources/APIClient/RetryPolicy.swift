//  RetryPolicy.swift

import Foundation

public struct RetryPolicy: Sendable {
    public let maxRetries: Int
    public let baseDelay: TimeInterval
    public let retryableErrors: Set<RetryableError>
    
    public enum RetryableError: Hashable, Sendable {
        case networkError
        case serverError
        case timeout
    }
    
    public init(
        maxRetries: Int = 1,
        baseDelay: TimeInterval = 1.0,
        retryableErrors: Set<RetryableError> = [.networkError, .serverError]
    ) {
        self.maxRetries = maxRetries
        self.baseDelay = baseDelay
        self.retryableErrors = retryableErrors
    }
    
    public static let `default` = RetryPolicy()
    public static let none = RetryPolicy(maxRetries: 0)
    
    public func delay(for attempt: Int) -> TimeInterval {
        baseDelay * pow(2.0, Double(attempt - 1))
    }
    
    public func shouldRetry(_ error: APIError) -> Bool {
        switch error {
        case let .networkError(error):
            switch error.code {
            case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .cancelled:
                return false
            case .timedOut:
                return retryableErrors.contains(.timeout)
            default:
                return retryableErrors.contains(.networkError)
            }
        case .httpError(statusCode: 500 ..< 600, _):
            return retryableErrors.contains(.serverError)
        default:
            return false
        }
    }
}
