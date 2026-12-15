import SwiftUI
import PhotosUI
import Supabase

private struct Visitor: Identifiable, Hashable {
    let id: UUID
    let userId: UUID
    let displayName: String?
    let visitedAt: Date
    let notes: String?
}

// Visits here are logged only as a side effect of checking in to a match
// played at this ground (see the `log_ground_visit_after_match_attendance`
// trigger) -- this panel is read-only / photos-only, with no way to create a
// standalone visit. Check in via the match view instead.
struct GroundCheckInPanel: View {
    let groundId: UUID

    @EnvironmentObject private var auth: AuthViewModel

    @State private var visitors: [Visitor] = []
    @State private var myVisitId: UUID?
    @State private var isLoading = true
    @State private var realtimeTask: Task<Void, Never>?
    @State private var channel: RealtimeChannelV2?

    @State private var photoURLs: [String] = []
    @State private var myPhotoURLs: [String] = []
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var isUploadingPhoto = false
    @State private var photoError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Visitors").font(.headline)
                Text("Updates live as fans check in").font(.caption).foregroundStyle(.secondary)
            }

            if auth.isSignedIn, myVisitId != nil {
                Text("✓ You checked in to a game played here").font(.subheadline).foregroundStyle(.secondary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Photos").font(.headline)
                        Text("Shared by fans who've been here").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if auth.isSignedIn, myVisitId != nil {
                        PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                            Label("Add photo", systemImage: "camera")
                                .font(.subheadline)
                        }
                        .disabled(isUploadingPhoto)
                    }
                }

                if isUploadingPhoto {
                    ProgressView("Uploading…")
                }

                if let photoError {
                    Text(photoError).font(.caption).foregroundStyle(.red)
                }

                if photoURLs.isEmpty {
                    Text("No photos yet — be the first to add one!").foregroundStyle(.secondary)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(photoURLs, id: \.self) { urlString in
                                AsyncImage(url: URL(string: urlString)) { phase in
                                    switch phase {
                                    case .success(let image):
                                        image.resizable().scaledToFill()
                                    case .failure:
                                        Color.gray.opacity(0.2)
                                    default:
                                        ProgressView()
                                    }
                                }
                                .frame(width: 120, height: 90)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .clipped()
                            }
                        }
                    }
                }
            }

            if isLoading {
                ProgressView()
            } else if visitors.isEmpty {
                Text("No check-ins yet — be the first!").foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(visitors) { visitor in
                        HStack(alignment: .top, spacing: 8) {
                            Circle().fill(Color.brandGreenLight).frame(width: 8, height: 8).padding(.top, 5)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    if visitor.userId == auth.userId {
                                        Text(visitor.displayName ?? "A fan")
                                    } else {
                                        NavigationLink(value: FriendProfileRoute(id: visitor.userId)) {
                                            Text(visitor.displayName ?? "A fan")
                                        }
                                    }
                                    Text("· \(Formatting.shortDate(visitor.visitedAt))")
                                        .foregroundStyle(.secondary)
                                }
                                .font(.subheadline)
                                if let notes = visitor.notes, !notes.isEmpty {
                                    Text("\"\(notes)\"").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            if visitor.userId == auth.userId {
                                Spacer()
                                Text("YOU").font(.caption2.bold()).foregroundStyle(.brandGold)
                            }
                        }
                    }
                }
            }
        }
        .padding()
        .gaelCard(cornerRadius: 14)
        .task { await start() }
        .onDisappear { stop() }
        .onChange(of: selectedPhotoItem) { newItem in
            guard let newItem else { return }
            Task { await addPhoto(from: newItem) }
        }
    }

    private func start() async {
        guard auth.isSignedIn else {
            visitors = []
            myVisitId = nil
            photoURLs = []
            myPhotoURLs = []
            isLoading = false
            return
        }
        await loadVisitors()
        isLoading = false
        subscribeToRealtime()
    }

    private func stop() {
        realtimeTask?.cancel()
        Task { await channel?.unsubscribe() }
    }

    private func subscribeToRealtime() {
        let ch = Supa.client.realtimeV2.channel("ground-visits-\(groundId.uuidString)")
        let changes = ch.postgresChange(
            AnyAction.self,
            schema: "public",
            table: "user_visits",
            filter: "ground_id=eq.\(groundId.uuidString)"
        )
        channel = ch

        realtimeTask = Task {
            await ch.subscribe()
            for await _ in changes {
                await loadVisitors()
            }
        }
    }

    private func loadVisitors() async {
        do {
            let rows: [UserVisit] = try await Supa.client
                .from("user_visits")
                .select()
                .eq("ground_id", value: groundId)
                .order("visited_at", ascending: false)
                .limit(25)
                .execute()
                .value

            let userIds = Array(Set(rows.map(\.userId)))
            let profiles: [UserProfile] = userIds.isEmpty ? [] : try await Supa.client
                .from("user_profiles").select().in("id", values: userIds).execute().value
            let nameById = Dictionary(uniqueKeysWithValues: profiles.map { ($0.id, $0.displayName) })

            visitors = rows.map {
                Visitor(id: $0.id, userId: $0.userId, displayName: nameById[$0.userId] ?? nil, visitedAt: $0.visitedAt, notes: $0.notes)
            }
            myVisitId = rows.first { $0.userId == auth.userId }?.id
            myPhotoURLs = rows.first { $0.userId == auth.userId }?.photoUrls ?? []
            photoURLs = rows.flatMap(\.photoUrls)
        } catch {
            print("loadVisitors failed: \(error)")
        }
    }

    private func addPhoto(from item: PhotosPickerItem) async {
        // Only attaches to an existing visit (created by checking in to a
        // match here) -- no standalone `user_visits` row gets created from
        // this view, so this guard clause is the only gate on a new check-in.
        guard let userId = auth.userId, let myVisitId else { return }
        isUploadingPhoto = true
        photoError = nil
        defer {
            isUploadingPhoto = false
            selectedPhotoItem = nil
        }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                photoError = "Couldn't load that photo — try another."
                return
            }
            let url = try await GroundPhotoService.upload(rawImageData: data, userId: userId, groundId: groundId)

            try await Supa.client
                .from("user_visits")
                .update(UserVisitPhotoUpdate(photoUrls: myPhotoURLs + [url]))
                .eq("id", value: myVisitId)
                .execute()
            await loadVisitors()
        } catch {
            photoError = "Upload failed — please try again."
            print("addPhoto failed: \(error)")
        }
    }
}
