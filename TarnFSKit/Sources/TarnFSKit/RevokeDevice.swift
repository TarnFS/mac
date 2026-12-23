/// Revokes a device if that works within `limit`. Best effort: the person can also revoke it in the web app.
///
/// Runs even when the calling task is cancelled. A request that ignores its cancellation is left behind.
///
/// - Returns: Whether the server confirmed that the device is gone.
func revokeDevice(_ id: String, using api: DriveAPI, within limit: Duration) async -> Bool {
    let (done, finished) = AsyncStream.makeStream(of: Bool.self)
    let request = Task {
        switch try? await api.client.revokeDevice(path: .init(id: id)) {
        case .noContent?, .notFound?: finished.yield(true)
        default: finished.yield(false)
        }
        finished.finish()
    }
    let timer = Task {
        try? await Task.sleep(for: limit)
        finished.finish()
    }
    // In a task of its own: iterating a stream in a cancelled task ends at once.
    let revoked = await Task { await done.first { _ in true } ?? false }.value
    request.cancel()
    timer.cancel()
    return revoked
}
