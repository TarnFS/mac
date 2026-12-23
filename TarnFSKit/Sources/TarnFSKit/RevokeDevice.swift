/// Revokes a device if that works within `limit`. Best effort: the person can also revoke it in the web app.
///
/// Runs even when the calling task is cancelled. A request that ignores its cancellation is left behind.
func revokeDevice(_ id: String, using api: DriveAPI, within limit: Duration) async {
    let (done, finished) = AsyncStream.makeStream(of: Void.self)
    let request = Task {
        _ = try? await api.client.revokeDevice(path: .init(id: id))
        finished.finish()
    }
    let timer = Task {
        try? await Task.sleep(for: limit)
        finished.finish()
    }
    // In a task of its own: iterating a stream in a cancelled task ends at once.
    await Task { for await _ in done {} }.value
    request.cancel()
    timer.cancel()
}
