import SwiftUI

struct ContentView: View {
    @State private var count = 0

    var body: some View {
        VStack(spacing: 20) {
            Text("Hello!")
                .font(.largeTitle.bold())
            Text("Macなしで作った\nはじめてのiPhoneアプリ")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("タップ: \(count)") {
                count += 1
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
    }
}
