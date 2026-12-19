import SwiftUI

// MARK: - Helpers

private extension View {
  func inlineNavTitle() -> some View {
    #if os(tvOS)
    self
    #else
    self.navigationBarTitleDisplayMode(.inline)
    #endif
  }
}

// MARK: - Flow State
//
// Kept as a type because RootView injects it into the environment for the returning-user
// path. It now carries exactly one thing: the address a discovered-server tap selected.
// Everything the old wizard tracked here (isHTTPS, rememberMe, isSelectingServer) is gone —
// see the header comment on ServerSetupView for why.

@MainActor
@Observable
final class SetupFlowState {
  var resolvedAddress: String = ""
}

// MARK: - Root
//
// ONE SCREEN. This used to be a four-screen wizard: a method picker (Tailscale / Direct /
// QuickConnect) that forked into three address-entry screens, all three of which did the
// identical thing — write a string to flow.resolvedAddress — and converged on a shared
// credentials screen.
//
// The fork was pure ceremony. AppState.buildCandidates() already sniffs whatever string it
// is handed: a QuickConnect ID expands to the full LAN → WAN → relay cascade, a hostname or
// IP is normalised with the right scheme and port. The QuickConnect screen's own comment
// said as much ("Pass the bare ID — AppState.login() handles resolution"). So the user was
// being asked to classify their address in order to reach a destination that did not care
// how it was classified — a decision with no information behind it and no consequence after.
//
// What the wizard DID have worth keeping was the Tailscale setup guidance. That is genuinely
// useful, so it moved into ConnectionHelpView: reference material reachable in one tap,
// rather than a checkpoint standing between the user and the app.
//
// Also gone from this screen:
//   • The HTTPS toggle. It never worked — login() overwrites useHTTPS from the winning
//     candidate (AppState.swift:575) and buildCandidates() forces http on private IPs
//     regardless of the flag. It was a switch wired to nothing that also rendered a
//     "credentials sent without encryption" warning about a setting it did not control.
//   • "Remote address (optional)". A dual-address LAN/WAN concept on a first-run screen,
//     where a new user has no way to know whether they need it. It lives in Settings now.
//   • "Remember this server". Nobody sets up a NAS client planning to retype credentials.
//     Defaults on; togglable in Settings.

struct ServerSetupView: View {
  @State private var flow = SetupFlowState()

  var body: some View {
    NavigationStack {
      SetupConnectScreen()
    }
    .environment(flow)
    .background(Color.dsBackground.ignoresSafeArea())
    .preferredColorScheme(.dark)
  }
}

// MARK: - Connect (the whole flow)

struct SetupConnectScreen: View {
  @Environment(AppState.self) private var appState
  @Environment(SetupFlowState.self) private var flow

  @State private var discovery = BonjourDiscovery()
  #if os(iOS)
  @Environment(\.openURL) private var openURL
  #endif

  @State private var address: String = ""
  @State private var username: String = ""
  @State private var password: String = ""
  @State private var showPassword: Bool = false

  @State private var isConnecting: Bool = false
  @State private var connectError: String?
  @State private var showHelp: Bool = false
  @State private var isReturningUser: Bool = false

  #if os(iOS)
  // Pairing with a code shown on a signed-in Apple TV (FR-117, TASK-972).
  @State private var showPairingCode: Bool = false
  @State private var pairingCode: String = ""
  @State private var isPairing: Bool = false
  #endif

  @FocusState private var focusedField: Field?
  private enum Field: Hashable { case address, username, password, pairingCode }

  private var trimmedAddress: String {
    address.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var canConnect: Bool {
    !trimmedAddress.isEmpty &&
    !username.trimmingCharacters(in: .whitespaces).isEmpty &&
    !password.isEmpty
  }

  var body: some View {
    ZStack {
      Color.dsBackground.ignoresSafeArea()

      ScrollView {
        VStack(alignment: .leading, spacing: .dsSpaceXXL) {
          header

          if !isReturningUser {
            discoverySection
          }

          addressSection
          credentialsSection

          if let connectError {
            errorRow(connectError)
          }

          connectButton

          Button {
            showHelp = true
          } label: {
            HStack(spacing: 6) {
              Text("Need help connecting?")
              Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(Color.dsAccentText)
            .frame(maxWidth: .infinity, minHeight: 44)
          }
          .buttonStyle(.plain)

          #if os(iOS)
          pairingCodeSection
          #endif
        }
        .padding(.dsSpaceXXL)
      }
      .scrollDismissesKeyboard(.interactively)
      // KEEP THE FORM CLEAR OF THE KEYBOARD ACCESSORY.
      //
      // The Done accessory is a floating bar, not part of the layout, so nothing reserved
      // space for it and it rendered ON TOP of the form. Measured on iPhone 17 Pro with the
      // keyboard up: accessory at y=491..539, password field at y=527..548 — the field's
      // CENTRE (537.5) sat underneath the bar. A tap there hit the toolbar, so the field
      // never took focus and the user could not type a password at all. The field's frame
      // was identical before and after the keyboard appeared, confirming nothing had moved
      // it out of the way.
      //
      // This reads like a focus bug and is an OCCLUSION bug, which is why instrumenting
      // @FocusState explained nothing: the transition never fired because the tap never
      // reached the field.
      //
      // safeAreaInset reserves real layout space, so the ScrollView's content ends above
      // the accessory instead of behind it. Zero when the keyboard is down.
      //
      // Same defect as TASK-906, one layer up: that added the accessory because the
      // keyboard covered CONNECT; the accessory then covered the password field.
      .safeAreaInset(edge: .bottom, spacing: 0) {
        // 96pt, sized from measurement, not guessed: the accessory is 48pt tall and sits
        // ~92pt above the keyboard's top edge on iPhone 17 Pro, and a 56pt inset moved the
        // password field only from y=527 to y=492.7 — still 1.7pt inside the bar. 96 clears
        // it with margin on every size class tested, and the inset only applies while a
        // field is focused, so the resting layout is unchanged.
        Color.clear.frame(height: focusedField == nil ? 0 : 96)
      }
    }
    // The keyboard covers Connect once all three fields are filled, and nothing could
    // move it: the form is short enough that the ScrollView has no room to scroll the
    // button clear, and `.scrollDismissesKeyboard(.interactively)` only responds to a
    // drag the content cannot perform. So Connect RENDERED but could not be TAPPED —
    // the UI suite's hittability sweep caught it as a dead control (TASK-906). Return
    // submits from the password field, but only a user who knows that gets in.
    //
    // A Done button in the keyboard accessory is the reachable escape, and it belongs
    // to every field, not just the last one.
    // iOS only: tvOS has no keyboard accessory placement, and no need for one — its
    // on-screen keyboard is a focus-driven full-screen surface that the remote leaves
    // deliberately, so a control can never be hidden underneath it.
    #if os(iOS)
    .toolbar {
      ToolbarItemGroup(placement: .keyboard) {
        Spacer()
        Button("Done") { focusedField = nil }
          .accessibilityIdentifier(A11y.Setup.keyboardDoneButton)
      }
    }
    #endif
    .navigationBarHidden(true)
    .sheet(isPresented: $showHelp) {
      NavigationStack { ConnectionHelpView() }
        .preferredColorScheme(.dark)
    }
    .onAppear(perform: prefill)
    // Surface a reason set BEFORE this screen appeared.
    //
    // appState.loginError is written when a session expires mid-use, when a launch-time
    // token check fails, and when the background reconnect gives up — but connectError
    // (the only thing this view renders) was assigned solely inside connect(). So every
    // one of those paths dropped the user here with no explanation at all: the app simply
    // returned to the connect screen. Adopt it on appear, and on change while visible.
    .onAppear { adoptPendingLoginError() }
    .onChange(of: appState.loginError) { _, _ in adoptPendingLoginError() }
    .onDisappear { discovery.stopScan() }
  }

  // MARK: Sections

  private var header: some View {
    VStack(spacing: .dsSpaceSM) {
      ZStack {
        Circle()
          .fill(Color.dsTextPrimary)
          .frame(width: 72, height: 72)
        Image(systemName: "play.fill")
          .font(.system(size: 28))
          .foregroundStyle(Color.dsBackground)
          .offset(x: 3)
      }
      .accessibilityHidden(true)
      .padding(.bottom, .dsSpaceSM)

      Text(isReturningUser ? "Welcome Back" : AppInfo.displayName)
        .font(.largeTitle.weight(.semibold))
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader)

      Text(isReturningUser ? "Sign in to your NAS." : "Your NAS, beautifully.")
        .font(.subheadline)
        .foregroundStyle(Color.dsTextSecondary)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }
    .frame(maxWidth: .infinity)
    .padding(.top, .dsSpaceLG)
  }

  /// Bonjour results. This used to be buried one tap deep inside the "Direct address"
  /// branch — the single path that requires no typing at all was the one you had to
  /// correctly guess your way into. It scans on the landing screen now.
  @ViewBuilder
  private var discoverySection: some View {
    if discovery.status == .denied {
      // TASK-949: with Local Network access off the scan can never find anything. Say why,
      // and on iPhone go straight to the switch.
      VStack(alignment: .leading, spacing: 10) {
        Label {
          Text(LocalNetworkPermission.deniedMessage)
            .font(.subheadline)
            .foregroundStyle(Color.dsTextSecondary)
            .fixedSize(horizontal: false, vertical: true)
        } icon: {
          Image(systemName: "network.slash")
            .foregroundStyle(Color.dsTextMuted)
        }
        #if os(iOS)
        Button("Open Settings") {
          if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Color.dsAccentText)
        .accessibilityIdentifier("setup.localNetwork.openSettings")
        #endif
      }
    } else if !discovery.servers.isEmpty {
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: .dsSpaceSM) {
          Text("FOUND ON YOUR NETWORK")
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.dsTextMuted)
          if discovery.isScanning {
            ProgressView().controlSize(.mini)
          }
        }

        ForEach(discovery.servers) { server in
          Button {
            address = server.baseURL
            flow.resolvedAddress = server.baseURL
            connectError = nil
            focusedField = username.isEmpty ? .username : .password
          } label: {
            HStack(spacing: .dsSpaceLG) {
              Image(systemName: "server.rack")
                .font(.system(size: 22))
                .foregroundStyle(Color.dsTextSecondary)
                .frame(width: 32)

              VStack(alignment: .leading, spacing: 3) {
                Text(server.name)
                  .font(.headline)
                  .foregroundStyle(.white)
                  .fixedSize(horizontal: false, vertical: true)
                Text(server.baseURL)
                  .font(.caption)
                  .foregroundStyle(Color.dsTextMuted)
                  .fixedSize(horizontal: false, vertical: true)
              }

              Spacer(minLength: 8)

              Image(systemName: trimmedAddress == server.baseURL
                    ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 18))
                .foregroundStyle(trimmedAddress == server.baseURL
                                 ? Color.dsAccentText : Color.dsTextMuted)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .background(Color.dsSurface)
            .clipShape(RoundedRectangle(cornerRadius: .dsRadiusMd, style: .continuous))
          }
          .buttonStyle(.plain)
          .accessibilityLabel("\(server.name), \(server.baseURL)")
          .accessibilityAddTraits(trimmedAddress == server.baseURL ? .isSelected : [])
        }
      }
    } else if discovery.isScanning {
      HStack(spacing: 10) {
        ProgressView().controlSize(.small)
        Text("Looking for servers on your network…")
          .font(.subheadline)
          .foregroundStyle(Color.dsTextSecondary)
        Spacer(minLength: 0)
      }
    } else if discovery.status == .noneFound {
      // TASK-950: the scan ended empty. Not an error (FR-113); the address field below is the
      // way on, so point at it.
      Label {
        Text(BonjourDiscovery.noneFoundMessage + " Enter your server's address below.")
          .font(.subheadline)
          .foregroundStyle(Color.dsTextSecondary)
          .fixedSize(horizontal: false, vertical: true)
      } icon: {
        Image(systemName: "arrow.down")
          .foregroundStyle(Color.dsTextMuted)
      }
    }
  }

  /// ONE field. It accepts a LAN IP, a DDNS hostname, a Tailscale 100.x address, or a bare
  /// QuickConnect ID, because buildCandidates() accepts all four and works out the rest.
  private var addressSection: some View {
    VStack(alignment: .leading, spacing: .dsSpaceSM) {
      Text("SERVER ADDRESS")
        .font(.caption.weight(.semibold))
        .foregroundStyle(Color.dsTextMuted)

      HStack(spacing: .dsSpaceMD) {
        Image(systemName: "network")
          .foregroundStyle(Color.dsTextMuted)
          .frame(width: 20)
        TextField("192.168.1.50 or mynas.synology.me", text: $address)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .textContentType(.URL)
          .keyboardType(.URL)
          .submitLabel(.next)
          .focused($focusedField, equals: .address)
          .onSubmit { focusedField = .username }
          // Without an explicit label VoiceOver reads the placeholder as the field's
          // NAME — "192.168.1.50 or mynas.synology.me" — on the app's most critical screen.
          .accessibilityLabel("Server address")
          .accessibilityHint("Your NAS IP address, hostname, QuickConnect ID, or Tailscale address")
          .accessibilityIdentifier(A11y.Setup.addressField)
      }
      .padding(.horizontal, .dsSpaceLG)
      .frame(minHeight: 52)
      .background(Color.dsSurface)
      .clipShape(RoundedRectangle(cornerRadius: .dsRadiusMd, style: .continuous))

      Text("IP address, hostname, QuickConnect ID, or Tailscale IP — whatever you have.")
        .font(.caption)
        .foregroundStyle(Color.dsTextMuted)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var credentialsSection: some View {
    VStack(spacing: 0) {
      HStack(spacing: .dsSpaceMD) {
        Image(systemName: "person.fill")
          .foregroundStyle(Color.dsTextMuted)
          .frame(width: 20)
        TextField("Username", text: $username)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .textContentType(.username)
          .submitLabel(.next)
          .focused($focusedField, equals: .username)
          .onSubmit { focusedField = .password }
          .accessibilityIdentifier(A11y.Setup.usernameField)
      }
      .padding(.horizontal, .dsSpaceLG)
      .frame(minHeight: 52)

      Divider().background(Color.dsBorderSubtle)

      HStack(spacing: .dsSpaceMD) {
        Image(systemName: "lock.fill")
          .foregroundStyle(Color.dsTextMuted)
          .frame(width: 20)
        // .focused() and the identifier go on EACH FIELD, not on a Group wrapping them.
        // A binding on a wrapper whose child changes type does not reach the rendered field.
        //
        // NOTE: this was once believed to be the cause of "the password field cannot take
        // focus". It was not. That bug was the keyboard accessory rendering on top of the
        // field — see the safeAreaInset on the ScrollView above, which is the actual fix.
        // Splitting the modifiers is still correct, just not the cure it was thought to be.
        if showPassword {
          TextField("Password", text: $password)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .textContentType(.password)
            .submitLabel(.go)
            .focused($focusedField, equals: .password)
            .accessibilityIdentifier(A11y.Setup.passwordField)
            .onSubmit { if canConnect { Task { await connect() } } }
        } else {
          SecureField("Password", text: $password)
            .textContentType(.password)
            .submitLabel(.go)
            .focused($focusedField, equals: .password)
            .accessibilityIdentifier(A11y.Setup.passwordField)
            .onSubmit { if canConnect { Task { await connect() } } }
        }

        Button {
          showPassword.toggle()
        } label: {
          Image(systemName: showPassword ? "eye.slash" : "eye")
            .foregroundStyle(Color.dsTextMuted)
            .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(showPassword ? "Hide password" : "Show password")
      }
      .padding(.horizontal, .dsSpaceLG)
      .frame(minHeight: 52)
    }
    .background(Color.dsSurface)
    .clipShape(RoundedRectangle(cornerRadius: .dsRadiusMd, style: .continuous))
    .privacySensitive()
  }

  private func errorRow(_ message: String) -> some View {
    VStack(alignment: .leading, spacing: .dsSpaceSM) {
      errorBox(message)
      // FR-152: only when no DSVideo server answered. A wrong password, a permission refusal or
      // a Local Network denial is not fixed by installing anything, so it gets no link.
      if appState.loginErrorOffersInstall {
        Link(destination: RecommendedServer.downloadURL) {
          Label(ServerInstallGuide.linkTitle, systemImage: "arrow.up.right.square")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color.dsAccentText)
        }
        .accessibilityIdentifier(A11y.Setup.installLink)
      }
    }
  }

  private func errorBox(_ message: String) -> some View {
    HStack(alignment: .top, spacing: .dsSpaceSM) {
      Image(systemName: "exclamationmark.circle")
        .foregroundStyle(Color.dsError)
        .font(.footnote)
      Text(message)
        .font(.footnote)
        .foregroundStyle(Color.dsError)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
    .padding(14)
    .background(Color.dsError.opacity(0.08))
    .clipShape(RoundedRectangle(cornerRadius: .dsRadiusMd, style: .continuous))
    // The identifier is on the container and the message is exposed as its a11y value, so a
    // test can assert WHAT the error says — the project rule is that error text must name the
    // real cause, and a test that only checks "an error appeared" cannot catch a wrong one.
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier(A11y.Setup.errorText)
    .accessibilityValue(message)
  }

  private var connectButton: some View {
    Button {
      Task { await connect() }
    } label: {
      ZStack {
        if isConnecting {
          ProgressView().tint(Color.dsAccentOn)
        } else {
          Text("Connect")
        }
      }
    }
    .dsPrimaryButton(fillsWidth: true)
    .disabled(!canConnect || isConnecting)
    .accessibilityLabel(isConnecting ? "Connecting, please wait" : "Connect")
    .accessibilityIdentifier(A11y.Setup.connectButton)
  }

  #if os(iOS)
  /// Sign in with a code shown on an Apple TV that is already signed in (FR-117). The other
  /// direction, phone → TV, lives in Settings. No address is needed on a device that has
  /// never connected: AppState finds the server on this network and keeps the addresses the
  /// TV sent with the code.
  private var pairingCodeSection: some View {
    VStack(alignment: .leading, spacing: .dsSpaceMD) {
      Button {
        withAnimation(.easeInOut(duration: 0.2)) { showPairingCode.toggle() }
        if showPairingCode { focusedField = .pairingCode }
      } label: {
        HStack(spacing: 6) {
          Image(systemName: "appletv")
          Text("Have a code from your Apple TV?")
          Image(systemName: showPairingCode ? "chevron.up" : "chevron.down")
            .font(.footnote.weight(.semibold))
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(Color.dsAccentText)
        .frame(maxWidth: .infinity, minHeight: 44)
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier(A11y.Setup.pairingCodeToggle)

      if showPairingCode {
        Text("On an Apple TV that's already signed in, choose Pair iOS Device at the top of Home, then enter the 6-digit code it shows.")
          .font(.caption)
          .foregroundStyle(Color.dsTextMuted)
          .fixedSize(horizontal: false, vertical: true)

        HStack(spacing: .dsSpaceMD) {
          TextField("6-digit code", text: $pairingCode)
            .keyboardType(.numberPad)
            .textContentType(.oneTimeCode)
            .font(.title3.monospacedDigit())
            .focused($focusedField, equals: .pairingCode)
            .onChange(of: pairingCode) { _, new in
              let digits = String(new.filter(\.isNumber).prefix(6))
              if digits != new { pairingCode = digits }
            }
            .accessibilityLabel("Pairing code")
            .accessibilityIdentifier(A11y.Setup.pairingCodeField)
            .padding(.horizontal, .dsSpaceLG)
            .frame(minHeight: 52)
            .background(Color.dsSurface)
            .clipShape(RoundedRectangle(cornerRadius: .dsRadiusMd, style: .continuous))

          Button {
            Task { await pair() }
          } label: {
            ZStack {
              if isPairing {
                ProgressView().tint(Color.dsAccentOn)
              } else {
                Text("Pair")
                  .font(.headline)
                  .foregroundStyle(canPair ? Color.dsAccentOn : Color.dsTextMuted)
              }
            }
            .frame(minWidth: 88, minHeight: 52)
            .background(canPair && !isPairing ? Color.dsAccent : Color.dsSurface)
            .clipShape(RoundedRectangle(cornerRadius: .dsRadiusMd, style: .continuous))
          }
          .buttonStyle(.plain)
          .disabled(!canPair || isPairing)
          .accessibilityLabel(isPairing ? "Pairing, please wait" : "Pair")
          .accessibilityIdentifier(A11y.Setup.pairButton)
        }
      }
    }
  }

  private var canPair: Bool { pairingCode.count == 6 && !isConnecting }

  private func pair() async {
    guard canPair, !isPairing else { return }
    focusedField = nil
    isPairing = true
    connectError = nil
    defer { isPairing = false }

    // An address typed above is used as typed (a typo fails as a typo). Left empty on a
    // device that has never connected, AppState looks for the server on this network.
    if !trimmedAddress.isEmpty { appState.useSignInAddress(trimmedAddress) }

    await appState.exchangePairingCode(pairingCode)

    // exchangePairingCode always leaves a user-facing reason on failure; show it as is.
    if appState.sessionToken == nil {
      connectError = appState.loginError ?? "That code didn't work. Check it and try again."
    }
    // On success RootView transitions on sessionToken.
  }
  #endif

  // MARK: Behaviour

  private func prefill() {
    if !appState.username.isEmpty {
      username = appState.username
      isReturningUser = true
    }

    // Only prefill from AppState when the user has not typed anything here yet.
    //
    // This runs again when the view reappears — including after a FAILED login. It used to
    // overwrite the field with appState.savedPassword, and login() only writes the password
    // to the Keychain on SUCCESS, so a failed attempt left savedPassword empty and blanked
    // the field. The user then tapped Connect again with an empty password and got the same
    // generic failure, with no sign their password had been discarded rather than rejected.
    if password.isEmpty, !appState.savedPassword.isEmpty {
      password = appState.savedPassword
    }

    if address.isEmpty {
      if !flow.resolvedAddress.isEmpty {
        address = flow.resolvedAddress
      } else if !appState.signInAddress.isEmpty && appState.signInAddress != "http://localhost:5000" {
        // The QuickConnect ID when signed in through one (TASK-1030): the winning URL here
        // would be reclassified by connect() over the ID and the relay fallback lost.
        address = appState.signInAddress
      }
    }

    // A returning user already has an address; scanning would just add noise under a
    // field that is already filled in.
    if !isReturningUser {
      discovery.startScan()
    }
  }

  /// Adopts a login error raised elsewhere (session expiry, launch token check, the
  /// background reconnect giving up) so this screen can explain why the user is here.
  ///
  /// Skipped while a connect attempt is in flight — that path owns connectError and sets
  /// it from the same source anyway.
  private func adoptPendingLoginError() {
    #if os(iOS)
    if isPairing { return }   // pair() owns connectError while it runs
    #endif
    guard !isConnecting, let err = appState.loginError, !err.isEmpty else { return }
    connectError = friendlyError(err)
  }

  private func connect() async {
    guard canConnect, !isConnecting else { return }
    focusedField = nil
    isConnecting = true
    connectError = nil
    defer { isConnecting = false }

    let addr = trimmedAddress

    appState.useSignInAddress(addr)
    appState.username = username.trimmingCharacters(in: .whitespaces)
    appState.setPassword(password)

    // Preserve any dual-address pairing the user configured in Settings; otherwise classify
    // this address into the slot it belongs in and clear the other. buildCandidates() reads
    // both slots, so leaving a stale one populated would keep a dead address in the cascade.
    let savedLAN = appState.lanAddress.trimmingCharacters(in: .whitespacesAndNewlines)
    let savedWAN = appState.wanAddress.trimmingCharacters(in: .whitespacesAndNewlines)
    let hasConfiguredPair = !savedLAN.isEmpty && !savedWAN.isEmpty
                            && (savedLAN == addr || savedWAN == addr)
    if !hasConfiguredPair {
      if AppState.isPrivateLANAddress(addr) {
        appState.lanAddress = addr
        appState.wanAddress = ""
      } else {
        appState.wanAddress = addr
        appState.lanAddress = ""
      }
    }

    await appState.login(userInitiated: true)

    if let err = appState.loginError {
      connectError = friendlyError(err)
    }
    // On success appState.sessionToken is set and RootView transitions automatically.
  }

  /// Last-resort prettifier for an error string that reached us without its type.
  ///
  /// This used to test for credentials FIRST, which made it actively misleading: a server
  /// that was simply unreachable produced "Incorrect username or password", sending the user
  /// to re-type a password that was never wrong. That is exactly what happened with a stale
  /// saved address — nothing was listening, and the app blamed the credentials.
  ///
  /// Two rules here, both load-bearing:
  ///   1. Connectivity is checked BEFORE credentials. A message can only mean "bad password"
  ///      if the server was actually reached and said so.
  ///   2. Credential matching is narrow. Substrings like "host" or "password" appear inside
  ///      transport errors too, so only explicit server rejections qualify.
  ///
  /// Prefer APIError.userMessage over this function — the typed error carries the real reason.
  /// This exists only for paths that have already flattened the error to a String.
  private func friendlyError(_ raw: String) -> String {
    // AppState's multi-line message already names every candidate and how it failed. Matching
    // substrings in it collapsed that list into one guess: a single "TLS handshake failed" line
    // among several turned a remote sign-in failure into "Secure connection failed".
    if raw.contains("\n") { return raw }
    let lower = raw.lowercased()

    // --- Transport failures first: the server was never reached. ---
    if lower.contains("refused") {
      return "Your NAS refused the connection. Check that DSVideoServer is running in Package Center, and check the port if you typed one."
    }
    if lower.contains("timed out") || lower.contains("timeout") {
      return "The server didn't respond. Check the address and that DSVideoServer is running."
    }
    if lower.contains("cannot connect") || lower.contains("could not connect")
        || lower.contains("connection lost") || lower.contains("unreachable")
        || lower.contains("offline") || lower.contains("not connected to the internet") {
      return "Couldn't connect to the server. Check the address and port, and that DSVideoServer is running."
    }
    if lower.contains("dns") || lower.contains("cannot find host")
        || lower.contains("couldn't find") || lower.contains("hostname could not be found") {
      return "Couldn't find that server. Double-check the address."
    }
    if lower.contains("certificate") || lower.contains("ssl") || lower.contains("tls")
        || lower.contains("secure connection") {
      return "Secure connection failed. Your server may not have a valid HTTPS certificate."
    }

    // --- Only now can this be a real credential rejection. ---
    if lower.contains("invalid_credentials") || lower.contains("401")
        || lower.contains("unauthori") || lower.contains("incorrect username") {
      return "Incorrect username or password."
    }
    if lower.contains("permission_denied") {
      return "Your account isn't allowed to use this app. Ask the server owner to grant access in DSM → Control Panel → Application Privileges."
    }
    if lower.contains("account_disabled") {
      return "This account is disabled. Ask the server owner to enable it."
    }
    return raw
  }
}

// MARK: - Connection Help
//
// Everything the wizard used to gate the user behind, as reference material instead. The
// Tailscale steps in particular were the one genuinely valuable part of the old flow — they
// just did not need to be a mandatory screen to reach a text field.

struct ConnectionHelpView: View {
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    ZStack {
      Color.dsBackground.ignoresSafeArea()

      ScrollView {
        VStack(alignment: .leading, spacing: 28) {
          Text("Enter whatever address you have — the app works out how to reach your NAS.")
            .font(.subheadline)
            .foregroundStyle(Color.dsTextSecondary)
            .fixedSize(horizontal: false, vertical: true)

          HelpTopic(
            icon: "house",
            title: "On the same network",
            detail: "Pick your server from the list on the connect screen, or type its local IP — for example 192.168.1.50. Add a port after a colon only if you changed the DSM port in Control Panel."
          )

          HelpTopic(
            icon: "lock.shield",
            title: "From anywhere — Tailscale",
            detail: "The easiest remote option: no port forwarding, no DDNS, nothing exposed to the internet.",
            steps: [
              "Install the Tailscale package on your NAS — Package Center on Synology, App Center on QNAP.",
              "Install Tailscale on this device from the App Store and sign in with the same account.",
              "In the Tailscale app, open Machines and find your NAS. Its address starts with 100. Enter that on the connect screen."
            ]
          )

          HelpTopic(
            icon: "arrow.clockwise.circle",
            title: "Synology QuickConnect",
            detail: "Enter the QuickConnect ID you chose in DSM → Control Panel → QuickConnect — just the ID, not an email address or serial number. The app resolves it to the fastest working route on its own. Synology NAS only."
          )

          HelpTopic(
            icon: "globe",
            title: "DDNS or a static IP",
            detail: "If you've already set up DDNS or port forwarding on your router, enter that hostname or address — for example mynas.duckdns.org, or 203.0.113.5:8080 with an explicit port."
          )

          HelpTopic(
            icon: "square.and.arrow.down",
            title: ServerInstallGuide.topicTitle,
            detail: ServerInstallGuide.topicDetail,
            steps: ServerInstallGuide.steps.map(\.detail)
          )

          HelpTopic(
            icon: "person.badge.key",
            title: "Sign-in problems",
            detail: "Use your NAS account username and password. On DSM, non-admin accounts also need permission for this app, granted in Control Panel → Application Privileges."
          )
        }
        .padding(.dsSpaceXXL)
      }
    }
    .navigationTitle("Connecting")
    .inlineNavTitle()
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("Done") { dismiss() }
      }
    }
  }
}

private struct HelpTopic: View {
  let icon: String
  let title: String
  let detail: String
  var steps: [String] = []

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: .dsSpaceMD) {
        Image(systemName: icon)
          .font(.system(size: 20, weight: .medium))
          .foregroundStyle(Color.dsTextSecondary)
          .frame(width: 28)
          .accessibilityHidden(true)
        Text(title)
          .font(.headline)
          .foregroundStyle(.white)
          .fixedSize(horizontal: false, vertical: true)
      }

      Text(detail)
        .font(.subheadline)
        .foregroundStyle(Color.dsTextSecondary)
        .fixedSize(horizontal: false, vertical: true)

      if !steps.isEmpty {
        VStack(alignment: .leading, spacing: .dsSpaceMD) {
          ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
            HStack(alignment: .top, spacing: .dsSpaceMD) {
              ZStack {
                Circle().fill(Color.dsSurfaceRaised).frame(width: 24, height: 24)
                Text("\(index + 1)")
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(Color.dsTextPrimary)
              }
              .accessibilityHidden(true)
              Text(step)
                .font(.footnote)
                .foregroundStyle(Color.dsTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
              Spacer(minLength: 0)
            }
          }
        }
        .padding(.dsSpaceLG)
        .background(Color.dsSurface)
        .clipShape(RoundedRectangle(cornerRadius: .dsRadiusMd, style: .continuous))
      }
    }
  }
}
