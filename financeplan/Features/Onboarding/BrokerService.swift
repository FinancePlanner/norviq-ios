import Foundation
import StockPlanShared
import Factory

protocol BrokerServicing: Sendable {
  func listConnections() async throws -> [BrokerConnectionResponse]
  func disconnectIBKR() async throws -> BrokerConnectionResponse
  func previewCsvImport(provider: String, portfolioListId: String?, csvData: Data) async throws -> CsvImportPreviewResponse
  func commitCsvImport(
    provider: String,
    portfolioListId: String?,
    csvData: Data,
    confirmMergeExisting: Bool
  ) async throws -> CsvImportCommitResponse
  func previewScreenshotImport(
    provider: String,
    portfolioListId: String?,
    images: [ScreenshotUploadImage]
  ) async throws -> ScreenshotImportPreviewResponse
  func commitScreenshotImport(_ payload: ScreenshotImportCommitRequest) async throws -> CsvImportCommitResponse
}

struct BrokerService: BrokerServicing {
  private let environmentManager: AppEnvironmentManager
  private let authSessionManager: AuthSessionManaging
  private let session: any HTTPClientSession

  init(
    environmentManager: AppEnvironmentManager,
    authSessionManager: AuthSessionManaging,
    session: any HTTPClientSession = URLSession.shared
  ) {
    self.environmentManager = environmentManager
    self.authSessionManager = authSessionManager
    self.session = session
  }

  func listConnections() async throws -> [BrokerConnectionResponse] {
    try await performAuthenticated { client in
      try await client.getBrokers()
    }
  }

  func disconnectIBKR() async throws -> BrokerConnectionResponse {
    try await performAuthenticated { client in
      try await client.disconnectIBKR()
    }
  }

  func previewCsvImport(
    provider: String,
    portfolioListId: String?,
    csvData: Data
  ) async throws -> CsvImportPreviewResponse {
    try await performAuthenticated { client in
      try await client.previewCsvImport(
        provider: provider,
        portfolioListId: portfolioListId,
        csvData: csvData
      )
    }
  }

  func previewScreenshotImport(
    provider: String,
    portfolioListId: String?,
    images: [ScreenshotUploadImage]
  ) async throws -> ScreenshotImportPreviewResponse {
    try await performAuthenticated { client in
      try await client.previewScreenshotImport(
        provider: provider,
        portfolioListId: portfolioListId,
        images: images
      )
    }
  }

  func commitScreenshotImport(_ payload: ScreenshotImportCommitRequest) async throws -> CsvImportCommitResponse {
    try await performAuthenticated { client in
      try await client.commitScreenshotImport(payload)
    }
  }

  func commitCsvImport(
    provider: String,
    portfolioListId: String?,
    csvData: Data,
    confirmMergeExisting: Bool = false
  ) async throws -> CsvImportCommitResponse {
    try await performAuthenticated { client in
      try await client.commitCsvImport(
        provider: provider,
        portfolioListId: portfolioListId,
        csvData: csvData,
        confirmMergeExisting: confirmMergeExisting
      )
    }
  }

  private func performAuthenticated<T: Sendable>(
    _ operation: @Sendable (BrokerHTTPClient) async throws -> T
  ) async throws -> T {
    try await authSessionManager.authorized(
      isRefused: { ($0 as? BrokerHTTPClient.Error)?.isUnauthorized == true }
    ) { token in
      try await operation(
        BrokerHTTPClient(
          baseURL: environmentManager.current.apiBaseUrl,
          session: session,
          authTokenProvider: { token }
        )
      )
    }
  }
}
