# APIClient

Lightweight, type-safe HTTP networking for Swift using async/await.

## Features

- Actor-based thread safety
- Typed throws (Swift 6)
- Failed reads are repeated, writes never are
- Errors keep the status, the body and the `URLError`
- Sends an access token with every request, and reports the ones the server refuses
- Raw bytes for replies that are not JSON, such as pictures
- Mock client for testing

## Installation

```swift
.package(url: "https://github.com/smith477/api-client.git", from: "4.0.0")
```

## Usage

```swift
// Define endpoint
enum UserEndpoint: Endpoint {
    case list
    case detail(id: Int)
    case avatar(id: Int)
    
    var path: String {
        switch self {
        case .list: return "/users"
        case .detail(let id): return "/users/\(id)"
        case .avatar(let id): return "/users/\(id)/avatar"
        }
    }
}

// Make request
let client = APIClient(baseURL: URL(string: "https://api.example.com")!)
let users: [User] = try await client.send(UserEndpoint.list)

// A reply that is not JSON, such as a picture, comes back as its bytes
let picture: Data = try await client.data(UserEndpoint.avatar(id: 123))
```

## Error Handling

```swift
do {
    let user: User = try await client.send(UserEndpoint.detail(id: 123))
} catch let error as APIError {
    switch error {
    case .httpError(statusCode: 404, _): print("Not found")
    case .httpError(let statusCode, let data): print("HTTP \(statusCode), \(data.count) bytes")
    case .networkError(let urlError) where urlError.code == .notConnectedToInternet: print("No internet")
    default: print(error.localizedDescription)
    }
}
```

Every reply outside 2xx is an `httpError` with its status and body. A request that gets no reply is a
`networkError` with its `URLError`.

## Authentication

Give the client an `Authenticator` and every request asks it for a token first and sends it as
`Authorization: Bearer <token>`:

```swift
struct SessionAuthenticator: Authenticator {
    let session: Session

    func accessToken() async throws -> String {
        try await session.accessToken()
    }

    func refused(statusCode: Int, data: Data, accessToken: String) async {
        // Decide what a refusal means, such as signing out.
    }
}

let client = APIClient(baseURL: url, authenticator: SessionAuthenticator(session: session))
```

- When the server answers 401 or 403, the client calls `refused` with the reply and the token it sent, and
  waits for it before it throws the `httpError`. The token tells a late reply for one person from the next.
- When `accessToken()` throws, nothing is sent and the client throws `authenticationFailed` with that error.
  A `CancellationError` is a cancelled request, `networkError` with `.cancelled`.
- A repeated `GET` reuses the token it was first sent with.

Without an authenticator the client sends no `Authorization` header of its own.

## Retry

By default a failed `GET` is repeated once, after 1 second, when the server answers 5xx or the connection
fails or drops. Pass a `RetryPolicy` to change the count, the delay (it doubles with each retry) or what is
retried; `.none` turns retrying off.

Never repeated, whatever the policy:

- any method but `GET`, since the first request may have reached the server
- a request with no internet
- a cancelled request

A timeout is repeated only when the policy's `retryableErrors` contains `.timeout`.

## From 2 to 3

- `APIError` has a new case, `authenticationFailed`, so a `switch` over it needs one more branch.
- `==` on two `authenticationFailed` compares the errors' domain and code.

## From 1 to 2

- `.unauthorized`, `.notFound` and `.serverError` are gone: match `.httpError(statusCode:data:)`.
- `httpError` always carries `Data`, empty when the reply had no body.
- `networkError` carries a `URLError` instead of text.
- `==` on `APIError` compares bodies too, and for `networkError` the whole `URLError`, `userInfo` included. To test
  for a kind of failure, compare the `URLError`'s `code`.
- Only `GET` is retried. The default is 1 retry instead of 3, and a timeout is no longer retried.

## Testing

```swift
let mock = MockAPIClient()
await mock.stub("/users/1", with: User(id: 1, name: "John"))

let user: User = try await mock.send(UserEndpoint.detail(id: 1))
```

## License

MIT License. See [LICENSE](LICENSE) for details.
