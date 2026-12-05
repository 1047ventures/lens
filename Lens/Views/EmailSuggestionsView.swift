import SwiftUI

/// A short pointer to the Email page: how many emails need her, and a button there. The emails themselves
/// live in one place (Email); other screens only point at it.
struct EmailPointer: View {
    @EnvironmentObject private var gmail: GmailSync
    @EnvironmentObject private var navigator: Navigator
    // Observed so the count follows emails being filed.
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var deals: DealStore

    var body: some View {
        let box = gmail.inbox()
        let count = box.inquiries.count + box.waitingOnYou.count
        if count > 0 {
            Button {
                navigator.open(.email)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "envelope.badge").foregroundStyle(Theme.amber)
                    Text(text(inquiries: box.inquiries.count, waiting: box.waitingOnYou.count))
                        .font(Theme.font(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                    Text("Open Email").font(Theme.font(size: 13)).foregroundStyle(Theme.teal)
                    Spacer()
                }
                .padding(.horizontal, 16).padding(.vertical, 11)
                .background(Theme.amber.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func text(inquiries: Int, waiting: Int) -> String {
        var parts: [String] = []
        if inquiries > 0 { parts.append(inquiries == 1 ? "1 new inquiry" : "\(inquiries) new inquiries") }
        if waiting > 0 { parts.append(waiting == 1 ? "1 email waiting on you" : "\(waiting) emails waiting on you") }
        return parts.joined(separator: " and ")
    }
}

/// The Gmail conversations linked to a deal or project, newest first, each opening in Gmail.
struct EmailThreadsList: View {
    let threads: [EmailThread]
    /// On a project: take an email off because it isn't about this project. Lens learns from it.
    var onRemove: ((EmailThread) -> Void)? = nil
    @EnvironmentObject private var history: EmailHistory

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(threads) { thread in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(thread.subject.isEmpty ? "(no subject)" : thread.subject)
                            .font(Theme.font(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                            .lineLimit(2)
                        Spacer()
                        Text(thread.lastDate.formatted(.dateTime.month(.abbreviated).day()))
                            .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                    }
                    Text("\(thread.from) · \(thread.messageCount) message\(thread.messageCount == 1 ? "" : "s")")
                        .font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                    if let s = history.summary(for: thread.id) {
                        Text(s.summary).font(Theme.font(size: 12)).foregroundStyle(Theme.text2)
                            .fixedSize(horizontal: false, vertical: true)
                        ForEach(s.decisions.prefix(6), id: \.self) { d in
                            Text("• " + d).font(Theme.font(size: 12)).foregroundStyle(Theme.text3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else if !thread.snippet.isEmpty {
                        Text(thread.snippet).font(Theme.font(size: 12)).foregroundStyle(Theme.text3).lineLimit(2)
                    }
                    HStack(spacing: 14) {
                        if let url = URL(string: thread.link) {
                            Link("Open in Gmail ↗", destination: url).font(Theme.font(size: 12))
                        }
                        if let onRemove {
                            Button("Not this project") { onRemove(thread) }
                                .buttonStyle(.plain).font(Theme.font(size: 12)).foregroundStyle(Theme.muted)
                                .help("Take this email off. Lens won't put it here again.")
                        }
                    }
                }
            }
        }
    }
}

