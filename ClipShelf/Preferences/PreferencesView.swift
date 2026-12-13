import SwiftUI

/// The content of the preferences window: one 300-point column.
struct PreferencesView: View {
    @ObservedObject var model: PreferencesModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var syncStatus: SyncStatusModel

    @Environment(\.colorSchemeContrast) private var contrast

    /// Outlines of the two lists; solid with "Increase contrast" on.
    private var outlineOpacity: Double {
        contrast == .increased ? 0.6 : 0.15
    }

    static let width: CGFloat = 300
    private static let margin: CGFloat = 20

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Clipboard History")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity)
                .padding(.top, 10)
                .padding(.bottom, 18)
                .accessibilityAddTraits(.isHeader)

            universalClipboard
            sync
                .padding(.top, 12)
            collection
                .padding(.top, 20)
            shortcuts
                .padding(.top, 20)
            ignoredApps
                .padding(.top, 20)
            loginItem
                .padding(.top, 18)

            Button("Done") { model.onDone?() }
                .keyboardShortcut(.defaultAction)
                .frame(maxWidth: .infinity)
                .padding(.top, 16)
        }
        .padding(.horizontal, Self.margin)
        .padding(.bottom, 18)
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
        .background(WindowBackdrop())
        .onAppear { model.refreshLoginItem() }
    }

    // MARK: Universal Clipboard

    private var universalClipboard: some View {
        VStack(alignment: .leading, spacing: 5) {
            Toggle("Universal Clipboard", isOn: $settings.universalClipboardEnabled)
                .toggleStyle(.checkbox)
            caption("Adds history of items you copied to clipboard on other Apple devices.")
        }
    }

    // MARK: Sync

    private var sync: some View {
        VStack(alignment: .leading, spacing: 5) {
            Toggle("Sync history between my Macs", isOn: $settings.syncEnabled)
                .toggleStyle(.checkbox)
            caption("Encrypted in iCloud Drive. Use Sync Key in the menu to pair Macs before enabling. Old unencrypted files stay in the previous folder.")
            if settings.syncEnabled, let message = syncStatus.status.message {
                caption(message)
                    .foregroundStyle(syncStatus.status.isProblem ? Color.red : Color.secondary)
                    .accessibilityLabel("Sync status: \(message)")
            }
        }
    }

    // MARK: What to collect and for how long

    private var collection: some View {
        VStack(alignment: .leading, spacing: 5) {
            sectionLabel("Collect from clipboard:")
            PopUpPicker(
                label: "Collect from clipboard",
                selection: $settings.collectMode,
                options: CollectMode.allCases.map { ($0, $0.title) }
            )

            Toggle("Keep passwords", isOn: $settings.recordPasswords)
                .toggleStyle(.checkbox)
                .padding(.top, 4)
            caption("Also keeps what password managers mark as secret. Passwords stay encrypted on this Mac, hidden and excluded from sync. They expire after 30 seconds.")

            sectionLabel("Keep history for:")
                .padding(.top, 6)
            PopUpPicker(
                label: "Keep history for",
                selection: $settings.retention,
                options: Retention.allCases.map { ($0, $0.title) }
            )
        }
    }

    // MARK: Shortcuts

    private var shortcuts: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionLabel("Shortcuts:")
            VStack(spacing: 0) {
                ForEach(Array(ShortcutAction.allCases.enumerated()), id: \.element) { index, action in
                    ShortcutRow(model: model, action: action, setting: settings.shortcut(for: action))
                        .background(index.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(0.045))
                }
            }
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(outlineOpacity), lineWidth: contrast == .increased ? 1 : 0.5)
            }

            if let message = model.shortcutMessage {
                caption(message)
                    .foregroundStyle(.red)
            } else if model.recordingAction != nil {
                caption("Press the new shortcut, or Escape to cancel.")
            }

            Button {
                model.restoreDefaultShortcuts()
            } label: {
                Text("Restore Defaults")
                    .frame(maxWidth: .infinity)
            }
            .disabled(model.shortcutsAreDefault)
            .padding(.top, 2)
        }
    }

    // MARK: Ignored apps

    private var ignoredApps: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionLabel("Ignore data from these apps:")
            VStack(spacing: 0) {
                // A standard list: the arrow keys move its selection, Delete
                // removes the selected app, and VoiceOver reads it as a table.
                List(model.ignoredApps, selection: $model.selectedIgnoredBundleID) { app in
                    IgnoredAppRow(app: app)
                        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                        .listRowSeparator(.hidden)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .environment(\.defaultMinListRowHeight, 22)
                .frame(height: 124)
                .onDeleteCommand(perform: model.removeSelectedIgnoredApp)
                .accessibilityLabel("Ignored apps")

                Divider()
                HStack(spacing: 0) {
                    listButton("plus", label: "Add App…", action: model.addIgnoredApps)
                    Divider()
                    listButton("minus", label: "Remove App", action: model.removeSelectedIgnoredApp)
                        .disabled(model.selectedIgnoredBundleID == nil)
                    Divider()
                    Spacer(minLength: 0)
                }
                .frame(height: 22)
                .background(Color(nsColor: .windowBackgroundColor))
            }
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(outlineOpacity), lineWidth: contrast == .increased ? 1 : 0.5)
            }
        }
    }

    private func listButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .frame(width: 25, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    // MARK: Login item

    private var loginItem: some View {
        VStack(alignment: .leading, spacing: 5) {
            Toggle("Open when Mac starts", isOn: Binding(
                get: { model.opensAtLogin },
                set: { model.setOpensAtLogin($0) }
            ))
            .toggleStyle(.checkbox)
            .disabled(model.loginItemState == .unavailable)

            if let message = model.loginItemMessage {
                caption(message)
            }
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// One line of the Shortcuts list: a checkbox with the command's name, and
/// its shortcut, which is a button that starts recording a new one.
private struct ShortcutRow: View {
    @ObservedObject var model: PreferencesModel
    let action: ShortcutAction
    let setting: ShortcutSetting

    var body: some View {
        let isRecording = model.recordingAction == action

        HStack(spacing: 4) {
            Toggle(action.title, isOn: Binding(
                get: { setting.isEnabled },
                set: { model.setEnabled($0, for: action) }
            ))
            .toggleStyle(.checkbox)
            .lineLimit(1)

            Spacer(minLength: 4)

            Button {
                model.toggleRecording(for: action)
            } label: {
                Text(isRecording ? "Press keys" : setting.displayString(for: action))
                    .font(.system(size: isRecording ? 12 : 13))
                    .foregroundStyle(isRecording ? Color.accentColor : (setting.isEnabled ? Color.primary : Color.secondary))
                    .lineLimit(1)
                    .padding(.horizontal, 5)
                    .frame(minWidth: 40, minHeight: 20, alignment: .trailing)
                    .background(
                        isRecording ? Color.accentColor.opacity(0.15) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Click, then press a new shortcut")
            .accessibilityLabel("Shortcut for \(action.title)")
            .accessibilityValue(isRecording ? "Recording" : setting.spokenDescription(for: action))
            .accessibilityHint("Press to record a new shortcut")
        }
        .padding(.leading, 6)
        .padding(.trailing, 3)
        .frame(height: 24)
    }
}

private struct IgnoredAppRow: View {
    let app: IgnoredApp

    var body: some View {
        HStack(spacing: 6) {
            Image(nsImage: app.icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 16, height: 16)
                .accessibilityHidden(true)
            Text(app.name)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .frame(height: 22)
        .accessibilityElement(children: .combine)
    }
}
