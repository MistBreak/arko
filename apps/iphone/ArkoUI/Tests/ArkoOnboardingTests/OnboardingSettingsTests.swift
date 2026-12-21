import Testing
@testable import ArkoOnboarding

struct OnboardingSettingsTests {
  @Test func `keys use the core names`() {
    #expect(OnboardingSettingKey.allCases.map(\.rawValue) == ["blockingAds", "blockingTrackers", "blockingCookieBanners", "telemetrySharing", "finishedOnboarding"])
  }

  @Test func `blocking starts on and sharing starts off`() {
    let settings = InMemoryOnboardingSettings(offersDefaultBrowser: false)
    #expect(settings.value(for: .blockingAds))
    #expect(settings.value(for: .blockingTrackers))
    #expect(settings.value(for: .blockingCookieBanners))
    #expect(!settings.value(for: .telemetrySharing))
    #expect(!settings.value(for: .finishedOnboarding))
  }

  @Test func `default browser is offered only when the build is entitled`() {
    #expect(InMemoryOnboardingSettings.defaultBrowserEntitled(info: ["ArkoDefaultBrowser": "YES"]))
    #expect(!InMemoryOnboardingSettings.defaultBrowserEntitled(info: ["ArkoDefaultBrowser": "NO"]))
    #expect(!InMemoryOnboardingSettings.defaultBrowserEntitled(info: nil))
  }

  @Test func `demo arguments are ignored outside test builds`() {
    let release = InMemoryOnboardingSettings.demo(arguments: ["-ArkoOnboardingSync", "connected"], info: ["ArkoTestBuild": "NO"])
    #expect(!release.offersSync)
    let test = InMemoryOnboardingSettings.demo(arguments: ["-ArkoOnboardingSync", "connected", "-ArkoArchiveInterval", "day"], info: ["ArkoTestBuild": "YES"])
    #expect(test.offersSync)
    #expect(test.isSyncConnected)
    #expect(test.archiveInterval == .day)
  }
}
