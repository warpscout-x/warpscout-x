import SwiftUI

struct AboutView: View {
    private let website = URL(string: "https://warpscout-x.github.io/")!

    var body: some View {
        Form {
            Section {
                Text("Tests Cloudflare WARP endpoints over AmneziaWG and exports profiles for compatible VPN clients.")
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                   let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                    LabeledContent("Version", value: "\(version) (build \(build))")
                }
            }
            Section {
                Link("WarpScout-X website", destination: website)
            }
        }
        .navigationTitle("About WarpScout-X")
        .navigationBarTitleDisplayMode(.inline)
    }
}
