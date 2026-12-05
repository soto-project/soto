//===----------------------------------------------------------------------===//
//
// This source file is part of the Soto for AWS open source project
//
// Copyright (c) 2017-2020 the Soto project authors
// Licensed under Apache License v2.0
//
// See LICENSE.txt for license information
// See CONTRIBUTORS.txt for the list of Soto project authors
//
// SPDX-License-Identifier: Apache-2.0
//
//===----------------------------------------------------------------------===//

import AsyncHTTPClient
import Dispatch
import Foundation
import Logging
import NIOCore
import NIOSSL
import Testing

@testable import SotoCore

/// Provide various test environment variables
enum TestEnvironment {
    /// Are we testing against AWS Emulator. This is the default. Set `AWS_TEST_USE_AWS=true` to test against AWS.
    ///
    /// SotoCore sends the requests to the emulator when `AWS_ENDPOINT_URL` is set to its URL.
    static var isUsingEmulator: Bool {
        Environment["AWS_TEST_USE_AWS"] != "true"
    }

    /// Folder where AWS Emulator writes its credentials and certificate for its default port
    private static var emulatorDirectory: String {
        "\(NSHomeDirectory())/.aws/emulator/9297"
    }

    /// Credentials for the service under test. The emulator checks request signatures. It writes the keys it
    /// accepts to `AWS_SHARED_CREDENTIALS_FILE`, or to `~/.aws/emulator/9297/emulator_credentials` by default.
    static var credentialProvider: CredentialProviderFactory {
        guard self.isUsingEmulator else { return .default }
        return .configFile(
            credentialsFilePath: Environment["AWS_SHARED_CREDENTIALS_FILE"] ?? "\(emulatorDirectory)/emulator_credentials",
            configFilePath: Environment["AWS_CONFIG_FILE"] ?? "\(emulatorDirectory)/config",
            profile: "default"
        )
    }

    /// Create an HTTP client for the tests. The emulator uses a self-signed certificate, so the client
    /// trusts the certificates in `AWS_CA_BUNDLE`, or in `~/.aws/emulator/9297/ca.pem` by default.
    static func makeHTTPClient() -> HTTPClient {
        var tlsConfiguration = TLSConfiguration.makeClientConfiguration()
        if self.isUsingEmulator {
            tlsConfiguration.trustRoots = .file(Environment["AWS_CA_BUNDLE"] ?? "\(emulatorDirectory)/ca.pem")
        }
        return HTTPClient(
            eventLoopGroupProvider: .singleton,
            configuration: HTTPClient.Configuration(tlsConfiguration: tlsConfiguration)
        )
    }

    /// HTTP client shared by all the tests
    static let httpClient: HTTPClient = makeHTTPClient()

    /// Error thrown when the tests would use the emulator but no endpoint is set
    struct MissingEndpointError: Error, CustomStringConvertible {
        var description: String {
            "AWS_ENDPOINT_URL is not set. Start AWS Emulator with `scripts/emulator.sh start` and run "
                + "`eval \"$(scripts/emulator.sh env)\"`, or set AWS_TEST_USE_AWS=true to test against AWS."
        }
    }

    /// current list of middleware
    static var middlewares: AWSMiddlewareProtocol {
        (Environment["AWS_ENABLE_LOGGING"] == "true")
            ? AWSLoggingMiddleware(logger: TestEnvironment.logger, logLevel: .info)
            : AWSMiddleware { request, context, next in
                try await next(request, context)
            }
    }

    /// get name to use for AWS resource
    static func generateResourceName(_ function: String = #function) -> String {
        let prefix = Environment["AWS_TEST_RESOURCE_PREFIX"] ?? ""
        return "soto-" + (prefix + function).filter { $0.isLetter || $0.isNumber }.lowercased()
    }

    static var logLevel: Logger.Level {
        if let loggingLevel = Environment["AWS_LOG_LEVEL"], let logLevel = Logger.Level(rawValue: loggingLevel.lowercased()) {
            return logLevel
        }
        return .info
    }

    static var logger: Logger {
        var logger = Logger(label: "soto")
        logger.logLevel = self.logLevel
        return logger
    }
}

/// Create asset, run some code using it and delete the asset
func testAsset<T>(
    create: () async throws -> T,
    test: (T) async throws -> Void,
    delete: (T) async throws -> Void,
    sourceLocation: SourceLocation = #_sourceLocation
) async throws {
    let asset = try await create()
    await #expect(throws: Never.self, sourceLocation: sourceLocation) { try await test(asset) }
    try await delete(asset)
}

/// Test trait that manages the lifecycle of AWSClient for test or test suit
struct AWSClientTrait: TestScoping, SuiteTrait, TestTrait {
    @TaskLocal
    private static var _client: AWSClient?

    static var client: AWSClient {
        guard let client = AWSClientTrait._client else {
            preconditionFailure("Test or TestSuite requires the .awsClient trait")
        }
        return client
    }

    let createClient: @Sendable (String) -> AWSClient

    init(credentialProvider: CredentialProviderFactory = TestEnvironment.credentialProvider) {
        self.createClient = {
            var logger = Logger(label: $0)
            logger.logLevel = TestEnvironment.logLevel
            return AWSClient(
                credentialProvider: credentialProvider,
                middleware: TestEnvironment.middlewares,
                httpClient: TestEnvironment.httpClient,
                logger: logger
            )
        }
    }

    func provideScope(for test: Test, testCase: Test.Case?, performing function: @concurrent @Sendable () async throws -> Void) async throws {
        // never fall back to AWS when the emulator is expected
        if TestEnvironment.isUsingEmulator, Environment["AWS_ENDPOINT_URL"] == nil {
            throw TestEnvironment.MissingEndpointError()
        }
        let client = self.createClient(test.name)
        do {
            try await AWSClientTrait.$_client.withValue(client) {
                try await function()
            }
        } catch {
            try? await client.shutdown()
            throw error
        }
        try await client.shutdown()
    }
}

extension SuiteTrait where Self == AWSClientTrait {
    static func awsClient(credentialProvider: CredentialProviderFactory = TestEnvironment.credentialProvider) -> AWSClientTrait {
        if TestEnvironment.isUsingEmulator {
            print("Connecting to AWS Emulator")
        } else {
            print("Connecting to AWS")
        }
        return AWSClientTrait(credentialProvider: credentialProvider)
    }
}

extension TestTrait where Self == AWSClientTrait {
    static func awsClient(credentialProvider: CredentialProviderFactory = TestEnvironment.credentialProvider) -> AWSClientTrait {
        AWSClientTrait(credentialProvider: credentialProvider)
    }
}

func createRandomBuffer(size: Int) -> ByteBuffer {
    // create buffer
    var data = [UInt8](repeating: 0, count: size)
    for i in 0..<size {
        data[i] = UInt8.random(in: 0...255)
    }
    return ByteBuffer(bytes: data)
}
