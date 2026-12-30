import Foundation
import SwiftUI
import UIKit

@MainActor
final class AppStore: ObservableObject {
    @Published var activeProfileId: String
    @Published var profiles: [ModelProfile]
    @Published var settings: AppSettings
    @Published var history: [TranslationItem]
    @Published var favorites: [TranslationItem]
    @Published var customBackgroundImage: UIImage?

    private let stateURL: URL
    private let bgImageURL: URL

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.stateURL = docs.appendingPathComponent("lingua_live_state_v1.json")
        self.bgImageURL = docs.appendingPathComponent("custom_chat_bg.jpg")

        if let data = try? Data(contentsOf: stateURL),
           let decoded = try? JSONDecoder().decode(PersistedState.self, from: data) {
            self.profiles = decoded.profiles.isEmpty ? ModelProfile.defaultProfiles : decoded.profiles
            self.activeProfileId = decoded.activeProfileId
            var loadedSettings = decoded.settings
            // Auto-migrate v1.0 slow defaults to v1.1 low-latency defaults
            if loadedSettings.silenceMs == 750 && loadedSettings.maxChunkSec == 9.0 {
                loadedSettings.silenceMs = 450
                loadedSettings.maxChunkSec = 5.0
            }
            self.settings = loadedSettings
            self.history = decoded.history
            self.favorites = decoded.favorites
        } else {
            self.profiles = ModelProfile.defaultProfiles
            self.activeProfileId = ModelProfile.defaultProfiles.first?.id ?? "gemini-35-lite"
            self.settings = AppSettings()
            self.history = []
            self.favorites = []
        }

        if !self.profiles.contains(where: { $0.id == self.activeProfileId }) {
            self.activeProfileId = self.profiles.first?.id ?? "gemini-35-lite"
        }

        if let bgData = try? Data(contentsOf: bgImageURL),
           let img = UIImage(data: bgData) {
            self.customBackgroundImage = img
        }
    }

    var activeProfile: ModelProfile {
        profiles.first(where: { $0.id == activeProfileId })
            ?? profiles.first
            ?? ModelProfile.defaultProfiles[0]
    }

    var isLightTheme: Bool {
        settings.bgType == .white
    }

    var hasCustomBackground: Bool {
        if settings.bgType == .none || settings.bgType == .white { return false }
        if settings.bgType == .custom { return customBackgroundImage != nil }
        return true
    }

    func save() {
        let state = PersistedState(
            activeProfileId: activeProfileId,
            profiles: profiles,
            settings: settings,
            history: history,
            favorites: favorites
        )
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: stateURL, options: .atomic)
        }
    }

    func selectProfile(_ id: String) {
        guard profiles.contains(where: { $0.id == id }) else { return }
        activeProfileId = id
        save()
    }

    func upsertProfile(_ profile: ModelProfile) {
        if let idx = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[idx] = profile
        } else {
            profiles.append(profile)
        }
        activeProfileId = profile.id
        save()
    }

    func deleteProfile(_ id: String) {
        guard profiles.count > 1 else { return }
        profiles.removeAll { $0.id == id }
        if activeProfileId == id {
            activeProfileId = profiles.first?.id ?? ""
        }
        save()
    }

    func addHistory(_ item: TranslationItem) {
        var clean = item
        clean.pending = false
        history.removeAll { $0.id == clean.id }
        history.insert(clean, at: 0)
        if history.count > 120 {
            history = Array(history.prefix(120))
        }
        save()
    }

    func isFavorite(_ item: TranslationItem) -> Bool {
        favorites.contains {
            $0.sourceText == item.sourceText && $0.primaryTranslation == item.primaryTranslation
        }
    }

    @discardableResult
    func toggleFavorite(_ item: TranslationItem) -> Bool {
        if let idx = favorites.firstIndex(where: {
            $0.sourceText == item.sourceText && $0.primaryTranslation == item.primaryTranslation
        }) {
            favorites.remove(at: idx)
            save()
            return false
        } else {
            var clean = item
            clean.pending = false
            favorites.insert(clean, at: 0)
            if favorites.count > 200 {
                favorites = Array(favorites.prefix(200))
            }
            save()
            return true
        }
    }

    func clearHistory() {
        history.removeAll()
        save()
    }

    func clearFavorites() {
        favorites.removeAll()
        save()
    }

    func saveCustomBackground(data: Data) -> Bool {
        guard let original = UIImage(data: data) else { return false }
        let resized = resizeImage(original, maxEdge: 1440)
        guard let jpeg = resized.jpegData(compressionQuality: 0.82) else { return false }
        do {
            try jpeg.write(to: bgImageURL, options: .atomic)
            customBackgroundImage = UIImage(data: jpeg) ?? resized
            settings.bgType = .custom
            save()
            return true
        } catch {
            return false
        }
    }

    func removeCustomBackground() {
        try? FileManager.default.removeItem(at: bgImageURL)
        customBackgroundImage = nil
        if settings.bgType == .custom {
            settings.bgType = .none
        }
        save()
    }

    private func resizeImage(_ image: UIImage, maxEdge: CGFloat) -> UIImage {
        let size = image.size
        let maxSide = max(size.width, size.height)
        guard maxSide > maxEdge, maxSide > 0 else { return image }
        let scale = maxEdge / maxSide
        let newSize = CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
        let renderer = UIGraphicsImageRenderer(size: newSize)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }
}
