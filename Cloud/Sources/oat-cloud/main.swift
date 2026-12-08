// oat-cloud: Oat's optional sync, share-link and remote MCP service.
//
//   OAT_CLOUD_TOKEN=$(openssl rand -hex 24) OAT_PUBLIC_URL=https://oat.example.com oat-cloud
//
// Environment:
//   OAT_CLOUD_TOKEN  bearer token for the API and /mcp (required, 16+ characters)
//   OAT_PUBLIC_URL   base URL for share links (default http://localhost:$PORT)
//   OAT_DATA         data directory (default ./data)
//   HOST, PORT       where to listen (default 0.0.0.0:8787)

import Foundation
import Hummingbird
import OatCloud
import OatCore

do {
    let config = try CloudConfig.fromEnvironment()
    let app = try await CloudApp(config: config)
    let banner = "oat-cloud listening on \(config.host):\(config.port), data in \(config.dataDirectory.path)\n"
    FileHandle.standardError.write(Data(banner.utf8))
    try await app.application().runService()
} catch {
    FileHandle.standardError.write(Data("oat-cloud: \((error as? LocalizedError)?.errorDescription ?? "\(error)")\n".utf8))
    exit(1)
}
