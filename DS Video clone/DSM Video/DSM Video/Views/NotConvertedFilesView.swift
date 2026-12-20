#if !os(tvOS)
import SwiftUI

struct NotConvertedFilesRow: View {
  @Environment(AppState.self) private var appState
  @State private var count = 0

  var body: some View {
    Group {
      if count > 0 {
        NavigationLink {
          NotConvertedFilesView()
        } label: {
          LabeledContent {
            Text(count, format: .number)
          } label: {
            Label(NotConvertedText.title, systemImage: "film.stack")
          }
        }
        .accessibilityIdentifier("settings.notConverted")
      }
    }
    .task(id: appState.baseURL) { await load() }
  }

  private func load() async {
    guard !appState.isDemoMode, !appState.baseURL.isEmpty else {
      count = 0
      return
    }
    count = (try? await appState.api.normalizeStatus())?.retired?.count ?? 0
  }
}

struct NotConvertedFilesView: View {
  @Environment(AppState.self) private var appState
  @State private var groups: [NotConvertedGroup] = []
  @State private var isLoading = true
  @State private var loadError: String?

  var body: some View {
    List {
      if !groups.isEmpty {
        Section {
          Text(NotConvertedText.intro)
            .foregroundStyle(.secondary)
        }
      }
      ForEach(groups) { group in
        Section {
          ForEach(group.files) { file in
            Text(file.fileName)
              .textSelection(.enabled)
          }
        } header: {
          Text(group.reason.title)
        } footer: {
          Text(group.reason.explanation)
        }
      }
    }
    .overlay {
      if let loadError {
        ContentUnavailableView {
          Label(NotConvertedText.loadFailed, systemImage: "exclamationmark.triangle")
        } description: {
          Text(loadError)
        } actions: {
          Button(NotConvertedText.retry) { Task { await load() } }
        }
      } else if isLoading && groups.isEmpty {
        ProgressView()
      }
    }
    .navigationTitle(NotConvertedText.title)
    .task { await load() }
    .refreshable { await load() }
  }

  private func load() async {
    isLoading = true
    defer { isLoading = false }
    do {
      let status = try await appState.api.normalizeStatus()
      groups = NotConvertedGroup.groups(from: status.retired ?? [])
      loadError = nil
    } catch is CancellationError {
      return
    } catch {
      groups = []
      loadError = error.localizedDescription
    }
  }
}
#endif
