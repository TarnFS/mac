/// Where the one sign-in is kept between launches.
public protocol CredentialStore: Sendable {
    func load() async throws -> SavedSignIn?
    /// Replaces what is saved.
    func save(_ signIn: SavedSignIn) async throws
    /// Succeeds when there is nothing to delete.
    func delete() async throws
}
