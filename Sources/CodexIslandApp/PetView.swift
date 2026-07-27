import AppKit
import SwiftUI
import CodexIslandCore

enum PetImageLoader {
    static func image(for state: PetState) -> NSImage? {
        let name = "\(state.assetName).png"
        if let url = Bundle.module.url(forResource: state.assetName, withExtension: "png", subdirectory: "zhumi"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        if let url = Bundle.main.resourceURL?
            .appendingPathComponent("zhumi", isDirectory: true)
            .appendingPathComponent(name),
           let image = NSImage(contentsOf: url) {
            return image
        }
        // Dev fallback: source tree next to executable workspace
        let candidates = [
            URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .appendingPathComponent("Resources/zhumi/\(name)"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Sources/CodexIslandApp/Resources/zhumi/\(name)"),
        ]
        for url in candidates {
            if let image = NSImage(contentsOf: url) { return image }
        }
        return nil
    }
}

struct PetView: View {
    let state: PetState

    var body: some View {
        Group {
            if let ns = PetImageLoader.image(for: state) {
                Image(nsImage: ns)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                ZStack {
                    Circle().fill(IslandTheme.lacquerMid)
                    Text(fallbackGlyph)
                        .font(.system(size: 28))
                }
            }
        }
    }

    private var fallbackGlyph: String {
        switch state {
        case .working: return "⚡"
        case .attention: return "🔔"
        case .waiting: return "⏳"
        case .idle: return "🐱"
        }
    }
}
