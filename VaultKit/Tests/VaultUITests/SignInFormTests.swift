import Testing
@testable import VaultUI

/// The password sheet's fields: one screen, AutoFill's username first.
struct SignInFormTests {
    @Test func profilePasswordAndDeviceNameInOrder() {
        #expect(SignInField.allCases == [.profile, .password])
        #expect(SignInField.allCases.map(\.title) == ["Профиль", "Пароль"])
    }

    /// The profile is the username, so AutoFill never takes the device
    /// name for the login (which moved the login into the password field).
    @Test func onlyTheProfileIsTheUsername() {
        #expect(SignInField.profile.credential == .username)
        #expect(SignInField.password.credential == .password)
        #expect(SignInField.allCases.filter { $0.credential == .username } == [.profile])
    }

    @Test func profileIsReadOnly() {
        #expect(!SignInField.profile.isEditable)
        #expect(SignInField.password.isEditable)
    }
}
