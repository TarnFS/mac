import TarnFSKit

/// A store in memory, which can be told to fail.
actor MemoryStore: CredentialStore {
    struct Failure: Error {}

    private(set) var saved: SavedSignIn?
    private(set) var saveAttempts = 0
    private var failsSaving = false
    private var failsDeleting = false

    init(_ saved: SavedSignIn? = nil) {
        self.saved = saved
    }

    func fail(saving: Bool = false, deleting: Bool = false) {
        failsSaving = saving
        failsDeleting = deleting
    }

    func load() throws -> SavedSignIn? {
        saved
    }

    func save(_ signIn: SavedSignIn) throws {
        saveAttempts += 1
        guard !failsSaving else { throw Failure() }
        saved = signIn
    }

    func delete() throws {
        guard !failsDeleting else { throw Failure() }
        saved = nil
    }
}
