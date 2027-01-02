import Foundation

/// Draft text stays in the view. Only an explicit action creates a search request.
public struct EmbyListing: Sendable {
    public struct Request: Sendable, Identifiable {
        public let id = UUID()
        public let term: String?
        public let offset: Int
    }

    public private(set) var pending: Request? = Request(term: nil, offset: 0)
    public private(set) var term: String?
    public private(set) var page: EmbyClient.Page?
    public private(set) var failure: EmbyFailure?
    private var original: EmbyClient.Page?

    public init() {}

    public mutating func submit(_ text: String) {
        let value = text.trimmed
        guard !value.isEmpty else { clear(); return }
        if term == nil { original = page }
        term = value
        page = nil
        refresh()
    }

    public mutating func clear() {
        guard term != nil else { return }
        term = nil
        page = original
        original = nil
        failure = nil
        pending = page == nil ? Request(term: nil, offset: 0) : nil
    }

    public mutating func refresh() {
        failure = nil
        pending = Request(term: term, offset: 0)
    }

    public mutating func more() {
        guard pending == nil, let offset = page?.nextOffset else { return }
        failure = nil
        pending = Request(term: term, offset: offset)
    }

    public mutating func finish(_ request: Request, result: Result<EmbyClient.Page, EmbyFailure>) {
        guard pending?.id == request.id else { return }
        pending = nil
        switch result {
        case .success(let response):
            let previous = request.offset == 0 ? [] : page?.items ?? []
            page = EmbyClient.Page(items: response.merging(into: previous), nextOffset: response.nextOffset)
        case .failure(let error):
            failure = error
        }
    }
}
