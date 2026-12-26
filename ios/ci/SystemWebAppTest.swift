import Foundation

@main
struct SystemWebAppTest {
    static func main() {
        var gate = XGSystemWebAppLaunch()
        let root = "https://xerogram.me/botfather/"
        let fragment = "#tgWebAppData=test%3D1&tgWebAppPlatform=ios"
        let launch = URL(string: root + fragment)!
        let second = "https://xerogram.me/apps/market/"
        let market = URL(string: second + fragment)!
        func consume(_ url: URL, main: Bool = true, initial: Bool = true, method: String = "GET") -> Bool {
            return gate.consume(url, mainFrame: main, initial: initial, method: method)
        }

        precondition(!gate.prepare(launch, registered: nil))
        precondition(!gate.prepare(launch, registered: second))
        precondition(gate.prepare(launch, registered: root))
        precondition(consume(launch))
        precondition(!consume(launch))
        precondition(gate.prepare(market, registered: second))
        precondition(consume(market))
        for raw in [
            "http://xerogram.me/botfather/", "https://xerogram.me.example/botfather/",
            "https://xerogram.me@other.example/botfather/", root + "?next=other",
            "https://xerogram.me:443/botfather/", "https://xerogram.me/bot%66ather/",
            root + "other", root + "../", root + "%E2%98%83", root + "%0a", root + String(repeating: "a", count: 100000)
        ] {
            precondition(!gate.prepare(URL(string: raw + fragment)!, registered: root))
        }
        for bad in ["", "#tgWebAppData=", "#tgWebAppData=&foo=1", "#abc"] {
            precondition(!gate.prepare(URL(string: root + bad)!, registered: root))
        }
        for raw in ["http://xerogram.me/app/", "https://user@xerogram.me/app/", root + "?x=1", root + "%20"] {
            precondition(!XGSystemWebAppLaunch.matches(raw, registered: raw))
        }
        precondition(gate.prepare(launch, registered: root))
        precondition(!consume(launch, main: false))
        precondition(!consume(launch))
        precondition(gate.prepare(launch, registered: root))
        precondition(!consume(launch, initial: false))
        precondition(gate.prepare(launch, registered: root))
        precondition(!consume(launch, method: "POST"))
        precondition(gate.prepare(launch, registered: root))
        precondition(!consume(market))
        precondition(!consume(launch))
        precondition(gate.prepare(launch, registered: root))
        precondition(!consume(URL(string: root + fragment + "2")!))
        precondition(gate.prepare(launch, registered: root))
        precondition(!gate.prepare(launch, registered: nil))
        precondition(!consume(launch))
    }
}
