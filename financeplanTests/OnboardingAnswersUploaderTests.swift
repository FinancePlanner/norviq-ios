import Foundation
import StockPlanShared
import Testing
@testable import financeplan

@MainActor
private final class FakeAnswersClient: OnboardingAnswersClientProtocol {
  /// One entry per call, in order; the last one repeats.
  var results: [Result<OnboardingAnswersDTO, any Error>]
  private(set) var requests: [OnboardingAnswersRequest] = []

  init(_ results: [Result<OnboardingAnswersDTO, any Error>]) { self.results = results }

  func save(_ request: OnboardingAnswersRequest) async throws -> OnboardingAnswersDTO {
    requests.append(request)
    let result = results.count > 1 ? results.removeFirst() : results[0]
    return try result.get()
  }
}

@MainActor
private final class Recorder {
  var slept: [Duration] = []
  var storedCount = 0
  /// For a wait that lasts until `isOver`.
  var isWaiting = false
  var isOver = false
}

@MainActor
private func makeUploader(
  _ client: FakeAnswersClient,
  recorder: Recorder,
  delays: [Duration] = [.seconds(2), .seconds(8)]
) -> OnboardingAnswersUploader {
  OnboardingAnswersUploader(
    client: client,
    retryDelays: delays,
    sleep: { recorder.slept.append($0) },
    onStored: { recorder.storedCount += 1 }
  )
}

private let offline: Result<OnboardingAnswersDTO, any Error> = .failure(URLError(.notConnectedToInternet))
private func status(_ code: Int) -> Result<OnboardingAnswersDTO, any Error> {
  .failure(OnboardingAnswersHTTPClient.Error.status(code))
}

@MainActor
@Suite("Onboarding answers upload")
struct OnboardingAnswersUploaderTests {
  private var answers: OnboardingQuestionnaireAnswers {
    var answers = OnboardingQuestionnaireAnswers()
    answers.goal = .seeWhereMoneyGoes
    answers.painPoints = [.forgetExpenses, .scattered]
    answers.holdings = [.bonds, .indexFunds]
    answers.spendingLeaks = [.travel, .dining]
    answers.demoPicks = ["VTI", "AAPL", "MSFT"]
    return answers
  }

  @Test("The answers become enum raw values in questionnaire order, without the demo picks")
  func mapsAnswersToRequest() {
    let request = answers.uploadRequest
    #expect(request.goal == "seeWhereMoneyGoes")
    #expect(request.painPoints == ["scattered", "forgetExpenses"])
    #expect(request.holdingsPreference == ["indexFunds", "bonds"])
    #expect(request.spendingPreference == ["dining", "travel"])
    #expect(request.replace == nil)
  }

  @Test("Submitting after account creation uploads once and re-reads the onboarding state")
  func uploadsAfterSignup() async {
    let stored = OnboardingAnswersDTO(goal: "seeWhereMoneyGoes", painPoints: ["scattered", "forgetExpenses"])
    let client = FakeAnswersClient([.success(stored)])
    let recorder = Recorder()
    let uploader = makeUploader(client, recorder: recorder)

    uploader.submit(answers)
    let outcome = await uploader.settle()

    #expect(outcome == .stored(stored))
    #expect(client.requests == [answers.uploadRequest])
    #expect(recorder.slept.isEmpty)
    #expect(recorder.storedCount == 1)
  }

  @Test("submit returns before the upload has run, so the flow is never blocked")
  func submitDoesNotBlock() async {
    let client = FakeAnswersClient([.success(OnboardingAnswersDTO())])
    let uploader = makeUploader(client, recorder: Recorder())

    uploader.submit(answers)
    #expect(client.requests.isEmpty)

    _ = await uploader.settle()
    #expect(client.requests.count == 1)
  }

  @Test("The upload never asks to replace, so an existing account keeps its answers")
  func neverSendsReplace() async throws {
    // What the server does on a sign-in to an existing account: it answers
    // with the answers it already holds, not the ones just sent.
    let existing = OnboardingAnswersDTO(goal: "planLongTerm", holdingsPreference: ["bonds"])
    let client = FakeAnswersClient([.success(existing)])
    let uploader = makeUploader(client, recorder: Recorder())

    let outcome = await uploader.upload(answers.uploadRequest)

    #expect(outcome == .stored(existing))
    #expect(client.requests.allSatisfy { $0.replace == nil })
    let parameters = try PutOnboardingAnswersEndpoint(request: answers.uploadRequest).asParameters()
    #expect(parameters["replace"] == nil)
    #expect(parameters.keys.sorted() == ["goal", "holdingsPreference", "painPoints", "spendingPreference"])
  }

  @Test("A failed connection is retried after each delay, then succeeds")
  func retriesTransportFailures() async {
    let stored = OnboardingAnswersDTO(goal: "seeWhereMoneyGoes")
    let client = FakeAnswersClient([offline, status(503), .success(stored)])
    let recorder = Recorder()
    let uploader = makeUploader(client, recorder: recorder)

    let outcome = await uploader.upload(answers.uploadRequest)

    #expect(outcome == .stored(stored))
    #expect(client.requests.count == 3)
    #expect(recorder.slept == [.seconds(2), .seconds(8)])
    #expect(recorder.storedCount == 1)
  }

  @Test("It gives up once the delays run out")
  func givesUp() async {
    let client = FakeAnswersClient([offline])
    let recorder = Recorder()
    let uploader = makeUploader(client, recorder: recorder)

    let outcome = await uploader.upload(answers.uploadRequest)

    #expect(outcome == .gaveUp)
    #expect(client.requests.count == 3)
    #expect(recorder.slept == [.seconds(2), .seconds(8)])
    #expect(recorder.storedCount == 0)
  }

  /// The session ended while it waited: the next attempt would carry the token
  /// of whoever has signed in since.
  @Test("After cancel there is no further attempt")
  func cancelStopsTheRetries() async {
    let client = FakeAnswersClient([offline, .success(OnboardingAnswersDTO())])
    let recorder = Recorder()
    let uploader = OnboardingAnswersUploader(
      client: client,
      retryDelays: [.seconds(30)],
      sleep: { _ in
        recorder.isWaiting = true
        while !recorder.isOver { await Task.yield() }
      },
      onStored: { recorder.storedCount += 1 }
    )
    uploader.submit(answers)
    while !recorder.isWaiting { await Task.yield() }
    var isAsked = false
    let outcome = Task {
      isAsked = true
      return await uploader.settle()
    }
    while !isAsked { await Task.yield() }

    uploader.cancel()
    recorder.isOver = true

    #expect(await outcome.value == .gaveUp)
    #expect(client.requests.count == 1)
    #expect(recorder.storedCount == 0)
  }

  @Test("A request the server will not take is not retried", arguments: [400, 401, 403, 404])
  func doesNotRetryRejections(code: Int) async {
    let client = FakeAnswersClient([status(code)])
    let recorder = Recorder()
    let uploader = makeUploader(client, recorder: recorder)

    let outcome = await uploader.upload(answers.uploadRequest)

    #expect(outcome == .rejected)
    #expect(client.requests.count == 1)
    #expect(recorder.slept.isEmpty)
  }

  @Test("With no answers nothing is sent")
  func skipsEmptyAnswers() async {
    let client = FakeAnswersClient([.success(OnboardingAnswersDTO())])
    let uploader = makeUploader(client, recorder: Recorder())

    var empty = OnboardingQuestionnaireAnswers()
    empty.demoPicks = ["VTI"]
    let outcome = await uploader.upload(empty.uploadRequest)

    #expect(outcome == .nothingToSend)
    #expect(client.requests.isEmpty)
  }
}

private final class AnswersSessionMock: HTTPClientSession, @unchecked Sendable {
  var handler: ((URLRequest) throws -> (Data, URLResponse))?
  func data(for request: URLRequest) async throws -> (Data, URLResponse) {
    guard let handler else { fatalError("AnswersSessionMock.handler must be configured before use") }
    return try handler(request)
  }
}

@MainActor
@Suite("Onboarding answers HTTP client")
struct OnboardingAnswersHTTPClientTests {
  private let baseURL = URL(string: "https://api.example.com")!
  private let request = OnboardingAnswersRequest(goal: "planLongTerm", painPoints: ["notOnTrack"], holdingsPreference: [], spendingPreference: ["dining"])

  @Test("PUT /v1/onboarding/answers with the bearer and only the answers")
  func putsAnswers() async throws {
    let session = AnswersSessionMock()
    let baseURL = baseURL
    session.handler = { request in
      #expect(request.httpMethod == "PUT")
      #expect(request.url?.absoluteString == "https://api.example.com/v1/onboarding/answers")
      #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token-123")
      let sent = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
      #expect(sent?.keys.sorted() == ["goal", "holdingsPreference", "painPoints", "spendingPreference"])
      #expect(sent?["goal"] as? String == "planLongTerm")
      #expect(sent?["spendingPreference"] as? [String] == ["dining"])
      let body = Data(#"{"goal":"planLongTerm","painPoints":["notOnTrack"],"holdingsPreference":[],"spendingPreference":["dining"],"updatedAt":"2026-12-01T09:00:00Z"}"#.utf8)
      return (body, HTTPURLResponse(url: baseURL, statusCode: 201, httpVersion: nil, headerFields: nil)!)
    }
    let client = OnboardingAnswersHTTPClient(baseURL: baseURL, session: session, authTokenProvider: { "token-123" })

    let stored = try await client.save(request)

    #expect(stored.goal == "planLongTerm")
    #expect(stored.painPoints == ["notOnTrack"])
    #expect(stored.updatedAt != nil)
  }

  @Test("A failed response keeps its status, even with a reason in the body")
  func keepsStatus() async {
    let session = AnswersSessionMock()
    let baseURL = baseURL
    session.handler = { _ in
      let body = Data(#"{"error":true,"reason":"Unknown goal x"}"#.utf8)
      return (body, HTTPURLResponse(url: baseURL, statusCode: 400, httpVersion: nil, headerFields: nil)!)
    }
    let client = OnboardingAnswersHTTPClient(baseURL: baseURL, session: session, authTokenProvider: { "token-123" })

    await #expect(throws: OnboardingAnswersHTTPClient.Error.status(400)) {
      _ = try await client.save(request)
    }
  }
}
