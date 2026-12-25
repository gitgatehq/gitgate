import Foundation
import os

enum HTTP {
    static func session() -> URLSession {
        let settings = URLSessionConfiguration.ephemeral
        settings.urlCredentialStorage = nil
        settings.httpCookieStorage = nil
        settings.urlCache = nil
        return URLSession(configuration: settings, delegate: NoRedirect(), delegateQueue: nil)
    }

    // The Git transport runs synchronously outside the desktop application.
    static func send(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        let session = session()
        defer { session.invalidateAndCancel() }
        let done = DispatchSemaphore(value: 0)
        let result = OSAllocatedUnfairLock<(Data?, HTTPURLResponse?)>(initialState: (nil, nil))
        session.dataTask(with: request) { data, response, _ in
            result.withLock { $0 = (data, response as? HTTPURLResponse) }
            done.signal()
        }.resume()
        done.wait()
        let (data, response) = result.withLock { $0 }
        guard let response, let data else { throw GateError("Serveur Git inaccessible.") }
        return (data, response)
    }
}
