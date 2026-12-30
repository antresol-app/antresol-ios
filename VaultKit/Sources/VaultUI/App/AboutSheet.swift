import SwiftUI

/// «О приложении» (the profile menu): what Antresol is, its version, the
/// privacy policy and the install page («Как установить сервер»), and the
/// attributions the metadata and artwork sources and the reader's
/// open-source parts ask for (TMDB, MusicBrainz / Cover Art Archive, Open
/// Library; foliate-js, zip.js, fflate; LiveKit, WebRTC).
struct AboutSheet: View {
    var privacyPolicy: URL?
    var install: URL?
    var version: String?
    var open: (URL) -> Void
    var onClose: () -> Void

    var body: some View {
        SheetChrome(title: L10n.about, subtitle: version.map(L10n.version), onCancel: onClose) {
            ScrollView { content }
        }
        .frame(minWidth: Tokens.Control.sheetMinWidth, minHeight: Tokens.Control.sheetMinHeight)
    }

    /// The sheet without its scroll view (snapshot `app-c-about`).
    var content: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s5) {
            HStack(alignment: .top, spacing: Tokens.Spacing.s3) {
                LogoMark(size: Tokens.Control.minHit)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Tokens.Spacing.s1) {
                    Text(verbatim: Brand.name)
                        .font(Tokens.Typography.pageTitle)
                        .foregroundStyle(Tokens.Colors.label)
                    Text(L10n.aboutTagline)
                        .font(Tokens.Typography.body)
                        .foregroundStyle(Tokens.Colors.label)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(L10n.aboutPrivacy)
                .font(Tokens.Typography.meta)
                .foregroundStyle(Tokens.Colors.label2)
                .fixedSize(horizontal: false, vertical: true)
            if privacyPolicy != nil || install != nil {
                SurfaceGroup {
                    if let privacyPolicy {
                        MenuRow(title: L10n.privacyPolicy, systemImage: "hand.raised") { open(privacyPolicy) }
                    }
                    if privacyPolicy != nil, install != nil {
                        RowSeparator().padding(.leading, Tokens.Spacing.s4)
                    }
                    if let install {
                        MenuRow(title: L10n.howToSetUpServer, systemImage: "questionmark.circle") { open(install) }
                    }
                }
            }
            VStack(alignment: .leading, spacing: Tokens.Spacing.s2) {
                SectionHeader(L10n.attributionsHeading, style: .subsection)
                // TMDB's terms: its approved logo next to the notice
                Image("TMDBLogo", bundle: .module)
                    .resizable()
                    .scaledToFit()
                    .frame(height: Tokens.Spacing.s4)
                    .accessibilityLabel("The Movie Database (TMDB)")
                    .padding(.vertical, Tokens.Spacing.s1)
                note(L10n.tmdbAttribution)
                note(L10n.tmdbNotice)
                note(L10n.musicAttribution)
                note(L10n.booksAttribution)
            }
            VStack(alignment: .leading, spacing: Tokens.Spacing.s2) {
                SectionHeader(L10n.licensesHeading, style: .subsection)
                // each line opens the license's full text (MIT and BSD ask
                // for it to ship with the software)
                ForEach(OpenSourceLicenses.all) { license in
                    DisclosureGroup {
                        Text(verbatim: license.text)
                            .font(Tokens.Typography.mono)
                            .foregroundStyle(Tokens.Colors.label2)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .padding(.top, Tokens.Spacing.s1)
                    } label: {
                        note(license.caption)
                    }
                    .tint(Tokens.Colors.label2)
                }
            }
        }
        .padding(Tokens.Spacing.s6)
        .frame(maxWidth: Tokens.Control.sheetWidth, alignment: .leading)
        .frame(maxWidth: .infinity)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Tokens.Typography.caption)
            .foregroundStyle(Tokens.Colors.label2)
            .fixedSize(horizontal: false, vertical: true)
    }
}
