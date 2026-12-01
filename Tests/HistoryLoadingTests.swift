import Foundation

private final class MockServer {
    static let shared = MockServer()
    private let lock = NSLock()
    private var records: [[String: Any]] = []
    private var recordedQueries: [[String: String]] = []
    private var nextStatus = 200
    private var nextDelay: TimeInterval = 0

    func reset(count: Int = 75, oldMessageCount: Int = 0, messageText: String? = nil) {
        lock.lock()
        defer { lock.unlock() }
        let formatter = ISO8601DateFormatter()
        records = stride(from: count, through: 1, by: -1).map { id in
            let age: TimeInterval = id <= oldMessageCount ? 91 * 86_400 : Double(count - id)
            return ["id": id, "appid": id % 2 + 1, "title": "Message \(id)",
                    "message": messageText ?? "Body \(id)", "date": formatter.string(from: Date().addingTimeInterval(-age))]
        }
        recordedQueries = []
        nextStatus = 200
        nextDelay = 0
    }

    func configureNextMessageResponse(status: Int = 200, delay: TimeInterval = 0) {
        lock.lock()
        defer { lock.unlock() }
        nextStatus = status
        nextDelay = delay
    }

    func queries() -> [[String: String]] {
        lock.lock()
        defer { lock.unlock() }
        return recordedQueries
    }

    func response(for url: URL) -> (Int, Data, TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        guard url.lastPathComponent == "message" else {
            return (200, Data("[]".utf8), 0)
        }
        let query = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        recordedQueries.append(query)
        let status = nextStatus
        let delay = nextDelay
        nextStatus = 200
        nextDelay = 0
        guard status == 200 else { return (status, Data("Mock failure".utf8), delay) }
        let limit = Int(query["limit"] ?? "50")!
        let since = query["since"].flatMap(Int.init)
        let available = records.filter { record in since.map { (record["id"] as! Int) < $0 } ?? true }
        let page = Array(available.prefix(limit))
        var paging: [String: Any] = [:]
        if available.count > page.count, let last = page.last?["id"] as? Int {
            paging["next"] = "/message?limit=\(limit)&since=\(last)"
        }
        let data = try! JSONSerialization.data(withJSONObject: ["messages": page, "paging": paging])
        return (status, data, delay)
    }
}

private final class MockURLProtocol: URLProtocol {
    private var responseTask: Task<Void, Never>?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let (status, data, delay) = MockServer.shared.response(for: url)
        responseTask = Task {
            do {
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                try Task.checkCancellation()
                let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch {}
        }
    }

    override func stopLoading() { responseTask?.cancel() }
}

@main
private struct HistoryLoadingTests {
    private static let settingsSuite = "Gotify-Swift.HistoryLoadingTests.\(UUID())"

    @MainActor
    static func makeViewModel() -> MainViewModel {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let settings = AppSettings(defaults: UserDefaults(suiteName: settingsSuite)!)
        let viewModel = MainViewModel(
            apiService: GotifyAPIService(session: URLSession(configuration: configuration)),
            settings: settings
        )
        viewModel.serverURL = "https://history-tests.invalid"
        viewModel.clientToken = "test-token"
        return viewModel
    }

    @MainActor
    static func waitUntil(_ condition: () -> Bool, _ description: String) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        fatalError("Timed out: \(description)")
    }

    @MainActor
    static func waitForIdle(_ viewModel: MainViewModel) async throws {
        try await waitUntil({ !viewModel.isRefreshing && !viewModel.isLoadingMore }, "history loading")
    }

    @MainActor
    static func main() async throws {
        defer { UserDefaults(suiteName: settingsSuite)?.removePersistentDomain(forName: settingsSuite) }
        let server = MockServer.shared
        server.reset()
        let viewModel = makeViewModel()
        viewModel.mainWindowDidOpen()
        try await waitForIdle(viewModel)
        precondition(viewModel.messages.count == 30)
        precondition(viewModel.messages.allSatisfy { $0.markdownPreview != nil })
        precondition(server.queries().count == 1 && server.queries()[0]["limit"] == "30")
        precondition(server.queries()[0]["since"] == nil)
        viewModel.loadMoreMessages()
        viewModel.loadMoreMessages()
        try await waitForIdle(viewModel)
        precondition(viewModel.messages.count == 60 && server.queries().count == 2)
        precondition(server.queries()[1]["since"] == "46")
        viewModel.loadMoreMessages()
        try await waitForIdle(viewModel)
        precondition(viewModel.messages.count == 75 && !viewModel.hasMoreMessages)
        precondition(Set(viewModel.messages.map(\.id)).count == 75)
        viewModel.loadMoreMessages()
        precondition(server.queries().count == 3)
        print("PASS: initial 30, next 30, final partial page, duplicate request guard, end of history")

        viewModel.mainWindowWillClose()
        precondition(!viewModel.isMainWindowOpen && !viewModel.hasMoreMessages)
        precondition(viewModel.messages.count == 5 && viewModel.recentStatusBarMessages.count == 5)
        precondition(viewModel.messages.capacity < 30)
        viewModel.loadMoreMessages()
        precondition(server.queries().count == 3)
        viewModel.mainWindowDidOpen()
        try await waitForIdle(viewModel)
        precondition(viewModel.messages.count == 30 && server.queries().last?["since"] == nil)
        print("PASS: close releases history, retains 5 menu messages, reopen starts from first page")

        server.configureNextMessageResponse(delay: 0.25)
        let beforeClose = server.queries().count
        viewModel.loadMoreMessages()
        try await waitUntil({ server.queries().count > beforeClose }, "delayed page request")
        viewModel.mainWindowWillClose()
        try await Task.sleep(nanoseconds: 350_000_000)
        precondition(viewModel.messages.count == 5 && !viewModel.isLoadingMore)
        viewModel.mainWindowDidOpen()
        try await waitForIdle(viewModel)
        precondition(viewModel.messages.count == 30)
        print("PASS: close cancels in-flight request and prevents late history restoration")

        server.configureNextMessageResponse(status: 500)
        viewModel.loadMoreMessages()
        try await waitForIdle(viewModel)
        precondition(viewModel.historyLoadError && viewModel.hasMoreMessages && viewModel.messages.count == 30)
        let failedCursor = server.queries().last?["since"]
        viewModel.loadMoreMessages()
        try await waitForIdle(viewModel)
        precondition(!viewModel.historyLoadError && viewModel.messages.count == 60)
        precondition(server.queries().last?["since"] == failedCursor)
        print("PASS: failed page retains data and retries the same cursor")
        viewModel.mainWindowWillClose()

        server.reset(count: 140, oldMessageCount: 10)
        let filtered = makeViewModel()
        filtered.mainWindowDidOpen()
        try await waitForIdle(filtered)
        filtered.selectSidebarApp(1)
        try await waitForIdle(filtered)
        precondition(filtered.filteredMessages.count == 30)
        precondition(filtered.filteredMessages.allSatisfy { $0.appID == 1 })
        filtered.loadMoreMessages()
        try await waitForIdle(filtered)
        precondition(filtered.filteredMessages.count == 60 && filtered.hasMoreMessages)
        filtered.loadMoreMessages()
        try await waitForIdle(filtered)
        precondition(filtered.filteredMessages.count == 65 && !filtered.hasMoreMessages)
        precondition(filtered.filteredMessages.allSatisfy { $0.id > 10 })
        precondition(server.queries().allSatisfy { Int($0["limit"]!)! <= 30 })
        print("PASS: application filter pages matching messages and stops at 90 days")

        server.configureNextMessageResponse(delay: 0.25)
        let beforeSwitch = server.queries().count
        filtered.selectSidebarApp(2)
        try await waitUntil({ server.queries().count > beforeSwitch }, "delayed application request")
        filtered.selectSidebarApp(MainViewModel.allAppsSelectionID)
        try await waitForIdle(filtered)
        try await Task.sleep(nanoseconds: 350_000_000)
        precondition(filtered.messages.count == 30 && filtered.messages.last?.id == 111)
        precondition(filtered.selectedAppID == MainViewModel.allAppsSelectionID)
        print("PASS: rapid application switching discards cancelled results")

        server.reset(count: 0)
        filtered.refreshMessages()
        try await waitForIdle(filtered)
        precondition(filtered.messages.isEmpty && !filtered.hasMoreMessages)
        print("PASS: refresh removes messages deleted on server and handles empty history")
        filtered.mainWindowWillClose()

        server.reset(count: 23)
        let background = makeViewModel()
        background.refreshMessages()
        try await waitForIdle(background)
        precondition(background.statusBarMessageCount == 5)
        precondition(!background.isMainWindowOpen && background.messages.count == 5)
        precondition(server.queries().first?["limit"] == "5")

        background.setStatusBarMessageCount(10)
        try await waitForIdle(background)
        precondition(background.recentStatusBarMessages.map(\.id) == Array((14...23).reversed()))
        precondition(server.queries().last?["limit"] == "10")
        precondition(makeViewModel().statusBarMessageCount == 10)

        let requestsBeforeDecrease = server.queries().count
        background.setStatusBarMessageCount(11)
        background.setStatusBarMessageCount(4)
        precondition(background.statusBarMessageCount == 10)
        background.setStatusBarMessageCount(5)
        precondition(background.messages.count == 5 && background.recentStatusBarMessages.count == 5)
        precondition(server.queries().count == requestsBeforeDecrease)
        background.mainWindowDidOpen()
        try await waitForIdle(background)
        background.setStatusBarMessageCount(7)
        precondition(background.messages.count == 23 && background.recentStatusBarMessages.count == 7)
        background.setStatusBarMessageCount(5)
        print("PASS: menu bar count defaults to 5, persists changes, and bounds only the background snapshot")

        background.selectSidebarApp(1)
        try await waitForIdle(background)
        background.setStatusBarMessageCount(10)
        let expectedRecentIDs = Array((14...23).reversed())
        try await waitUntil({ background.recentStatusBarMessages.map(\.id) == expectedRecentIDs }, "menu bar backfill")
        precondition(background.selectedAppID == 1 && !background.isRefreshing)
        background.setStatusBarMessageCount(5)
        print("PASS: increasing the menu bar count backfills recent messages while preserving the sidebar filter")

        server.reset(count: 90, messageText: "**Bold** [link](https://example.com) and text that wraps when the window gets narrower.\n" + Array(repeating: "A full line of notification text for native row sizing.", count: 12).joined(separator: "\n"))
        let native = makeViewModel()
        native.mainWindowDidOpen()
        try await waitForIdle(native)
        try await runNativeMessageListTests(native)

        server.reset(count: 300, messageText: "**Bold** [link](https://example.com)\n" + Array(repeating: "Long notification text that wraps when the window gets narrower.", count: 12).joined(separator: "\n"))
        let longHistory = makeViewModel()
        longHistory.mainWindowDidOpen()
        try await waitForIdle(longHistory)
        while longHistory.hasMoreMessages {
            longHistory.loadMoreMessages()
            try await waitForIdle(longHistory)
        }
        try await runMessageCacheTests(longHistory)
        longHistory.mainWindowWillClose()
        try await runImageMemoryTests()
    }
}
