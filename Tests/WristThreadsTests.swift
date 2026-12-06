import XCTest
@testable import WristThreads

final class WristThreadsTests: XCTestCase {
    func testPairingParserHostedURL() throws {
        let input = "https://app.t3.codes/pair?host=https%3A%2F%2Fmy-mac.t3.codes&label=MacBook#token=PAIR12345"
        let resolved = try PairingParser.parse(pairingInput: input)
        XCTAssertEqual(resolved.httpBaseURL, "https://my-mac.t3.codes")
        XCTAssertEqual(resolved.wsBaseURL, "wss://my-mac.t3.codes")
        XCTAssertEqual(resolved.credential, "PAIR12345")
        XCTAssertEqual(resolved.suggestedLabel, "MacBook")
    }

    func testPairingParserWrappedAppLink() throws {
        let inner = "https://app.t3.codes/pair?host=https%3A%2F%2Fdev-box.t3.codes&label=DevBox#token=CODE99"
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = inner.addingPercentEncoding(withAllowedCharacters: allowed)!
        let wrapped = "t3code://pair?pairingUrl=\(encoded)"
        let resolved = try PairingParser.parse(pairingInput: wrapped)
        XCTAssertEqual(resolved.httpBaseURL, "https://dev-box.t3.codes")
        XCTAssertEqual(resolved.wsBaseURL, "wss://dev-box.t3.codes")
        XCTAssertEqual(resolved.credential, "CODE99")
        XCTAssertEqual(resolved.suggestedLabel, "DevBox")
    }

    func testPairingParserDirectURLAndManual() throws {
        let direct = try PairingParser.parse(pairingInput: "https://box.t3.codes/#token=ABC")
        XCTAssertEqual(direct.httpBaseURL, "https://box.t3.codes")
        XCTAssertEqual(direct.credential, "ABC")

        let manual = try PairingParser.parseManual(host: "box.t3.codes", pairingCode: "XYZ")
        XCTAssertEqual(manual.httpBaseURL, "https://box.t3.codes")
        XCTAssertEqual(manual.wsBaseURL, "wss://box.t3.codes")
        XCTAssertEqual(manual.credential, "XYZ")
    }

    func testDPoPSignerCreatesValidES256JWTAndStripsQuery() throws {
        let signer = DPoPSigner()
        let jwt = try signer.createProof(
            method: "get",
            url: "https://box.t3.codes/api/orchestration/shell?omitIdleSubagents=1",
            accessToken: "tok_123"
        )
        let parts = jwt.split(separator: ".")
        XCTAssertEqual(parts.count, 3)

        let payloadData = try XCTUnwrap(base64URLDecode(String(parts[1])))
        let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: payloadData) as? [String: Any])
        XCTAssertEqual(payload["htm"] as? String, "GET")
        XCTAssertEqual(payload["htu"] as? String, "https://box.t3.codes/api/orchestration/shell")
        XCTAssertNotNil(payload["ath"] as? String)
        XCTAssertNotNil(payload["jti"] as? String)

        // Round-trip key persistence preserves thumbprint
        let restored = try DPoPSigner(rawRepresentation: signer.rawRepresentation)
        XCTAssertEqual(restored.thumbprint, signer.thumbprint)
    }

    func testThreadInboxBucketClassification() {
        let nowISO = T3DateParser.formatISO(Date())
        let futureISO = T3DateParser.formatISO(Date().addingTimeInterval(3600))

        let pending = makeShell(status: "waiting", pending: PendingRuntimeRequestSummary(id: "r1", kind: "command", createdAt: nowISO, blocking: true, userOnly: false))
        XCTAssertEqual(pending.inboxBucket, .needsYou)

        let running = makeShell(status: "running")
        XCTAssertEqual(running.inboxBucket, .running)

        let ready = makeShell(status: "completed")
        XCTAssertEqual(ready.inboxBucket, .ready)

        let snoozed = makeShell(status: "completed", snoozedUntil: futureISO)
        XCTAssertEqual(snoozed.inboxBucket, .snoozed)

        let settled = makeShell(status: "completed", settledOverride: "settled", settledAt: nowISO)
        XCTAssertEqual(settled.inboxBucket, .settled)
    }

    func testSnoozePresetsAreInFuture() {
        let now = Date()
        for preset in SnoozePreset.allCases {
            XCTAssertGreaterThan(preset.targetDate(from: now), now)
        }
    }

    func testFastISO8601ParserMatchesFoundation() throws {
        let samples = [
            "2026-12-06T12:34:56.789Z",
            "2026-12-06T12:34:56Z",
            "2024-02-29T23:59:59.500Z", // leap day
            "2026-01-01T00:00:00.001Z",
            "2026-12-06T14:34:56+02:00", // offset fallback
        ]
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let std = ISO8601DateFormatter()
        std.formatOptions = [.withInternetDateTime]

        for sample in samples {
            let expected = try XCTUnwrap(frac.date(from: sample) ?? std.date(from: sample))
            let actual = try XCTUnwrap(T3DateParser.parse(sample), "Failed to parse \(sample)")
            XCTAssertEqual(actual.timeIntervalSince1970, expected.timeIntervalSince1970, accuracy: 0.002, "Mismatch for \(sample)")
        }
    }

    func testLargeWatchThreadIndexingIsFast() {
        let base = Date()
        let shells = (0..<300).map { i in
            let ts = T3DateParser.formatISO(base.addingTimeInterval(Double(-i * 37)))
            return ThreadShell(
                id: "t-\(i)",
                projectId: "p-1",
                title: "Thread \(i)",
                status: i % 10 == 0 ? "running" : "completed",
                activeRunId: nil,
                activityRunStatus: nil,
                pendingRuntimeRequest: nil,
                latestVisibleMessage: nil,
                lastError: nil,
                updatedAt: ts,
                createdAt: ts,
                archivedAt: nil,
                settledOverride: nil,
                settledAt: nil,
                snoozedUntil: nil,
                pinnedAt: nil,
                deletedAt: nil,
                lineage: ThreadLineage(kind: "root", parentThreadId: nil),
                hasActionableProposedPlan: false
            )
        }

        let start = CFAbsoluteTimeGetCurrent()
        let threads = shells.map {
            WatchThread(environmentId: "env-1", environmentLabel: "Hub", projectTitle: "App", shell: $0, now: base)
        }.sorted { $0.updatedDate > $1.updatedDate }
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000

        XCTAssertEqual(threads.count, 300)
        XCTAssertEqual(threads.first?.threadId, "t-0")
        XCTAssertEqual(threads.last?.threadId, "t-299")
        XCTAssertLessThan(elapsedMs, 100, "Indexing 300 threads took \(elapsedMs)ms")
    }

    func testThreadDetailDecodesPolymorphicDynamicToolItems() throws {
        // Reproduces real T3 Code /bounded response where dynamic_tool.input is a JSON object, not a string.
        let json = """
        {
          "snapshotSequence": 42,
          "projection": {
            "runtimeRequests": [
              { "id": "req-1", "kind": "command", "status": "pending", "createdAt": "2026-12-06T12:00:00Z" }
            ],
            "messages": [
              { "id": "m1", "role": "user", "text": "Hello from Watch", "createdAt": "2026-12-06T12:00:00Z", "updatedAt": "2026-12-06T12:00:00Z" },
              { "id": "m2", "role": "assistant", "text": "Working on it now.", "createdAt": "2026-12-06T12:01:00Z", "updatedAt": "2026-12-06T12:01:00Z" }
            ],
            "turnItems": [
              { "id": "ti-1", "type": "dynamic_tool", "status": "completed", "toolName": "read_file", "input": { "path": "/tmp/foo" }, "output": { "ok": true } },
              { "id": "ti-2", "type": "approval_request", "status": "pending", "requestId": "req-1", "requestKind": "command", "prompt": "git push", "options": [{ "decision": "accept", "label": "Allow" }, { "decision": "decline", "label": "Deny" }] }
            ]
          }
        }
        """
        let decoded = try JSONDecoder().decode(ThreadDetailSnapshotResponse.self, from: Data(json.utf8))
        let detail = T3Client.extractDetail(from: decoded.projection)
        XCTAssertEqual(detail.latestMessages.count, 2)
        XCTAssertEqual(detail.latestMessages.last?.text, "Working on it now.")
        XCTAssertEqual(detail.pendingRequest?.requestId, "req-1")
    }

    func testCommandsIncludeRequiredFieldsAndRoundTripJSON() throws {
        let unsettle = T3Commands.unsettle(threadId: "t-1")
        XCTAssertEqual(unsettle["reason"] as? String, "user")

        let unsnooze = T3Commands.unsnooze(threadId: "t-1")
        XCTAssertEqual(unsnooze["reason"] as? String, "user")

        let reply = T3Commands.sendMessage(
            threadId: "t-1",
            text: "Hi",
            activeRunId: nil,
            modelSelection: ModelSelectionRecord(instanceId: "claude-code", provider: "claude", model: "claude-opus-4-6")
        )
        let encoded = try T3Commands.encodeToJSONString(reply)
        let decoded = try T3Commands.decodeFromJSONString(encoded)
        XCTAssertEqual(decoded["type"] as? String, "message.dispatch")
        XCTAssertEqual(decoded["text"] as? String, "Hi")
        let sel = try XCTUnwrap(decoded["modelSelection"] as? [String: Any])
        XCTAssertEqual(sel["model"] as? String, "claude-opus-4-6")
        XCTAssertEqual(sel["instanceId"] as? String, "claude-code")
    }

    func testActiveWorkExtractionAndModelParsing() throws {
        let json = """
        {
          "snapshotSequence": 55,
          "projection": {
            "runtimeRequests": [],
            "messages": [
              { "id": "m1", "role": "user", "text": "Fix sync" }
            ],
            "turnItems": [
              { "id": "r1", "type": "reasoning", "status": "in_progress", "text": "Inspecting WatchConnectivity relay", "streaming": true },
              { "id": "c1", "type": "command_execution", "status": "in_progress", "input": "xcodebuild test" }
            ]
          }
        }
        """
        let decoded = try JSONDecoder().decode(ThreadDetailSnapshotResponse.self, from: Data(json.utf8))
        let detail = T3Client.extractDetail(from: decoded.projection)
        XCTAssertEqual(detail.activeWork?.thinkingText, "Inspecting WatchConnectivity relay")
        XCTAssertEqual(detail.activeWork?.currentTool?.label, "xcodebuild test")
        XCTAssertEqual(detail.activeWork?.currentTool?.icon, "terminal")
        XCTAssertEqual(detail.activeWork?.currentTool?.isRunning, true)

        let configJson = """
        {
          "providers": [
            {
              "instanceId": "claude-code",
              "driver": "claude",
              "displayName": "Claude",
              "enabled": true,
              "models": [
                { "slug": "claude-opus-4-6", "name": "Claude Opus 4.6" }
              ]
            },
            {
              "instanceId": "disabled-one",
              "driver": "codex",
              "enabled": false,
              "models": [{ "slug": "gpt-5", "name": "GPT-5" }]
            }
          ]
        }
        """
        let models = T3Commands.parseAvailableModels(from: Data(configJson.utf8))
        XCTAssertEqual(models.count, 1)
        XCTAssertEqual(models.first?.slug, "claude-opus-4-6")
        XCTAssertEqual(models.first?.providerName, "Claude")
    }

    func testMarkdownParsingMonogramsAndModelNames() {
        let md = """
        ### Summary
        We noticed **two** gaps:
        1. **Focus duration**
        - Bullet item
        ```swift
        let x = 1
        ```
        """
        let blocks = MarkdownBlock.parse(md)
        XCTAssertEqual(blocks.count, 5)
        XCTAssertEqual(blocks[0], .heading(3, "Summary"))
        XCTAssertEqual(blocks[2], .numbered("1.", "**Focus duration**"))
        XCTAssertEqual(blocks[3], .bullet("Bullet item"))
        XCTAssertEqual(blocks[4], .code("let x = 1"))

        XCTAssertEqual(ProjectBadgeView.monogram(for: "ApiServer"), "AS")
        XCTAssertEqual(ProjectBadgeView.monogram(for: "wrist-threads"), "WT")
        XCTAssertEqual(ProjectBadgeView.monogram(for: "app"), "AP")
        XCTAssertEqual(ModelSelectionRecord.shortenModelSlug("gemini-2-5-pro"), "Gemini 2.5 Pro")
        XCTAssertEqual(ModelSelectionRecord.shortenModelSlug("claude-opus-4-6"), "Opus 4.6")
        XCTAssertEqual(ModelSelectionRecord.shortenModelSlug("claude-sonnet-4-6"), "Sonnet 4.6")
        XCTAssertEqual(ModelSelectionRecord.providerLabel(for: "claudeAgent"), "Claude")

        let waiting = ToolActivityFormatter.formatDynamicTool(
            toolName: "t3-code.t3_thread_wait",
            title: nil,
            status: "in_progress",
            toolIcon: nil
        )
        XCTAssertEqual(waiting.label, "Waiting for a thread")
        XCTAssertEqual(waiting.icon, "clock")

        let waited = ToolActivityFormatter.formatDynamicTool(
            toolName: "mcp__t3-code__t3_thread_wait",
            title: nil,
            status: "completed",
            toolIcon: nil
        )
        XCTAssertEqual(waited.label, "Waited for a thread")

        let skill = ToolActivityFormatter.formatDynamicTool(
            toolName: "mcp-tools.get_skill",
            title: nil,
            status: "in_progress",
            toolIcon: nil
        )
        XCTAssertEqual(skill.label, "Loading a skill")
    }

    // MARK: - Helpers

    private func makeShell(
        status: String,
        pending: PendingRuntimeRequestSummary? = nil,
        settledOverride: String? = nil,
        settledAt: String? = nil,
        snoozedUntil: String? = nil
    ) -> ThreadShell {
        let nowISO = T3DateParser.formatISO(Date())
        return ThreadShell(
            id: "t-1",
            projectId: "p-1",
            title: "Test",
            status: status,
            activeRunId: nil,
            activityRunStatus: nil,
            pendingRuntimeRequest: pending,
            latestVisibleMessage: nil,
            lastError: nil,
            updatedAt: nowISO,
            createdAt: nowISO,
            archivedAt: nil,
            settledOverride: settledOverride,
            settledAt: settledAt,
            snoozedUntil: snoozedUntil,
            pinnedAt: nil,
            deletedAt: nil,
            lineage: ThreadLineage(kind: "root", parentThreadId: nil),
            hasActionableProposedPlan: false
        )
    }

    private func base64URLDecode(_ input: String) -> Data? {
        var padded = input
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = padded.count % 4
        if remainder > 0 {
            padded += String(repeating: "=", count: 4 - remainder)
        }
        return Data(base64Encoded: padded)
    }
}
