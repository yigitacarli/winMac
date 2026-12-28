/// Caches a client only while service queries succeed. Empty results are valid.
struct MouseServiceClientCache<Client> {
    private var client: Client?

    mutating func reset() { client = nil }

    mutating func query<Result>(create: () -> Client?, list: (Client) -> Result?) -> Result? {
        guard let active = client ?? create() else { return nil }
        client = active
        guard let result = list(active) else { client = nil; return nil }
        return result
    }
}
