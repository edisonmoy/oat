import OatCore
import SwiftUI

/// Everyone you've met with and the companies they're from, built from
/// meeting attendees. Picking one lists those meetings.
struct PeopleView: View {
    @EnvironmentObject private var env: AppEnvironment
    let onOpenMeeting: (Int64) -> Void

    @State private var tab = Tab.people
    @State private var query = ""
    @State private var people: [Person] = []
    @State private var companies: [Company] = []
    @State private var selectedPerson: Person.ID?
    @State private var selectedCompany: Company.ID?
    @State private var meetings: [MeetingSummary] = []

    enum Tab: String, CaseIterable { case people = "People", companies = "Companies" }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(8)
                TextField("Filter", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                if tab == .people {
                    List(people, selection: $selectedPerson) { person in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(person.name)
                            Text([person.company, "\(person.meetingCount) meetings"].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(person.id)
                    }
                } else {
                    List(filteredCompanies, selection: $selectedCompany) { company in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(company.domain)
                            Text("\(company.people.count) people · \(company.meetingCount) meetings")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(company.id)
                    }
                }
            }
            .frame(minWidth: 240, maxWidth: 320)

            List(meetings, id: \.id) { meeting in
                Button { onOpenMeeting(meeting.id) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(meeting.title)
                        HStack(spacing: 6) {
                            Text(meeting.startedAt, format: .dateTime.month().day().year())
                            if let open = meeting.openActionItems, open > 0 { Text("· \(open) open action items") }
                            if let sentiment = meeting.sentiment { Text("· " + InsightAnalyzer.label(for: sentiment)) }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
            }
            .overlay {
                if meetings.isEmpty {
                    ContentUnavailableView("Pick someone", systemImage: "person.2",
                                           description: Text("Their meetings show up here."))
                }
            }
        }
        .task { reload() }
        .onChange(of: query) { _, _ in reload() }
        .onChange(of: env.meetings.count) { _, _ in reload() }
        .onChange(of: selectedPerson) { _, id in
            guard let person = people.first(where: { $0.id == id }) else { return }
            meetings = (try? env.library.list(MeetingFilter(attendee: person.email ?? person.name, limit: 200))) ?? []
        }
        .onChange(of: selectedCompany) { _, id in
            guard let id else { return }
            meetings = (try? env.library.list(MeetingFilter(companyDomain: id, limit: 200))) ?? []
        }
        .onChange(of: tab) { _, _ in meetings = [] }
    }

    private var filteredCompanies: [Company] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return companies }
        return companies.filter { $0.domain.contains(q) || $0.people.contains { $0.lowercased().contains(q) } }
    }

    private func reload() {
        let q = query.trimmingCharacters(in: .whitespaces)
        people = (try? env.library.people(matching: q.isEmpty ? nil : q, limit: 500)) ?? []
        companies = (try? env.library.companies(limit: 500)) ?? []
    }
}
