// APIClientTests.swift

@testable import APIClient
import Foundation
import Testing

// MARK: - Test Endpoint

struct TestEndpoint: Endpoint {
    var path: String
    var method: HTTPMethod = .GET
    var headers: [String: String]?
    var queryItems: [URLQueryItem]?
    var body: Data?
}

struct TestResponse: Codable, Equatable, Sendable {
    let id: Int
    let name: String
}

// MARK: - APIClient Tests

@Suite(.serialized)
struct APIClientTests {
    let baseURL = URL(string: "https://api.example.com")!

    @Test
    func successfulGETRequest() async throws {
        let session = URLSession(configuration: .stubbed)
        let client = APIClient(baseURL: baseURL, session: session)

        let expected = TestResponse(id: 1, name: "Test")
        URLProtocolStub.stubSuccess(expected)

        let endpoint = TestEndpoint(path: "/users/1")
        let result = try await client.send(endpoint) as TestResponse

        #expect(result == expected)
    }

    @Test(arguments: [401, 404, 500])
    func keepsStatusAndBodyOfFailedReply(statusCode: Int) async throws {
        let session = URLSession(configuration: .stubbed)
        let client = APIClient(baseURL: baseURL, session: session, retryPolicy: .none)

        let body = Data(#"{"error":{"code":"reason"}}"#.utf8)
        URLProtocolStub.stubError(statusCode: statusCode, data: body)

        let endpoint = TestEndpoint(path: "/broken")

        await #expect(throws: APIError.httpError(statusCode: statusCode, data: body)) {
            _ = try await client.send(endpoint) as TestResponse
        }
    }

    @Test(arguments: [URLError.Code.notConnectedToInternet, .timedOut])
    func reportsLostConnectionAfterOneRequest(code: URLError.Code) async throws {
        let session = URLSession(configuration: .stubbed)
        let client = APIClient(baseURL: baseURL, session: session, retryPolicy: RetryPolicy(baseDelay: 0))

        var requestCount = 0
        URLProtocolStub.requestHandler = { _ in
            requestCount += 1
            throw URLError(code)
        }

        let endpoint = TestEndpoint(path: "/users/1")

        await #expect {
            _ = try await client.send(endpoint) as TestResponse
        } throws: { error in
            guard case let .networkError(urlError) = error as? APIError else {
                return false
            }
            return urlError.code == code
        }
        #expect(requestCount == 1)
    }

    @Test(arguments: [HTTPMethod.POST, .GET], [
        Result<Int, URLError>.success(503),
        .failure(URLError(.networkConnectionLost)),
    ])
    func repeatsOnlyReads(method: HTTPMethod, reply: Result<Int, URLError>) async throws {
        let session = URLSession(configuration: .stubbed)
        let client = APIClient(baseURL: baseURL, session: session, retryPolicy: RetryPolicy(baseDelay: 0))

        var requestCount = 0
        URLProtocolStub.requestHandler = { request in
            requestCount += 1
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: try reply.get(),
                httpVersion: nil,
                headerFields: nil
            )!
            return (response, Data())
        }

        let endpoint = TestEndpoint(path: "/orders", method: method)

        await #expect(throws: APIError.self) {
            _ = try await client.send(endpoint) as TestResponse
        }
        #expect(requestCount == (method == .GET ? 2 : 1))
    }

    @Test
    func cancelledRequestIsNotSentAgain() async throws {
        let session = URLSession(configuration: .stubbed)
        let client = APIClient(baseURL: baseURL, session: session, retryPolicy: RetryPolicy(baseDelay: 10))

        let (requests, continuation) = AsyncStream.makeStream(of: Void.self)
        var requestCount = 0
        URLProtocolStub.requestHandler = { request in
            requestCount += 1
            continuation.yield()
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 503,
                httpVersion: nil,
                headerFields: nil
            )!
            return (response, Data())
        }

        let endpoint = TestEndpoint(path: "/users/1")
        let sending = Task { try await client.send(endpoint) as TestResponse }

        var sent = requests.makeAsyncIterator()
        await sent.next()
        try await Task.sleep(for: .milliseconds(100))
        sending.cancel()

        await #expect {
            _ = try await sending.value
        } throws: { error in
            guard case let .networkError(urlError) = error as? APIError else {
                return false
            }
            return urlError.code == .cancelled
        }
        #expect(requestCount == 1)
    }

    @Test
    func handlesDecodingError() async throws {
        let session = URLSession(configuration: .stubbed)
        let client = APIClient(baseURL: baseURL, session: session)

        URLProtocolStub.requestHandler = { request in
            let data = "invalid json".data(using: .utf8)!
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (response, data)
        }

        let endpoint = TestEndpoint(path: "/users/1")

        await #expect {
            _ = try await client.send(endpoint) as TestResponse
        } throws: { error in
            guard case .decodingFailed = error as? APIError else {
                return false
            }
            return true
        }
    }
}

// MARK: - Authentication Tests

@Suite(.serialized)
struct AuthenticationTests {
    let baseURL = URL(string: "https://api.example.com")!

    @Test
    func everyRequestCarriesTheAuthenticatorsToken() async throws {
        let client = client(with: StubAuthenticator(token: .success("token")))
        var authorization: String?
        URLProtocolStub.requestHandler = { request in
            authorization = request.value(forHTTPHeaderField: "Authorization")
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, try JSONEncoder().encode(TestResponse(id: 1, name: "Test")))
        }

        _ = try await client.send(TestEndpoint(path: "/users/1")) as TestResponse

        #expect(authorization == "Bearer token")
    }

    @Test
    func rawBytesComeBackAsTheServerSentThemWithTheToken() async throws {
        let client = client(with: StubAuthenticator(token: .success("token")))
        let picture = Data([0x89, 0x50, 0x4E, 0x47])
        var authorization: String?
        URLProtocolStub.requestHandler = { request in
            authorization = request.value(forHTTPHeaderField: "Authorization")
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, picture)
        }

        let data = try await client.data(TestEndpoint(path: "/staff/1/avatar"))

        #expect(data == picture)
        #expect(authorization == "Bearer token")
    }

    @Test(arguments: [(401, true), (403, true), (404, false), (500, false)])
    func onlyARefusalIsReportedWithTheTokenItRefused(statusCode: Int, reported: Bool) async {
        let authenticator = StubAuthenticator(token: .success("token"))
        let client = client(with: authenticator)
        let body = Data(#"{"error":{"code":"reason"}}"#.utf8)
        URLProtocolStub.stubError(statusCode: statusCode, data: body)

        await #expect(throws: APIError.httpError(statusCode: statusCode, data: body)) {
            _ = try await client.send(TestEndpoint(path: "/users/1")) as TestResponse
        }

        let expected = reported ? [Refusal(statusCode: statusCode, data: body, accessToken: "token")] : []
        #expect(await authenticator.refusals == expected)
    }

    @Test
    func aTokenTheAuthenticatorCannotGiveSendsNothing() async {
        let client = client(with: StubAuthenticator(token: .failure(TokenUnavailable())))
        var requestCount = 0
        URLProtocolStub.requestHandler = { request in
            requestCount += 1
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data())
        }

        await #expect(throws: APIError.authenticationFailed(TokenUnavailable())) {
            _ = try await client.send(TestEndpoint(path: "/users/1")) as TestResponse
        }
        #expect(requestCount == 0)
    }

    private func client(with authenticator: StubAuthenticator) -> APIClient {
        APIClient(
            baseURL: baseURL,
            session: URLSession(configuration: .stubbed),
            retryPolicy: .none,
            authenticator: authenticator
        )
    }
}

struct Refusal: Equatable {
    let statusCode: Int
    let data: Data
    let accessToken: String
}

struct TokenUnavailable: Error {}

actor StubAuthenticator: Authenticator {
    private let token: Result<String, any Error>
    private(set) var refusals: [Refusal] = []

    init(token: Result<String, any Error>) {
        self.token = token
    }

    func accessToken() async throws -> String {
        try token.get()
    }

    func refused(statusCode: Int, data: Data, accessToken: String) async {
        refusals.append(Refusal(statusCode: statusCode, data: data, accessToken: accessToken))
    }
}

// MARK: - MockAPIClient Tests

@Suite
struct MockAPIClientTests {
    @Test
    func stubsResponses() async throws {
        let mock = MockAPIClient()
        let expected = TestResponse(id: 42, name: "Mocked")

        await mock.stub("/users/42", with: expected)

        let endpoint = TestEndpoint(path: "/users/42")
        let result: TestResponse = try await mock.send(endpoint) as TestResponse

        #expect(result == expected)
    }

    @Test
    func stubsErrors() async throws {
        let mock = MockAPIClient()

        await mock.stubError("/fail", with: .httpError(statusCode: 401, data: Data()))

        let endpoint = TestEndpoint(path: "/fail")

        await #expect(throws: APIError.httpError(statusCode: 401, data: Data())) {
            _ = try await mock.send(endpoint) as TestResponse
        }
    }

    @Test
    func tracksRequestHistory() async throws {
        let mock = MockAPIClient()
        let response = TestResponse(id: 1, name: "Test")

        await mock.stub("/users/1", with: response)

        let endpoint = TestEndpoint(path: "/users/1")
        _ = try await mock.send(endpoint) as TestResponse

        let didRequest = await mock.didRequest("/users/1")
        #expect(didRequest)
    }
}

// MARK: - Endpoint Tests

@Suite
struct EndpointTests {
    let baseURL = URL(string: "https://api.example.com")!

    @Test
    func buildsURLWithPath() throws {
        let endpoint = TestEndpoint(path: "/users")
        let request = try endpoint.urlRequest(baseURL: baseURL)

        #expect(request.url?.absoluteString == "https://api.example.com/users")
    }

    @Test
    func buildsURLWithQueryItems() throws {
        let endpoint = TestEndpoint(
            path: "/search",
            queryItems: [
                URLQueryItem(name: "q", value: "swift"),
                URLQueryItem(name: "page", value: "1"),
            ]
        )
        let request = try endpoint.urlRequest(baseURL: baseURL)

        #expect(request.url?.absoluteString.contains("q=swift") == true)
        #expect(request.url?.absoluteString.contains("page=1") == true)
    }

    @Test
    func setsHTTPMethod() throws {
        let endpoint = TestEndpoint(path: "/users", method: .POST)
        let request = try endpoint.urlRequest(baseURL: baseURL)

        #expect(request.httpMethod == "POST")
    }

    @Test
    func setsContentTypeForBody() throws {
        let body = try JSONEncoder().encode(TestResponse(id: 1, name: "New"))
        let endpoint = TestEndpoint(path: "/users", method: .POST, body: body)
        let request = try endpoint.urlRequest(baseURL: baseURL)

        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
    }
}
