import ImportPlan
import SwiftUI

extension View {
    /// A large title that becomes a small one when the person's text size would cut it. A long title is always small.
    func fittingTitle(_ title: String, isLong: Bool = false) -> some View { modifier(FittingTitle(title: title, isLong: isLong)) }
}

private struct FittingTitle: ViewModifier {
    @Environment(\.dynamicTypeSize) private var size
    let title: String
    let isLong: Bool

    func body(content: Content) -> some View {
        content.navigationTitle(title).navigationBarTitleDisplayMode(isLong || size.isAccessibilitySize ? .inline : .large)
    }
}

/// The buttons at the bottom of a screen.
struct ActionBar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 4) { content }
            .frame(maxWidth: 480)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(.bar)
    }
}

struct MainButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    init(_ title: LocalizedStringKey, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title).fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .tint(Color("Button"))
    }
}

struct QuietButton: View {
    let title: LocalizedStringKey
    var role: ButtonRole?
    let action: () -> Void

    init(_ title: LocalizedStringKey, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.title = title
        self.role = role
        self.action = action
    }

    var body: some View {
        Button(role: role, action: action) {
            Text(title).frame(maxWidth: .infinity, minHeight: 44)
        }
    }
}

extension Month {
    /// Such as "May 2026".
    var name: String {
        let calendar = Calendar(identifier: .gregorian)
        guard let date = calendar.date(from: DateComponents(year: year, month: month)) else { return "\(year)-\(month)" }
        return date.formatted(.dateTime.month(.wide).year())
    }
}

/// A name with an exact count.
struct CountRow: View {
    let name: String
    let count: Int
    var note: String?

    var body: some View {
        LabeledContent {
            Text(count, format: .number).monospacedDigit()
        } label: {
            Text(name)
            if let note { Text(note) }
        }
    }
}

struct ProgressRow: View {
    let fraction: Double
    let text: Text

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ProgressView(value: min(1, max(0, fraction)))
            HStack {
                text
                Spacer()
                Text(fraction, format: .percent.precision(.fractionLength(0))).accessibilityHidden(true)
            }
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
    }
}

/// The button that takes back every import, with its question.
struct RemoveButton: View {
    @Environment(ImportModel.self) private var model
    @State private var isAsking = false

    var body: some View {
        QuietButton("Remove Everything Imported", role: .destructive) { isAsking = true }
            .confirmationDialog("Remove everything this app has written to Health?", isPresented: $isAsking, titleVisibility: .visible) {
                Button("Remove from Health", role: .destructive) { model.removeEverything() }
            } message: {
                Text("Records of other apps and devices stay.")
            }
    }
}
