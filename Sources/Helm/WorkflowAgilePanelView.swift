import SwiftUI

/// The agile panel of the Board tab: open release, sprint and step (`agile.mjs step` plus `git.release_branch_name`), or why that read failed.
struct WorkflowAgilePanelView: View {
    let agile: Result<CadenceAgile, CadenceLocator.Failure>

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            switch agile {
            case .failure(let problem):
                Text(problem.reason).kitType(.body).foregroundStyle(Ink.waiting)
            case .success(let found):
                ForEach(Array(found.display.enumerated()), id: \.offset) { _, line in
                    Text(line).kitType(.body).foregroundStyle(Ink.text)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
