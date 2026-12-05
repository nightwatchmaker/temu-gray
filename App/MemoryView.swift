import SwiftUI
import AvatarCore

struct MemoryView: View {
    @ObservedObject var controller: AvatarController
    @State private var facts: [MemoryFact] = []

    var body: some View {
        List {
            if facts.isEmpty {
                Text("Nothing remembered yet.")
                    .foregroundStyle(.secondary)
            }
            ForEach(facts, id: \.id) { fact in
                VStack(alignment: .leading, spacing: 4) {
                    Text(fact.text)
                    Text("\(fact.kind) · importance \(String(format: "%.2f", fact.importance)) · used \(fact.usedCount)×")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .swipeActions {
                    Button("Delete", role: .destructive) {
                        controller.deleteFact(fact)
                        reload()
                    }
                }
            }
        }
        .navigationTitle("Remembered")
        .onAppear(perform: reload)
    }

    private func reload() {
        facts = controller.memoryFacts()
    }
}
