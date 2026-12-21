// Authenticator.swift

import Foundation

/// Gives every request the caller's access token, and hears when the server refuses one.
public protocol Authenticator: Sendable {
    /// The token for the next request, sent as `Authorization: Bearer <token>`.
    func accessToken() async throws -> String

    /// The server answered 401 or 403 to a request sent with this token. The client waits for this before it throws.
    func refused(statusCode: Int, data: Data, accessToken: String) async
}
